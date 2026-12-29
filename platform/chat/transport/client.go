package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

type apiError struct {
	status  int
	message string
}

func (a *apiError) Error() string              { return fmt.Sprintf("chat API returned %d", a.status) }
func failure(status int, message string) error { return &apiError{status, message} }

type object = map[string]any

const maxResponse = 16 << 20

var uuid = regexp.MustCompile("^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$")
var requestID = regexp.MustCompile("^[A-Za-z0-9_-]{16,128}$")

func randomID() string {
	var buf [24]byte
	rand.Read(buf[:])
	return base64.RawURLEncoding.EncodeToString(buf[:])
}

func (s *service) request(ctx context.Context, who identity, method, path string, body io.Reader, headers map[string]string) (*http.Response, error) {
	if !strings.HasPrefix(path, "/api/chat/") && path != "/api/auth/desktop" && path != "/api/auth/desktop/exchange" {
		return nil, failure(400, "unknown path")
	}
	req, err := http.NewRequestWithContext(ctx, method, s.origin+path, body)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("User-Agent", "AI-KaRiLaA-Chat/macOS")
	req.Header.Set("X-Chat-Request", "1")
	for name, value := range headers {
		req.Header.Set(name, value)
	}
	if who.token != "" {
		req.Header.Set("Authorization", "Bearer "+who.token)
	}
	if who.user > 0 {
		req.Header.Set("X-Chat-User", strconv.FormatInt(who.user, 10))
	}
	res, err := s.client.Do(req)
	if err != nil {
		return nil, err
	}
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		defer res.Body.Close()
		var problem struct{ Error string }
		_ = json.NewDecoder(io.LimitReader(res.Body, 4096)).Decode(&problem)
		return nil, failure(res.StatusCode, problem.Error)
	}
	return res, nil
}

func readJSON(res *http.Response) (json.RawMessage, error) {
	defer res.Body.Close()
	if res.StatusCode == 204 {
		return json.RawMessage("{}"), nil
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, maxResponse+1))
	if err != nil {
		return nil, err
	}
	if len(data) > maxResponse || !json.Valid(data) {
		return nil, failure(502, "invalid reply")
	}
	return json.RawMessage(data), nil
}

func (s *service) json(ctx context.Context, who identity, method, path string, body any) (json.RawMessage, error) {
	var reader io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		reader = bytes.NewReader(b)
	}
	res, err := s.request(ctx, who, method, path, reader, map[string]string{"Content-Type": "application/json"})
	if err != nil {
		return nil, err
	}
	return readJSON(res)
}

