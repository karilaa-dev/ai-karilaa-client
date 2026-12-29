package main

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const chunkSize = 1 << 20
const transcriptionLimit = 20 << 20

var badFile = failure(400, "file")

type manifest struct {
	Key, Session string
	Size         int64
}
type transfer struct {
	aead          cipher.AEAD
	peer, session string
}

// Same framing as the website's device-files.ts. A fresh key pair and GCM
// nonce space is used for every file, in each direction.
func startTransfer(info manifest, direction string) (transfer, error) {
	if !uuid.MatchString(info.Session) {
		return transfer{}, badFile
	}
	raw, err := base64.StdEncoding.DecodeString(info.Key)
	if err != nil {
		return transfer{}, err
	}
	remote, err := ecdh.X25519().NewPublicKey(raw)
	if err != nil {
		return transfer{}, err
	}
	private, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return transfer{}, err
	}
	shared, err := private.ECDH(remote)
	if err != nil {
		return transfer{}, err
	}
	key, err := hkdf.Key(sha256.New, shared, []byte(info.Session), "ai-karilaa-file-v1/"+direction, 32)
	if err != nil {
		return transfer{}, err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return transfer{}, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return transfer{}, err
	}
	return transfer{aead, base64.StdEncoding.EncodeToString(private.PublicKey().Bytes()), info.Session}, nil
}
func (t transfer) headers(offset int64) map[string]string {
	return map[string]string{"X-File-Peer": t.peer, "X-File-Session": t.session, "X-File-Offset": strconv.FormatInt(offset, 10)}
}
func metadata(offset, size int64) []byte {
	last := 0
	if offset+chunkSize >= size {
		last = 1
	}
	return fmt.Appendf(nil, "%d/%d", offset, last)
}

func localFile(path string, limit int64) (*os.File, int64, error) {
	if !filepath.IsAbs(path) || strings.ContainsAny(filepath.Base(path), "\r\n") {
		return nil, 0, badFile
	}
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 {
		return nil, 0, badFile
	}
	if info.Size() > limit {
		return nil, 0, failure(413, "file")
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, 0, badFile
	}
	actual, err := f.Stat()
	if err != nil || !os.SameFile(info, actual) || info.Size() != actual.Size() {
		f.Close()
		return nil, 0, badFile
	}
	return f, actual.Size(), nil
}
func (s *service) upload(ctx context.Context, who identity, path, file string) (string, error) {
	f, size, err := localFile(file, who.fileLimit)
	if err != nil {
		return "", err
	}
	defer f.Close()
	contentType := strings.Split(mime.TypeByExtension(filepath.Ext(file)), ";")[0]
	if contentType == "" {
		contentType = "application/octet-stream"
	}
	b, err := s.json(ctx, who, "POST", path, object{"name": filepath.Base(file), "type": contentType, "size": size})
	if err != nil {
		return "", err
	}
	var info manifest
	if err = json.Unmarshal(b, &info); err != nil {
		return "", err
	}
	t, err := startTransfer(info, "upload")
	if err != nil {
		return "", err
	}
	buf := make([]byte, chunkSize)
	for offset := int64(0); offset < size; offset += chunkSize {
		n := min(int64(chunkSize), size-offset)
		if _, err = io.ReadFull(f, buf[:n]); err != nil {
			return "", badFile
		}
		nonce := make([]byte, t.aead.NonceSize())
		rand.Read(nonce)
		sealed := t.aead.Seal(nonce, nonce, buf[:n], metadata(offset, size))
		headers := t.headers(offset)
		headers["Content-Type"] = "application/octet-stream"
		res, err := s.request(ctx, who, "POST", path, bytes.NewReader(sealed), headers)
		if err != nil {
			return "", err
		}
		_, err = io.Copy(io.Discard, io.LimitReader(res.Body, 4096))
		res.Body.Close()
		if err != nil {
			return "", err
		}
	}
	return info.Session, nil
}

func (s *service) receive(ctx context.Context, who identity, path string, info manifest, dst io.Writer) error {
	if info.Size < 0 || info.Size > who.fileLimit {
		return badFile
	}
	t, err := startTransfer(info, "preview")
	if err != nil {
		return err
	}
	for offset := int64(0); offset < info.Size || offset == 0; offset += chunkSize {
		h := t.headers(offset)
		h["X-File-Size"] = strconv.FormatInt(info.Size, 10)
		res, err := s.request(ctx, who, "POST", path, nil, h)
		if err != nil {
			return err
		}
		expected := min(int64(chunkSize), info.Size-offset) + int64(t.aead.NonceSize()+t.aead.Overhead())
		sealed, err := io.ReadAll(io.LimitReader(res.Body, expected+1))
		res.Body.Close()
		if err != nil || int64(len(sealed)) != expected {
			return badFile
		}
		n := t.aead.NonceSize()
		data, err := t.aead.Open(nil, sealed[:n], sealed[n:], metadata(offset, info.Size))
		if err != nil {
			return badFile
		}
		if _, err = dst.Write(data); err != nil {
			return err
		}
	}
	return nil
}

func (s *service) sendFiles(ctx context.Context, who identity, c command) (any, error) {
	if len(c.Files) > 10 || c.Number > 0 {
		return nil, badFile
	}
	path := "/api/chat/threads/" + c.Thread
	b, err := s.json(ctx, who, "GET", path+"/device-files", nil)
	if err != nil {
		return nil, err
	}
	// Missing destination information must never fall back to clear multipart.
	var binding struct{ Computer *bool }
	if json.Unmarshal(b, &binding) != nil || binding.Computer == nil {
		return nil, errors.New("unknown destination")
	}
	if *binding.Computer {
		var sessions []string
		for _, file := range c.Files {
			ticket, err := s.upload(ctx, who, path+"/device-files", file)
			if err != nil {
				return nil, err
			}
			sessions = append(sessions, ticket)
		}
		return s.json(ctx, who, "POST", path+"/messages", object{"deviceUploads": sessions, "text": c.Text, "requestId": c.ID})
	}
	in, out := io.Pipe()
	form := multipart.NewWriter(out)
	defer in.Close()
	go func() { _ = out.CloseWithError(writeMultipart(form, c, who.fileLimit)) }()
	res, err := s.request(ctx, who, "POST", path+"/messages", in, map[string]string{"Content-Type": form.FormDataContentType()})
	if err != nil {
		return nil, err
	}
	return readJSON(res)
}
func writeMultipart(form *multipart.Writer, c command, limit int64) error {
	if err := form.WriteField("text", c.Text); err != nil {
		return err
	}
	if err := form.WriteField("requestId", c.ID); err != nil {
		return err
	}
	for _, file := range c.Files {
		f, size, err := localFile(file, limit)
		if err != nil {
			return err
		}
		part, err := form.CreateFormFile("files", filepath.Base(file))
		if err == nil {
			_, err = io.CopyN(part, f, size)
		}
		f.Close()
		if err != nil {
			return err
		}
	}
	return form.Close()
}
