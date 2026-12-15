package core

import (
	"fmt"
	"strings"

	"github.com/metacubex/http"
)

const maxHTTPURLRewriteRules = 64

type HTTPURLRewriteRule struct {
	Pattern     string `json:"pattern"`
	Action      string `json:"action"`
	Destination string `json:"destination,omitempty"`
}

type localHTTPRewrite struct {
	source      localHTTPKey
	wildcard    bool
	status      int
	destination string
	capture     bool
}

func compileHTTPURLRewrite(rules []HTTPURLRewriteRule) ([]localHTTPRewrite, error) {
	if len(rules) > maxHTTPURLRewriteRules {
		return nil, &MethodError{Code: "invalid_arguments", Message: "too many http-url-rewrite rules"}
	}
	compiled := make([]localHTTPRewrite, len(rules))
	seen := make(map[localHTTPKey]bool, len(rules))
	for i, rule := range rules {
		invalid := func(reason string) error {
			return &MethodError{Code: "invalid_arguments", Message: fmt.Sprintf("http-url-rewrite[%d]: %s", i, reason)}
		}
		source, ok := parseLocalHTTPURL(rule.Pattern)
		if !ok {
			return nil, invalid("invalid HTTP pattern")
		}
		if seen[source] {
			return nil, invalid("duplicate HTTP pattern")
		}
		seen[source] = true
		entry := &compiled[i]
		entry.source = source
		entry.source.path, entry.wildcard = strings.CutSuffix(source.path, "*")
		if strings.Contains(entry.source.path, "*") {
			return nil, invalid("invalid HTTP wildcard")
		}

		switch rule.Action {
		case "reject":
			if rule.Destination != "" {
				return nil, invalid("unexpected reject destination")
			}
			entry.status = http.StatusForbidden
			continue
		case "302":
			entry.status = http.StatusFound
		case "307":
			entry.status = http.StatusTemporaryRedirect
		default:
			return nil, invalid("invalid action")
		}

		target, ok := parseLocalWebURL(rule.Destination)
		if !ok {
			return nil, invalid("invalid redirect URL")
		}
		entry.destination, entry.capture = strings.CutSuffix(rule.Destination, "$1")
		if strings.ContainsAny(entry.destination, "*$") || entry.capture && !entry.wildcard {
			return nil, invalid("invalid redirect template")
		}
		if entry.matches(target) {
			return nil, invalid("redirect loops back to its own pattern")
		}
	}
	return compiled, nil
}

func (rule *localHTTPRewrite) matches(key localHTTPKey) bool {
	source := rule.source
	return source.scheme == key.scheme && source.host == key.host && source.port == key.port &&
		(source.path == key.path || rule.wildcard && strings.HasPrefix(key.path, source.path))
}

func (rule *localHTTPRewrite) reply(path string) localHTTPReply {
	location := rule.destination
	if rule.capture {
		suffix := path[len(rule.source.path):]
		if len(location)+len(suffix) > maxLocalHTTPURL {
			return localHTTPReply{status: http.StatusRequestURITooLong}
		}
		location += suffix
	}
	return localHTTPReply{status: rule.status, location: location}
}