func (s *service) execute(ctx context.Context, c command, who identity) (any, error) {
	if c.Kind == "clock" {
		return clock(), nil
	}
	if c.Kind == "newID" {
		return object{"id": randomID()}, nil
	}
	if who.user <= 0 || who.token == "" {
		return nil, failure(401, "")
	}
	if c.Thread != "" && !uuid.MatchString(c.Thread) {
		return nil, failure(400, "thread")
	}
	switch c.Kind {
	case "companion", "launchCompanion":
		// The existing computer client is a separate application. Inspecting
		// installed bundles never starts a process and never reads its pairing.
		locations := []string{"/Applications/AI KaRiLaA.app"}
		if home, err := os.UserHomeDir(); err == nil {
			locations = append(locations, filepath.Join(home, "Applications", "AI KaRiLaA.app"))
		}
		for _, path := range locations {
			if info, err := os.Stat(filepath.Join(path, "Contents/MacOS/AI KaRiLaA")); err == nil && info.Mode().IsRegular() {
				if c.Kind == "launchCompanion" {
					return nil, s.open(path)
				}
				return object{"installed": true}, nil
			}
		}
		if c.Kind == "launchCompanion" {
			return nil, failure(404, "companion")
		}
		return object{"installed": false}, nil
	case "installCompanion":
		return nil, s.open(s.origin + "/chat/?view=computers&setup=1")
	case "passkeySettings":
		return nil, s.open(s.origin + "/chat/?view=settings")
	}
	if c.Kind == "telegram" {
		if !regexp.MustCompile("^[a-zA-Z0-9_]{3,64}$").MatchString(c.Text) {
			return nil, failure(400, "username")
		}
		return nil, s.open("https://t.me/" + c.Text)
	}
	if c.Kind == "website" {
		path := "/chat/"
		if c.Thread != "" {
			path += "?thread=" + c.Thread
			if c.Number > 0 {
				path += "&browser=" + strconv.FormatInt(c.Number, 10)
			}
		}
		return nil, s.open(s.origin + path)
	}
	if c.Kind == "send" || c.Kind == "toySend" {
		if !requestID.MatchString(c.ID) {
			return nil, failure(400, "requestId")
		}
	}
	get := func(path string) (json.RawMessage, error) { return s.json(ctx, who, "GET", "/api/chat/"+path, nil) }
	change := func(method, path string, body any) (json.RawMessage, error) {
		return s.json(ctx, who, method, "/api/chat/"+path, body)
	}
	invalid := failure(400, "invalid parameters")
	offset := strconv.FormatInt(c.Offset, 10)
	thread := "threads/" + c.Thread
	const cat = "toybox/kashka/threads"
	switch c.Kind {
	case "threads", "search", "toys":
		path := "threads?offset=" + offset
		if c.Kind == "search" {
			path += "&q=" + url.QueryEscape(c.Text)
		}
		if c.Kind == "toys" {
			path = cat + "?offset=" + offset
		}
		data, err := get(path)
		if err != nil {
			return nil, err
		}
		return threadList(data)
	case "history", "preview":
		if c.Thread == "" {
			return nil, invalid
		}
		path := thread + "/messages"
		if c.Offset > 0 {
			path += "?before=" + offset
		}
		data, err := get(path)
		if err != nil {
			return nil, err
		}
		return conversation(data)
	case "read":
		return change("POST", thread+"/read", object{"messageId": c.Number})
	case "create":
		body := object{}
		if c.ID != "" {
			if !uuid.MatchString(c.ID) {
				return nil, invalid
			}
			device := object{"deviceId": c.ID, "mode": "auto"}
			if c.Extra != "" {
				device["folder"] = c.Extra
			}
			if c.Mode == "full" {
				if c.Text == "" {
					return nil, invalid
				}
				device["mode"] = "full"
				device["confirmation"] = c.Text
			}
			body["device"] = device
		}
		return change("POST", "threads", body)
	case "send":
		if c.Thread == "" {
			return nil, invalid
		}
		if len(c.Files) > 0 {
			return s.sendFiles(ctx, who, c)
		}
		input := object{"text": c.Text, "requestId": c.ID}
		if c.Number > 0 {
			if c.Mode == "browser" {
				input["browserMessageId"] = c.Number
			} else {
				input["questionId"] = c.Number
				if len(c.Answers) > 0 {
					input["questionAnswers"] = c.Answers
				}
			}
		}
		return change("POST", thread+"/messages", input)
	case "stop", "compact", "fork":
		body := object{}
		if c.Kind == "fork" && c.Number > 0 {
			body["messageId"] = c.Number
		}
		return change("POST", thread+"/"+c.Kind, body)
	case "settings", "devices", "passkeys":
		return get(c.Kind)
	case "set":
		patch := object{}
		switch c.ID {
		case "language":
			patch["language"] = c.Text
		case "timeZone":
			if c.Text == "" {
				patch["timeZone"] = nil
			} else {
				patch["timeZone"] = c.Text
			}
		case "memoryEnabled", "streaming":
			patch[c.ID] = c.Enabled
		default:
			return nil, invalid
		}
		return change("PATCH", "settings", patch)
	case "rename", "revoke", "update", "full-access":
		if !uuid.MatchString(c.ID) {
			return nil, invalid
		}
		body := object{}
		if c.Kind == "rename" {
			body["name"] = c.Text
			if c.Mode != "" {
				body["icon"] = c.Mode
			}
		}
		if c.Kind == "update" {
			body["component"] = c.Mode
			body["connectionId"] = c.Text
		}
		data, err := change("POST", "devices/"+c.ID+"/"+c.Kind, body)
		if c.Kind != "full-access" || err != nil {
			return data, err
		}
		var result struct {
			Confirmation string
			ExpiresAt    int64
		}
		if json.Unmarshal(data, &result) != nil || result.Confirmation == "" {
			return nil, failure(502, "grant")
		}
		return object{"confirmation": result.Confirmation, "ttl": max(0, result.ExpiresAt-time.Now().UnixMilli())}, nil
	case "memories":
		data, err := get("memories?offset=" + offset)
		if err != nil {
			return nil, err
		}
		return memoryList(data)
	case "forget":
		return change("DELETE", "memories/"+strconv.FormatInt(c.Number, 10), nil)
	case "schedules":
		data, err := get("schedules")
		if err != nil {
			return nil, err
		}
		return scheduleList(data)
	case "schedule", "pause", "deleteSchedule":
		method, path := "POST", "schedules"
		if c.ID != "" {
			if !uuid.MatchString(c.ID) {
				return nil, invalid
			}
			method, path = "PATCH", "schedules/"+c.ID
		}
		if c.Kind == "deleteSchedule" && c.ID != "" {
			return change("DELETE", path, nil)
		}
		if c.Kind == "pause" && c.ID != "" {
			return change("PATCH", path, object{"enabled": c.Enabled})
		}
		if c.Kind != "schedule" {
			return nil, invalid
		}
		at, err := time.ParseInLocation("2006-01-02 15:04", c.Mode, time.Local)
		if err != nil || at.Format("2006-01-02 15:04") != c.Mode || !at.After(time.Now()) {
			return nil, failure(400, "date")
		}
		body := object{"title": c.Text, "prompt": c.Extra, "nextRunAt": at.UnixMilli(), "intervalMinutes": nil}
		if method == "POST" {
			body["threadId"] = c.Thread
		}
		if c.Number > 0 {
			body["intervalMinutes"] = c.Number
		}
		return change(method, path, body)
	case "kashka":
		return get(cat + "/" + c.Thread)
	case "toySend":
		body := object{"text": c.Text, "revision": c.Number, "requestId": c.ID}
		if c.Thread != "" {
			body["threadId"] = c.Thread
		}
		return change("POST", cat, body)
	case "voice", "transcribe", "download", "image", "avatar":
		return s.media(ctx, who, c)
	case "zones":
		return zones(c.Text), nil
	}
	return nil, errors.New("unknown command")
}
