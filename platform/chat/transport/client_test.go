package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type memoryVault struct{ token string }

func (v *memoryVault) load() (string, error) { return v.token, nil }
func (v *memoryVault) save(s string) error   { v.token = s; return nil }
func (v *memoryVault) clear() error          { v.token = ""; return nil }

func TestSystemBrowserLogin(t *testing.T) {
	token := "chat_v1." + nonce()
	code := nonce()
	challenge := make(chan string, 1)
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.Header.Get("Cookie") != "" || r.Header.Get("X-Chat-Request") != "1" {
			t.Error("unexpected headers")
		}
		switch r.URL.Path {
		case "/api/auth/desktop":
			io.WriteString(w, `{"available":true,"pkce":"S256"}`)
		case "/api/auth/desktop/exchange":
			var input struct{ Code, Verifier string }
			if json.NewDecoder(r.Body).Decode(&input) != nil || input.Code != code {
				t.Error("invalid exchange")
			}
			sum := sha256.Sum256([]byte(input.Verifier))
			if <-challenge != base64.RawURLEncoding.EncodeToString(sum[:]) {
				t.Error("wrong proof")
			}
			if r.Header.Get("Authorization") != "" {
				t.Error("sent credentials to exchange")
			}
			json.NewEncoder(w).Encode(object{"token": token})
		case "/api/chat/session":
			if r.Header.Get("Authorization") != "Bearer "+token {
				t.Error("missing bearer")
			}
			if r.Method == "DELETE" && r.Header.Get("X-Chat-User") != "42" {
				t.Error("wrong logout identity")
			}
			io.WriteString(w, `{"authenticated":true,"user":{"id":42,"name":"Alice","username":"alice"},"botUsername":"test_bot","maxFileBytes":10000}`)
		default:
			t.Errorf("unexpected request %s", r.URL.Path)
			w.WriteHeader(404)
		}
	}))
	defer web.Close()
	var output bytes.Buffer
	vault := &memoryVault{}
	s := newService(web.URL, vault, &output)
	defer s.close()
	var callback string
	s.open = func(location string) error {
		u, err := url.Parse(location)
		if err != nil {
			return err
		}
		q := u.Query()
		if u.Path != "/chat/" || q.Get("desktop") != "1" || q.Has("verifier") || q.Has("code") || q.Get("state") == "" {
			t.Fatal("bad authorization request")
		}
		challenge <- q.Get("challenge")
		callback = "http://127.0.0.1:" + q.Get("port") + "/oauth/callback?code=" + code + "&state="
		client := &http.Client{Timeout: time.Second * 4, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		for _, state := range []string{"incorrect", q.Get("state")} {
			res, err := client.Get(callback + state)
			if err != nil {
				return err
			}
			res.Body.Close()
			if state == "incorrect" && res.StatusCode != 400 {
				t.Error("unbound callback")
			}
			if state != "incorrect" && (res.StatusCode != 303 || res.Header.Get("Location") != web.URL+"/chat/?desktop=complete") {
				t.Error("wrong return")
			}
		}
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second*5)
	defer cancel()
	profile, err := s.authenticate(ctx, command{Kind: "login"}, identity{})
	if err != nil {
		t.Fatal(err)
	}
	if s.session.user != 42 || vault.token != token || profile.(sessionReply).BotUsername != "test_bot" {
		t.Fatal("session not bound")
	}
	s.writeLocked(command{Kind: "login"}, profile, nil)
	if strings.Contains(output.String(), token) || strings.Contains(output.String(), code) {
		t.Fatal("sensitive data reached the UI")
	}
	if res, err := http.Get(callback); err == nil {
		res.Body.Close()
		t.Fatal("callback listener left open")
	}
	if _, err = s.authenticate(ctx, command{Kind: "resume"}, identity{}); err != nil {
		t.Fatal(err)
	}
	if _, err = s.authenticate(ctx, command{Kind: "logout"}, s.session); err != nil || vault.token != "" || s.session.user != 0 {
		t.Fatal("logout incomplete")
	}
}

