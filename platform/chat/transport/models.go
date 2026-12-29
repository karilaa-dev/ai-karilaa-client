package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

const dateFormat = "2006-01-02 15:04"

func localZone() string {
	if path, err := filepath.EvalSymlinks("/etc/localtime"); err == nil {
		if _, zone, found := strings.Cut(path, "/zoneinfo/"); found {
			return zone
		}
	}
	if zone := time.Local.String(); zone != "Local" {
		return zone
	}
	return ""
}

func clock() object {
	now := time.Now()
	_, offset := now.Zone()
	sign := "+"
	if offset < 0 {
		sign = "-"
		offset = -offset
	}
	suffix := fmt.Sprintf("UTC%s%d", sign, offset/3600)
	if offset%3600 != 0 {
		suffix += fmt.Sprintf(":%02d", (offset%3600)/60)
	}
	return object{"zone": localZone(), "now": now.Format("15:04"), "hour": now.Hour(), "offset": suffix,
		"next": now.Add(time.Hour).Truncate(time.Minute).Format(dateFormat)}
}

func zones(query string) object {
	list := []string{"UTC"}
	f, err := os.Open("/usr/share/zoneinfo/zone.tab")
	if err == nil {
		defer f.Close()
		scan := bufio.NewScanner(f)
		for scan.Scan() {
			if line := scan.Text(); !strings.HasPrefix(line, "#") {
				if parts := strings.Fields(line); len(parts) >= 3 {
					list = append(list, parts[2])
				}
			}
		}
	} else {
		list = append(list, "America/Los_Angeles", "America/New_York", "Europe/London", "Europe/Kyiv", "Europe/Moscow", "Europe/Berlin", "Asia/Tokyo")
	}
	sort.Strings(list[1:])
	matches := make([]string, 0, 32)
	query = strings.ToLower(strings.ReplaceAll(strings.TrimSpace(query), " ", "_"))
	for _, zone := range list {
		if strings.Contains(strings.ToLower(zone), query) {
			matches = append(matches, zone)
		}
	}
	return object{"items": matches}
}

type workspace struct {
	Name     string `json:"name"`
	DeviceID string `json:"deviceId"`
	Folder   string `json:"folder"`
	Mode     string `json:"mode"`
}
type threadInfo struct {
	ID            string    `json:"id"`
	Title         string    `json:"title"`
	Preview       string    `json:"preview"`
	LastActivity  int64     `json:"lastActivity"`
	LastMessageID int64     `json:"lastMessageId"`
	Archived      bool      `json:"archived"`
	Unread        bool      `json:"unread"`
	Device        workspace `json:"device"`
	Activity      struct {
		State string `json:"state"`
	} `json:"activity"`
	SearchMatch struct {
		MessageID int64  `json:"messageId"`
		Text      string `json:"text"`
	} `json:"searchMatch"`
	Group int    `json:"group"`
	Stamp string `json:"stamp"`
}

func (t *threadInfo) format(now time.Time) {
	at := time.UnixMilli(t.LastActivity).In(now.Location())
	y, m, d := now.Date()
	ay, am, ad := at.Date()
	days := int(time.Date(y, m, d, 0, 0, 0, 0, time.UTC).Sub(time.Date(ay, am, ad, 0, 0, 0, 0, time.UTC)).Hours() / 24)
	switch {
	case days <= 0:
		t.Group = 0
	case days == 1:
		t.Group = 1
	case days < 7:
		t.Group = 2
	case days < 30:
		t.Group = 3
	default:
		t.Group = 4
	}
	if days < 2 {
		t.Stamp = at.Format("15:04")
	} else {
		t.Stamp = at.Format("02.01")
	}
	t.Preview = strings.Join(strings.Fields(t.Preview), " ")
}
func threadList(b []byte) (any, error) {
	var p struct {
		Items      []threadInfo `json:"items"`
		NextOffset int          `json:"nextOffset"`
	}
	if err := json.Unmarshal(b, &p); err != nil {
		return nil, err
	}
	now := time.Now()
	for i := range p.Items {
		p.Items[i].format(now)
	}
	if p.Items == nil {
		p.Items = []threadInfo{}
	}
	return p, nil
}

