package core

import (
	"fmt"
	"mime"
	"strings"

	"github.com/metacubex/http"
)

const (
	maxHTTPMapLocalRules       = 64
	maxHTTPMapLocalContentType = 256
	maxHTTPMapLocalBody        = 64 << 10
	maxHTTPMapLocalTotal       = 256 << 10
)

type HTTPMapLocalRule struct {
	URL         string `json:"url"`
	Status      *int   `json:"status,omitempty"`
	ContentType string `json:"contentType,omitempty"`
	Body        string `json:"body,omitempty"`
}

type localHTTPTable map[localHTTPKey]localHTTPReply

func compileHTTPMapLocal(rules []HTTPMapLocalRule) (localHTTPTable, error) {
	if len(rules) == 0 {
		return nil, nil
	}
	if len(rules) > maxHTTPMapLocalRules {
		return nil, &MethodError{Code: "invalid_arguments", Message: "too many http-map-local rules"}
	}
	table := make(localHTTPTable, len(rules))
	total := 0
	for i, rule := range rules {
		invalid := func(reason string) error {
			return &MethodError{Code: "invalid_arguments", Message: fmt.Sprintf("http-map-local[%d]: %s", i, reason)}
		}
		key, ok := parseLocalHTTPURL(rule.URL)
		if !ok {
			return nil, invalid("invalid HTTP URL")
		}
		if _, exists := table[key]; exists {
			return nil, invalid("duplicate HTTP URL")
		}
		status := http.StatusOK
		if rule.Status != nil {
			status = *rule.Status
		}
		if status < 200 || status == 204 || status == 205 || (status >= 300 && status < 400) || status > 599 {
			return nil, invalid("invalid response status")
		}
		contentType := rule.ContentType
		if contentType == "" {
			contentType = "text/plain; charset=utf-8"
		}
		if !validLocalContentType(contentType) {
			return nil, invalid("invalid content type")
		}
		total += len(rule.Body)
		if len(rule.Body) > maxHTTPMapLocalBody || total > maxHTTPMapLocalTotal {
			return nil, invalid("response body limit exceeded")
		}
		table[key] = localHTTPReply{status: status, contentType: contentType, body: rule.Body}
	}
	return table, nil
}

func validLocalContentType(value string) bool {
	if len(value) > maxHTTPMapLocalContentType {
		return false
	}
	for i := range len(value) {
		if value[i] < ' ' || value[i] > '~' {
			return false
		}
	}
	media, _, err := mime.ParseMediaType(value)
	return err == nil && strings.Contains(media, "/") && !strings.Contains(media, "*")
}
