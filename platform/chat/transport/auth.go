package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"sync/atomic"
	"time"
)

type vault interface {
	load() (string, error)
	save(string) error
	clear() error
}

var validToken = regexp.MustCompile("^chat_v1\\.[A-Za-z0-9_-]{43}$")
var opaque = regexp.MustCompile("^[A-Za-z0-9_-]{43}$")

type sessionReply struct {
	Authenticated bool `json:"authenticated"`
	User          struct {
		ID       int64  `json:"id"`
		Name     string `json:"name"`
		Username string `json:"username"`
	} `json:"user"`
	BotUsername  string `json:"bot"`
	MaxFileBytes int64  `json:"maxFileBytes"`
	Temporary    bool   `json:"temporary"`
}

func (s *service) authenticate(ctx context.Context, c command, who identity) (any, error) {
	if c.Kind == "logout" {
		if who.user != 0 {
			_, err := s.json(ctx, who, http.MethodDelete, "/api/chat/session", nil)
			var api *apiError
			if err != nil && !(errors.As(err, &api) && api.status == 401) {
				return nil, err
			}
		}
		s.mu.Lock()
		defer s.mu.Unlock()
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		s.session = identity{}
		if s.vault.clear() != nil {
			return nil, failure(500, "keychain")
		}
		return sessionReply{}, nil
	}
	if c.Kind == "cancel" {
		return sessionReply{}, nil
	}
	var token string
	var err error
	switch c.Kind {
	case "login":
		token, err = s.login(ctx, c)
	case "resume":
		token, err = s.vault.load()
		if err != nil {
			return nil, failure(500, "keychain")
		}
		if token == "" {
			return sessionReply{}, nil
		}
	default:
		return nil, failure(400, "invalid login")
	}
	if err != nil {
		return nil, err
	}
	if !validToken.MatchString(token) {
		return nil, failure(502, "invalid session")
	}
	data, err := s.json(ctx, identity{token: token}, http.MethodGet, "/api/chat/session", nil)
	if err != nil {
		return nil, err
	}
	var decoded struct {
		Authenticated bool
		User          struct {
			ID             int64
			Name, Username string
		}
		BotUsername  string
		MaxFileBytes int64
	}
	if json.Unmarshal(data, &decoded) != nil {
		return nil, failure(502, "invalid session")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if !decoded.Authenticated || decoded.User.ID <= 0 {
		_ = s.vault.clear()
		s.session = identity{}
		return sessionReply{}, nil
	}
	var session sessionReply
	session.Authenticated = true
	session.BotUsername = decoded.BotUsername
	session.User.ID, session.User.Name, session.User.Username = decoded.User.ID, decoded.User.Name, decoded.User.Username
	session.MaxFileBytes = decoded.MaxFileBytes
	session.Temporary = c.Kind == "login" && s.vault.save(token) != nil
	s.session = identity{token, decoded.User.ID, decoded.MaxFileBytes}
	return session, nil
}

func nonce() string {
	var b [32]byte
	rand.Read(b[:])
	return base64.RawURLEncoding.EncodeToString(b[:])
}

// Use the default system browser, a random loopback port, state and S256 PKCE.
// The callback receives a one-use code, never a cookie or an access token.
func (s *service) login(ctx context.Context, c command) (string, error) {
	discovery, err := s.json(ctx, identity{}, "GET", "/api/auth/desktop", nil)
	var features struct {
		Available bool
		PKCE      string
	}
	if err != nil {
		return "", err
	}
	if json.Unmarshal(discovery, &features) != nil || !features.Available || features.PKCE != "S256" {
		return "", failure(503, "desktop")
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return "", failure(503, "loopback")
	}
	defer listener.Close()
	host := listener.Addr().String()
	_, port, _ := net.SplitHostPort(host)
	verifier, state := nonce(), nonce()
	digest := sha256.Sum256([]byte(verifier))
	query := url.Values{
		"challenge": {base64.RawURLEncoding.EncodeToString(digest[:])},
		"state":     {state}, "port": {port}, "desktop": {"1"},
	}
	ctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	type result struct {
		token string
		err   error
	}
	reply := make(chan result, 1)
	var accepted atomic.Bool
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
		q := r.URL.Query()
		code := q.Get("code")
		denied := q.Get("error") == "access_denied" && len(q["error"]) == 1 && !q.Has("code")
		ok := len(q["code"]) == 1 && opaque.MatchString(code) && !q.Has("error")
		if r.Method != "GET" || r.Host != host || r.URL.Path != "/oauth/callback" || len(q["state"]) != 1 ||
			subtle.ConstantTimeCompare([]byte(state), []byte(q.Get("state"))) != 1 ||
			(!denied && !ok) || !accepted.CompareAndSwap(false, true) {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		outcome := result{}
		redirect := "complete"
		if denied {
			outcome.err = failure(403, "cancelled")
			redirect = "cancelled"
		} else {
			b, err := s.json(ctx, identity{}, "POST", "/api/auth/desktop/exchange", object{"code": code, "verifier": verifier})
			var response struct{ Token string }
			if err != nil {
				outcome.err = err
			} else if json.Unmarshal(b, &response) != nil || !validToken.MatchString(response.Token) {
				outcome.err = failure(502, "invalid authorization response")
			} else {
				outcome.token = response.Token
			}
			if outcome.err != nil {
				redirect = "failed"
			}
		}
		w.Header().Set("Location", s.origin+"/chat/?desktop="+redirect)
		w.WriteHeader(http.StatusSeeOther)
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		reply <- outcome
	})
	server := http.Server{Handler: handler, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 5 * time.Second, MaxHeaderBytes: 8192}
	stopped := make(chan struct{})
	go func() { _ = server.Serve(listener); close(stopped) }()
	defer server.Close()
	if err = s.open(s.origin + "/chat/?" + query.Encode()); err != nil {
		return "", failure(503, "browser")
	}
	select {
	case r := <-reply:
		return r.token, r.err
	case <-ctx.Done():
		return "", failure(410, "expired")
	case <-stopped:
		return "", failure(503, "loopback")
	}
}