type attachment struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Size     int64  `json:"size"`
	MimeType string `json:"mimeType"`
	Caption  string `json:"caption"`
	Kind     string `json:"kind"`
}
type question struct {
	Title   string `json:"title"`
	Choices []struct {
		Label       string `json:"label"`
		Description string `json:"description,omitempty"`
	} `json:"choices,omitempty"`
	Multiple bool `json:"multiple,omitempty"`
}
type questionState struct {
	Step     int      `json:"step"`
	Selected [][]int  `json:"selected,omitempty"`
	Custom   []string `json:"custom,omitempty"`
}
type message struct {
	ThreadID        string          `json:"threadId"`
	Day             string          `json:"day"`
	Answerable      bool            `json:"answerable"`
	QuestionAsync   bool            `json:"questionAsync,omitempty"`
	Progress        *questionState  `json:"questionProgress,omitempty"`
	Blocks          []block         `json:"blocks,omitempty"`
	Cards           []block         `json:"cards,omitempty"`
	Tools           []block         `json:"tools,omitempty"`
	ID              int64           `json:"id"`
	CreatedAt       int64           `json:"createdAt"`
	Role            string          `json:"role"`
	Text            string          `json:"text"`
	Thinking        string          `json:"thinking"`
	CanFork         bool            `json:"canFork"`
	Stamp           string          `json:"stamp"`
	Attachments     []attachment    `json:"attachments"`
	QuestionID      int64           `json:"questionId"`
	QuestionOptions []string        `json:"questionOptions"`
	BrowserOrigin   string          `json:"browserOrigin"`
	OpenUI          string          `json:"openui"`
	ToolActivity    json.RawMessage `json:"toolActivity,omitempty"`
	QuestionItems   []question      `json:"questionItems,omitempty"`
}
type history struct {
	NewerCursor      int64      `json:"newerCursor"`
	AutoLoadMaxBytes int64      `json:"autoLoadMaxBytes"`
	Thread           threadInfo `json:"thread"`
	Messages         []message  `json:"messages"`
	OlderCursor      int64      `json:"olderCursor"`
	Draft            struct {
		Text     string `json:"text"`
		Thinking string `json:"thinking"`
	} `json:"draft"`
}

func conversation(b []byte) (any, error) {
	var v history
	if err := json.Unmarshal(b, &v); err != nil {
		return nil, err
	}
	now := time.Now()
	v.Thread.format(now)
	lastChat, lastInput := -1, -1
	for i, m := range v.Messages {
		if m.Role != "system" {
			lastChat = i
		}
		if m.Role == "user" || len(m.QuestionItems) > 0 || len(m.QuestionOptions) > 0 {
			lastInput = i
		}
	}
	for i := range v.Messages {
		m := &v.Messages[i]
		last := len(v.Messages) - 1
		if m.BrowserOrigin != "" {
			last = lastChat
		} else if m.QuestionAsync {
			last = lastInput
		}
		m.Answerable = i == last && m.Role == "assistant" && m.ThreadID == v.Thread.ID && v.NewerCursor == 0 && !v.Thread.Archived && (m.BrowserOrigin != "" || len(m.QuestionOptions) > 0 || len(m.QuestionItems) > 0)
		m.formatBody()
		at := time.UnixMilli(m.CreatedAt)
		m.Stamp = at.Format("15:04")
		m.Day = at.Format("02.01.2006")
		if m.Day == now.Format("02.01.2006") {
			m.Day = ""
		}
		if m.Attachments == nil {
			m.Attachments = []attachment{}
		}
		if m.QuestionOptions == nil {
			m.QuestionOptions = []string{}
		}
	}
	if v.Messages == nil {
		v.Messages = []message{}
	}
	return v, nil
}

// Keep memory topic precedence consistent with the website.
var topics = []struct {
	name    string
	pattern *regexp.Regexp
}{
	{"replies", regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:repl(?:y|ies)|answers?|responses?|briefings?|metric units|ответ|отвеча|язык|единиц измер)`)},
	{"food", regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:food|meals?|vegetarian|vegan|cook|diet|eat|dinner|breakfast|lunch|coffee|recipe|ед[ауые]|питан|вегетар|веган|готови|рецепт|кофе|завтрак|обед|ужин)`)},
	{"travel", regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:travel|flights?|trips?|hotel|hiking|hikes?|trails?|vacation|путешеств|поездк|перел[её]т|отел|поход|отпуск)`)},
	{"work", regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:work|project|team|colleague|meeting|code|programming|работ|проект|коллег|программир|команд)`)},
	{"personal", regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:family|my name|birthday|live[sd]? in|hobby|семь|зовут|жив[уё]|день рождения|хобби)`)},
}

func memoryList(data []byte) (any, error) {
	var result struct {
		Items []struct {
			ID    int64  `json:"id"`
			Text  string `json:"text"`
			Date  string `json:"date"`
			Topic string `json:"topic"`
		} `json:"items"`
		Total int  `json:"total"`
		Next  *int `json:"nextOffset"`
	}
	if err := json.Unmarshal(data, &result); err != nil {
		return nil, err
	}
	for i := range result.Items {
		item := &result.Items[i]
		item.Topic = "other"
		for _, matcher := range topics {
			if matcher.pattern.MatchString(item.Text) {
				item.Topic = matcher.name
				break
			}
		}
	}
	return result, nil
}

func scheduleList(b []byte) (any, error) {
	var p struct {
		Items []struct {
			ID              string `json:"id"`
			ThreadID        string `json:"threadId"`
			Title           string `json:"title"`
			Prompt          string `json:"prompt"`
			NextRunAt       int64  `json:"nextRunAt"`
			IntervalMinutes int    `json:"intervalMinutes"`
			Enabled         bool   `json:"enabled"`
			Stamp           string `json:"stamp"`
		} `json:"items"`
	}
	if err := json.Unmarshal(b, &p); err != nil {
		return nil, err
	}
	for i := range p.Items {
		p.Items[i].Stamp = time.UnixMilli(p.Items[i].NextRunAt).Format(dateFormat)
	}
	return p, nil
}
