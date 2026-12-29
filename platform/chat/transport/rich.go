package main

import (
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
	"text/scanner"
)

type block struct {
	Kind  string   `json:"kind"`
	Text  string   `json:"text"`
	Value string   `json:"value"`
	Cells []string `json:"cells,omitempty"`
}

var inlineText = regexp.MustCompile("\\*\\*([^*\\n]+)\\*\\*|\\*([^*\\n]+)\\*|`([^`\\n]+)`")

func markdown(text string) []block {
	out := make([]block, 0)
	if len(text) > 128<<10 {
		return []block{{Kind: "text", Text: text}}
	}
	var lines []string
	mode := "text"
	language := ""
	flush := func() {
		if len(lines) == 0 {
			return
		}
		value := strings.Join(lines, "\n")
		if mode != "code" {
			value = inlineText.ReplaceAllString(value, "$1$2$3")
		}
		out = append(out, block{Kind: mode, Text: value, Value: language})
		lines = nil
	}
	for _, line := range strings.Split(text, "\n") {
		if len(out) > 350 {
			return []block{{Kind: "text", Text: text}}
		}
		if strings.HasPrefix(line, "```") {
			flush()
			if mode == "code" {
				mode = "text"
				language = ""
			} else {
				mode = "code"
				language = strings.TrimSpace(line[3:])
			}
		} else if mode == "code" {
			lines = append(lines, line)
		} else if strings.TrimSpace(line) == "" {
			flush()
		} else if strings.HasPrefix(line, "#") && strings.HasPrefix(strings.TrimLeft(line, "#"), " ") {
			flush()
			out = append(out, block{Kind: "heading", Text: strings.TrimSpace(strings.TrimLeft(line, "#"))})
		} else if strings.HasPrefix(line, "- ") || strings.HasPrefix(line, "* ") {
			lines = append(lines, "•  "+line[2:])
		} else if strings.HasPrefix(line, "> ") {
			flush()
			out = append(out, block{Kind: "quote", Text: line[2:]})
		} else {
			lines = append(lines, line)
		}
	}
	flush()
	return out
}

// Read the data portion of common OpenUI cards. Only inert layout, text and
// draft suggestions are produced. No expression, URL or callback is executed.
type element struct {
	kind, value string
	args        []element
}
type parser struct {
	scan  scanner.Scanner
	token rune
	bad   bool
	count int
}

func (p *parser) next() { p.token = p.scan.Scan() }
func (p *parser) read(depth int) element {
	p.count++
	if depth > 18 || p.count > 1500 || p.bad {
		p.bad = true
		return element{}
	}
	n := element{value: p.scan.TokenText()}
	if p.token == scanner.String {
		n.value, _ = strconv.Unquote(n.value)
		p.next()
		return n
	}
	if p.token == scanner.Int || p.token == scanner.Float {
		p.next()
		return n
	}
	stop := ')'
	if p.token == '[' {
		stop = ']'
		n.kind = "array"
	} else if p.token == scanner.Ident {
		p.next()
		if p.token != '(' {
			n.kind = "ref"
			return n
		}
		n.kind = n.value
	} else {
		p.bad = true
		return n
	}
	p.next()
	for !p.bad && p.token != stop {
		n.args = append(n.args, p.read(depth+1))
		if p.token != ',' {
			break
		}
		p.next()
	}
	if p.token != stop {
		p.bad = true
		return n
	}
	p.next()
	return n
}
func (n element) arg(i int) element {
	if i < len(n.args) {
		return n.args[i]
	}
	return element{}
}
func cards(text string) []block {
	if text == "" {
		return nil
	}
	fallback := []block{{Kind: "external"}}
	if len(text) > 128<<10 {
		return fallback
	}
	p := parser{}
	p.scan.Init(strings.NewReader(text))
	p.scan.Mode = scanner.ScanIdents | scanner.ScanStrings | scanner.ScanInts | scanner.ScanFloats
	p.scan.Error = func(*scanner.Scanner, string) { p.bad = true }
	p.next()
	defs := map[string]element{}
	for p.token == scanner.Ident && !p.bad {
		ident := p.scan.TokenText()
		p.next()
		if p.token != '=' {
			return fallback
		}
		p.next()
		defs[ident] = p.read(0)
	}
	root, ok := defs["root"]
	if !ok || p.bad || p.token != scanner.EOF {
		return fallback
	}
	var out []block
	budget := 512
	var walk func(element, int)
	walk = func(n element, depth int) {
		budget--
		if depth > 20 || budget < 0 {
			p.bad = true
			return
		}
		switch n.kind {
		case "ref":
			child, ok := defs[n.value]
			if !ok {
				p.bad = true
				return
			}
			walk(child, depth+1)
		case "array", "Stack", "Row", "Column", "Grid":
			for _, child := range n.args {
				walk(child, depth+1)
			}
		case "Card":
			if n.arg(0).kind == "" {
				out = append(out, block{Kind: "heading", Text: n.arg(0).value})
				walk(n.arg(1), depth+1)
			} else {
				walk(n.arg(0), depth+1)
			}
		case "Table":
			if n.arg(0).value != "" {
				out = append(out, block{Kind: "caption", Text: n.arg(0).value})
			}
			rows := append([]element{n.arg(1)}, n.arg(2).args...)
			for i, row := range rows {
				b := block{Kind: "row"}
				if i == 0 {
					b.Kind = "header"
				}
				for _, cell := range row.args {
					b.Cells = append(b.Cells, cell.value)
				}
				if len(b.Cells) > 0 {
					out = append(out, b)
				}
			}
		case "Text", "Heading", "Title", "Badge", "Label", "Markdown":
			out = append(out, block{Kind: "text", Text: n.arg(0).value})
		case "Button":
			out = append(out, block{Kind: "suggestion", Text: n.arg(0).value, Value: n.arg(1).value})
		case "Image":
			if !strings.HasPrefix(n.arg(0).value, "file:") {
				p.bad = true
			} else {
				out = append(out, block{Kind: "image", Value: strings.TrimPrefix(n.arg(0).value, "file:"), Text: n.arg(2).value})
			}
		default:
			p.bad = true
		}
	}
	walk(root, 0)
	if p.bad || len(out) > 128 {
		return fallback
	}
	return out
}

func (m *message) formatBody() {
	if m.Role != "assistant" {
		return
	}
	m.Blocks = markdown(m.Text)
	for _, b := range cards(m.OpenUI) {
		if b.Kind == "image" {
			for i := range m.Attachments {
				if m.Attachments[i].ID == b.Value && b.Text != "" {
					m.Attachments[i].Caption = b.Text
				}
			}
		} else {
			m.Cards = append(m.Cards, b)
		}
	}
	var activity struct {
		Calls []struct {
			Name, Status string
			Args, Result *struct{ Text string }
		}
	}
	if len(m.ToolActivity) > 0 && json.Unmarshal(m.ToolActivity, &activity) == nil {
		for _, call := range activity.Calls {
			details := ""
			if call.Args != nil {
				details = call.Args.Text
			}
			if call.Result != nil {
				details += "\n" + call.Result.Text
			}
			m.Tools = append(m.Tools, block{Kind: call.Status, Text: call.Name, Value: strings.TrimSpace(details)})
		}
	}
}