func TestNoRedirectAndNoUnboundActions(t *testing.T) {
	var leaked bool
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { leaked = true }))
	defer other.Close()
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, other.URL, 307) }))
	defer web.Close()
	s := newService(web.URL, &memoryVault{}, io.Discard)
	defer s.close()
	ctx := context.Background()
	if _, err := s.execute(ctx, command{Kind: "threads"}, identity{}); err == nil {
		t.Fatal("unbound request")
	}
	if _, err := s.request(ctx, identity{}, "GET", "/api/admin/allowed-users", nil, nil); err == nil {
		t.Fatal("unexpected route")
	}
	_, err := s.execute(ctx, command{Kind: "threads"}, identity{user: 42, token: "test"})
	if err == nil || leaked {
		t.Fatal("redirect followed")
	}
}

func TestLateHistoryAfterSignOut(t *testing.T) {
	started := make(chan struct{})
	var once sync.Once
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "DELETE" {
			io.WriteString(w, "{}")
			return
		}
		once.Do(func() { close(started) })
		<-r.Context().Done()
	}))
	defer web.Close()
	var out bytes.Buffer
	s := newService(web.URL, &memoryVault{}, &out)
	s.session = identity{token: "test", user: 42}
	s.dispatch(command{Kind: "threads", Seq: 1})
	select {
	case <-started:
	case <-time.After(time.Second * 4):
		t.Fatal("read not started")
	}
	s.dispatch(command{Kind: "logout", Seq: 2})
	s.workers.Wait()
	s.close()
	if strings.Contains(out.String(), "threads") || !strings.Contains(out.String(), "logout") {
		t.Fatal("stale response published")
	}
}

func TestCloudAttachmentRequiresExplicitDestination(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sample.txt")
	os.WriteFile(path, []byte("local test file"), 0600)
	for _, binding := range []string{`{"computer":false}`, `{}`, `{"computer":true}`} {
		web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if !strings.HasSuffix(r.URL.Path, "/messages") {
				if r.Method == "POST" {
					w.WriteHeader(503)
					return
				}
				io.WriteString(w, binding)
				return
			}
			if binding != `{"computer":false}` {
				t.Error("file sent to wrong destination")
			}
			f, _, err := r.FormFile("files")
			if err != nil {
				t.Error(err)
				return
			}
			defer f.Close()
			b, _ := io.ReadAll(f)
			if string(b) != "local test file" || r.FormValue("text") != "Hello" {
				t.Error("invalid upload")
			}
			io.WriteString(w, `{"messageId":1}`)
		}))
		s := newService(web.URL, &memoryVault{}, io.Discard)
		_, err := s.execute(context.Background(), command{Kind: "send", ID: randomID(), Thread: "12345678-1234-4567-8999-0123456789ab", Text: "Hello", Files: []string{path}}, identity{user: 42, token: "test", fileLimit: 100})
		s.close()
		web.Close()
		if (err == nil) != (binding == `{"computer":false}`) {
			t.Fatal("invalid destination handling")
		}
	}
}

func TestDownloadDoesNotOverwrite(t *testing.T) {
	root := t.TempDir()
	for _, name := range []string{"report.txt", "report (1).txt"} {
		f, err := newDownload(root, "../../report.txt")
		if err != nil {
			t.Fatal(err)
		}
		f.Close()
		if f.Name() != filepath.Join(root, name) {
			t.Fatal("unexpected file path")
		}
	}
}

func TestConversationShapes(t *testing.T) {
	v, err := conversation([]byte(`{"thread":{"id":"t","title":"Chat","lastActivity":1,"activity":null},"messages":[{"id":8,"role":"assistant","text":"hello","createdAt":1000,"thinking":null,"attachments":[]}],"draft":{"text":"Loading"},"olderCursor":2}`))
	if err != nil || v.(history).Messages[0].Text != "hello" || v.(history).Draft.Text != "Loading" {
		t.Fatal("invalid projection")
	}
	group := threadInfo{LastActivity: time.Date(2026, 3, 7, 23, 58, 0, 0, time.UTC).UnixMilli()}
	group.format(time.Date(2026, 3, 8, 0, 1, 0, 0, time.UTC))
	if group.Group != 1 {
		t.Error("yesterday counted as today")
	}
}

