package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

func (s *service) media(ctx context.Context, who identity, c command) (any, error) {
	switch c.Kind {
	case "transcribe":
		f, _, err := localFile(c.Text, transcriptionLimit)
		if err != nil {
			return nil, err
		}
		defer f.Close()
		res, err := s.request(ctx, who, "POST", "/api/chat/transcribe", io.LimitReader(f, transcriptionLimit), map[string]string{"Content-Type": "audio/mp4"})
		if err != nil {
			return nil, err
		}
		return readJSON(res)
	case "voice":
		if !uuid.MatchString(c.Thread) || c.Number < 1 {
			return nil, badFile
		}
		b, _ := json.Marshal(object{"revision": c.Number})
		res, err := s.request(ctx, who, "POST", "/api/chat/toybox/kashka/threads/"+c.Thread+"/speech", bytes.NewReader(b), map[string]string{"Content-Type": "application/json"})
		if err != nil {
			return nil, err
		}
		defer res.Body.Close()
		if !strings.HasPrefix(res.Header.Get("Content-Type"), "audio/") || runtime.GOOS != "darwin" {
			return nil, badFile
		}
		f, err := os.CreateTemp("", "karilaa-voice-*.mp3")
		if err != nil {
			return nil, err
		}
		defer os.Remove(f.Name())
		n, err := io.Copy(f, io.LimitReader(res.Body, transcriptionLimit+1))
		f.Close()
		if err != nil || n > transcriptionLimit {
			return nil, badFile
		}
		return nil, exec.CommandContext(ctx, "/usr/bin/afplay", f.Name()).Run()
	case "avatar", "image":
		var buf bytes.Buffer
		err := s.readFile(ctx, who, c, &buf, 12<<20)
		if err != nil {
			return nil, err
		}
		if buf.Len() == 0 {
			return object{}, nil
		}
		return thumbnail(buf.Bytes(), c.Kind == "avatar")
	case "download":
		if !uuid.MatchString(c.Thread) || !uuid.MatchString(c.ID) {
			return nil, badFile
		}
		home, err := os.UserHomeDir()
		if err != nil {
			return nil, err
		}
		dest, err := newDownload(filepath.Join(home, "Downloads"), c.Text)
		if err != nil {
			return nil, err
		}
		err = s.readFile(ctx, who, c, dest, who.fileLimit)
		closeErr := dest.Close()
		if err != nil || closeErr != nil {
			_ = os.Remove(dest.Name())
			if err != nil {
				return nil, err
			}
			return nil, closeErr
		}
		if runtime.GOOS == "darwin" {
			_ = exec.Command("/usr/bin/open", "-R", dest.Name()).Run()
		}
		return object{"name": filepath.Base(dest.Name())}, nil
	}
	return nil, badFile
}

func newDownload(dir, name string) (*os.File, error) {
	name = filepath.Base(strings.TrimSpace(name))
	if name == "." || name == ".." || name == "/" || name == "" {
		name = "Attachment"
	}
	name = strings.Map(func(r rune) rune {
		if r < 32 || r == 127 || r == '\\' || r == ':' || (r >= 0x202a && r <= 0x202e) {
			return '_'
		}
		return r
	}, name)
	if strings.HasPrefix(name, ".") {
		name = "Attachment" + name
	}
	ext := filepath.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	for i := 0; i < 100; i++ {
		if i > 0 {
			name = fmt.Sprintf("%s (%d)%s", stem, i, ext)
		}
		f, err := os.OpenFile(filepath.Join(dir, name), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if !os.IsExist(err) {
			return f, err
		}
	}
	return nil, badFile
}
func (s *service) readFile(ctx context.Context, who identity, c command, dst io.Writer, limit int64) error {
	path := "/api/chat/avatar"
	if c.Kind != "avatar" {
		if !uuid.MatchString(c.ID) || !uuid.MatchString(c.Thread) {
			return badFile
		}
		path = "/api/chat/threads/" + c.Thread + "/files/" + c.ID
		if c.Kind == "image" {
			path += "?mode=auto"
		}
	}
	res, err := s.request(ctx, who, "GET", path, nil, nil)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.Header.Get("X-Karilaa-Computer") == "1" {
		var info manifest
		if json.NewDecoder(io.LimitReader(res.Body, 4096)).Decode(&info) != nil || info.Size > limit {
			return badFile
		}
		return s.receive(ctx, who, path, info, dst)
	}
	n, err := io.Copy(dst, io.LimitReader(res.Body, limit+1))
	if n > limit {
		return failure(413, "file")
	}
	return err
}

// Decode untrusted remote bytes outside the UI process. Bound both the decoded
// source and the exact size uploaded to the Blood renderer.
func thumbnail(raw []byte, avatar bool) (any, error) {
	cfg, _, err := image.DecodeConfig(bytes.NewReader(raw))
	if err != nil || cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 16384 || cfg.Height > 16384 || int64(cfg.Width)*int64(cfg.Height) > 24_000_000 {
		return nil, badFile
	}
	src, _, err := image.Decode(bytes.NewReader(raw))
	if err != nil {
		return nil, err
	}
	width, height := cfg.Width, cfg.Height
	x, y := src.Bounds().Min.X, src.Bounds().Min.Y
	cap := 896
	if avatar {
		cap = 88
		side := min(width, height)
		x += (width - side) / 2
		y += (height - side) / 2
		width, height = side, side
	}
	scale := max(1.0, float64(max(width, height))/float64(cap))
	w, h := max(1, int(float64(width)/scale)), max(1, int(float64(height)/scale))
	dst := image.NewNRGBA(image.Rect(0, 0, w, h))
	for j := 0; j < h; j++ {
		for i := 0; i < w; i++ {
			pixel := color.NRGBAModel.Convert(src.At(x+i*width/w, y+j*height/h)).(color.NRGBA)
			if avatar {
				dx, dy := 2*i-w+1, 2*j-h+1
				if dx*dx+dy*dy > w*w {
					pixel.A = 0
				}
			}
			dst.SetNRGBA(i, j, pixel)
		}
	}
	return object{"w": w, "h": h, "rgba": dst.Pix}, nil
}
