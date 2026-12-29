// The Blood process owns the window and state. Its private child handles
// blocking I/O. The two communicate only over inherited stdin and stdout.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"runtime"
	"strings"
	"sync"
	"time"
)

const site = "https://aitg.karilaa.dev"

type command struct {
	Kind, Thread, ID, Text, Extra, Mode string
	Seq, Number, Offset                 int64
	Enabled                             bool
	Files                               []string
	Answers                             []string
}

type event struct {
	Kind    string `json:"kind"`
	Seq     int64  `json:"seq"`
	Thread  string `json:"thread"`
	ID      string `json:"id"`
	Status  int    `json:"status"`
	Payload string `json:"payload"`
}

type identity struct {
	token     string
	user      int64
	fileLimit int64
}

type service struct {
	origin   string
	client   *http.Client
	vault    vault
	open     func(string) error
	mu       sync.Mutex
	output   *json.Encoder
	ctx      context.Context
	cancel   context.CancelFunc
	session  identity
	inFlight map[string]call
	workers  sync.WaitGroup
}

type call struct {
	seq    int64
	cancel context.CancelFunc
}

func launchURL(url string) error {
	program := "/usr/bin/open"
	if runtime.GOOS != "darwin" {
		program = "xdg-open"
	}
	return exec.Command(program, url).Run()
}

func newService(origin string, v vault, out io.Writer) *service {
	ctx, cancel := context.WithCancel(context.Background())
	return &service{origin: origin, client: &http.Client{
		Timeout:       2 * time.Minute,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}, open: launchURL, vault: v, output: json.NewEncoder(out), ctx: ctx, cancel: cancel, inFlight: map[string]call{}}
}

func (s *service) close() {
	s.mu.Lock()
	s.cancel()
	s.mu.Unlock()
	s.workers.Wait()
	s.client.CloseIdleConnections()
}

// New queries supersede earlier queries for the same on-screen result.
// A write, in contrast, must never be replayed on account or view changes.
func taskKey(c command) string {
	switch c.Kind {
	case "login", "resume", "cancel", "logout":
		return "session"
	case "threads", "search", "history", "preview", "devices", "settings", "memories", "schedules", "toys", "kashka", "avatar", "clock":
		return c.Kind
	}
	return fmt.Sprintf("change:%d", c.Seq)
}

func (s *service) dispatch(c command) {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := taskKey(c)
	if key == "session" {
		s.cancel()
		s.ctx, s.cancel = context.WithCancel(context.Background())
		s.inFlight = map[string]call{}
	} else if len(s.inFlight) >= 32 {
		s.writeLocked(c, nil, failure(429, "Too many requests."))
		return
	}
	if previous, ok := s.inFlight[key]; ok {
		previous.cancel()
	}
	ctx, cancel := context.WithCancel(s.ctx)
	s.inFlight[key] = call{c.Seq, cancel}
	who := s.session
	s.workers.Add(1)
	go func() {
		defer s.workers.Done()
		defer cancel()
		var result any
		var err error
		if key == "session" {
			result, err = s.authenticate(ctx, c, who)
		} else {
			result, err = s.execute(ctx, c, who)
		}
		s.mu.Lock()
		defer s.mu.Unlock()
		if ctx.Err() != nil {
			return
		}
		delete(s.inFlight, key)
		var apiErr *apiError
		if key != "session" && errors.As(err, &apiErr) && apiErr.status == 401 {
			// Drop outstanding reads before letting the UI start another login.
			s.cancel()
			s.ctx, s.cancel = context.WithCancel(context.Background())
			s.inFlight = map[string]call{}
			s.session = identity{}
			_ = s.vault.clear()
		}
		s.writeLocked(c, result, err)
	}()
}

func (s *service) writeLocked(c command, result any, err error) {
	e := event{Kind: c.Kind, Seq: c.Seq, Thread: c.Thread, ID: c.ID, Status: 200}
	if err != nil {
		var a *apiError
		e.Status = 503
		if errors.As(err, &a) {
			e.Status = a.status
			e.Payload = a.message
		}
	} else if result != nil {
		b, encodeErr := json.Marshal(result)
		if encodeErr != nil {
			e.Status = 502
		} else {
			e.Payload = string(b)
		}
	}
	// Never report the input, HTTP request headers, or a raw response in logs.
	_ = s.output.Encode(e)
}

func (s *service) serve(in io.Reader) {
	defer s.close()
	scan := bufio.NewScanner(in)
	scan.Buffer(make([]byte, 8192), 2<<20)
	for scan.Scan() {
		var c command
		if json.Unmarshal(scan.Bytes(), &c) != nil || c.Kind == "" {
			return
		}
		s.dispatch(c)
	}
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "--verify" {
		if !strings.HasPrefix(site, "https://") {
			os.Exit(2)
		}
		return
	}
	if len(os.Args) != 1 {
		os.Exit(2)
	}
	newService(site, newVault(), os.Stdout).serve(os.Stdin)
}