func TestDesktopLoginRefused(t *testing.T) {
	for _, cancel := range []bool{false, true} {
		web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path != "/api/auth/desktop" {
				t.Error("unexpected session request")
				w.WriteHeader(404)
				return
			}
			_ = json.NewEncoder(w).Encode(object{"available": cancel, "pkce": "S256"})
		}))
		vault := &memoryVault{}
		s := newService(web.URL, vault, io.Discard)
		opened := false
		s.open = func(link string) error {
			opened = true
			u, err := url.Parse(link)
			if err != nil {
				return err
			}
			q := u.Query()
			path := "http://127.0.0.1:" + q.Get("port") + "/oauth/callback?error=access_denied&state=" + q.Get("state")
			res, err := s.client.Get(path)
			if err != nil {
				return err
			}
			defer res.Body.Close()
			if res.StatusCode != 303 || res.Header.Get("Location") != web.URL+"/chat/?desktop=cancelled" {
				t.Error("wrong refusal callback")
			}
			return nil
		}
		ctx, stop := context.WithTimeout(context.Background(), 3*time.Second)
		_, err := s.authenticate(ctx, command{Kind: "login"}, identity{})
		stop()
		s.close()
		web.Close()
		if err == nil || opened != cancel || vault.token != "" || s.session.user != 0 {
			t.Fatal("refusal created a session")
		}
	}
}

func TestWebsiteLinksUseOnlyKnownPaths(t *testing.T) {
	s := newService(site, &memoryVault{}, io.Discard)
	defer s.close()
	opened := ""
	s.open = func(location string) error { opened = location; return nil }
	who := identity{user: 42, token: "test"}
	ctx := context.Background()
	if _, err := s.execute(ctx, command{Kind: "companion"}, who); err != nil || opened != "" {
		t.Fatal("detection launched the companion")
	}
	if _, err := s.execute(ctx, command{Kind: "installCompanion", Text: "file:///tmp/demo"}, who); err != nil || opened != site+"/chat/?view=computers&setup=1" {
		t.Fatal("unexpected installer action")
	}
	opened = ""
	if _, err := s.execute(ctx, command{Kind: "website", Thread: "../admin"}, who); err == nil || opened != "" {
		t.Fatal("external navigation accepted a path")
	}
	if _, err := s.execute(ctx, command{Kind: "telegram", Text: "bad/?redirect=http://127.0.0.1"}, who); err == nil || opened != "" {
		t.Fatal("invalid bot handle")
	}
}

func TestMessageCards(t *testing.T) {
	parts := markdown("# Plan\n\n- First\n- Second\n\n```go\nx := 1\n```\n> summary")
	if len(parts) != 4 || parts[0].Kind != "heading" || !strings.HasPrefix(parts[1].Text, "•") || parts[2].Kind != "code" || parts[2].Text != "x := 1" || parts[3].Kind != "quote" {
		t.Fatal("message structure")
	}
	data := cards(`root = Card("Trip", [a, Button("List", "Make a list")])
a = Table("Totals", ["Item","Count"],[["Hat","2"]])`)
	if len(data) != 5 || data[2].Kind != "header" || data[3].Cells[0] != "Hat" || data[4].Kind != "suggestion" {
		t.Fatal("card not rendered")
	}
	for _, source := range []string{"root = root", `root = Image("https://example.org/")`, `root = Unsupported("foo")`, "root = [", strings.Repeat("X", 140<<10)} {
		result := cards(source)
		if len(result) != 1 || result[0].Kind != "external" {
			t.Fatal("expected website fallback")
		}
	}
}

func TestConversationOnlyLatestPromptAcceptsInput(t *testing.T) {
	b := []byte(`{"thread":{"id":"a"},"messages":[
        {"id":1,"threadId":"a","role":"assistant","questionOptions":["Old"]},
        {"id":2,"threadId":"a","role":"user","text":"Yes"},
        {"id":3,"threadId":"a","role":"assistant","questionAsync":true,"questionItems":[{"title":"Destination","choices":[{"label":"Kyiv"}]}]},
        {"id":4,"threadId":"a","role":"assistant","text":"Question delivered"}
    ]}`)
	result, err := conversation(b)
	if err != nil {
		t.Fatal(err)
	}
	messages := result.(history).Messages
	if messages[0].Answerable || !messages[2].Answerable || messages[3].Answerable {
		t.Fatal("historical controls still interactive")
	}
}
