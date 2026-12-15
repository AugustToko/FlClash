package core

import (
	"fmt"
	"io"
	"mime"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"sync/atomic"

	"github.com/metacubex/http"
)

const (
	maxHTTPMapLocalRules       = 64
	maxHTTPMapLocalURL         = 4096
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

type localHTTPKey struct {
	host string
	port uint16
	path string
}

type localHTTPReply struct {
	status      int
	contentType string
	body        string
}

type localHTTPTable map[localHTTPKey]localHTTPReply

var currentHTTPMapLocal atomic.Pointer[localHTTPTable]

func compileHTTPMapLocal(rules []HTTPMapLocalRule) (*localHTTPTable, error) {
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
	return &table, nil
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

func parseLocalHTTPURL(raw string) (localHTTPKey, bool) {
	if len(raw) > maxHTTPMapLocalURL || strings.ContainsAny(raw, "?#\\") {
		return localHTTPKey{}, false
	}
	for i := range len(raw) {
		if raw[i] <= ' ' || raw[i] > '~' {
			return localHTTPKey{}, false
		}
	}
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "http" || u.User != nil {
		return localHTTPKey{}, false
	}
	return localHTTPDestination(u)
}

func localHTTPDestination(u *url.URL) (localHTTPKey, bool) {
	if u.Host == "" || strings.HasSuffix(u.Host, ":") ||
		len(u.Path) > maxHTTPMapLocalURL || len(u.RawPath) > maxHTTPMapLocalURL {
		return localHTTPKey{}, false
	}
	host := u.Hostname()
	if strings.HasPrefix(u.Host, "[") {
		addr, err := netip.ParseAddr(host)
		if err != nil || !addr.Is6() || addr.Zone() != "" {
			return localHTTPKey{}, false
		}
		host = addr.String()
	} else {
		if !validLocalHTTPHost(host) {
			return localHTTPKey{}, false
		}
		host = strings.ToLower(host)
	}
	port := uint16(80)
	if raw := u.Port(); raw != "" {
		number, err := strconv.ParseUint(raw, 10, 16)
		if err != nil || number == 0 {
			return localHTTPKey{}, false
		}
		port = uint16(number)
	}
	path := u.EscapedPath()
	// EscapedPath repairs invalid raw paths and accepts unescaped brackets.
	// Either would make the configured target disagree with the client's key.
	if (u.RawPath != "" && u.RawPath != path) || strings.ContainsAny(path, "[]") {
		return localHTTPKey{}, false
	}
	if path == "" {
		path = "/"
	}
	return localHTTPKey{host: host, port: port, path: path}, true
}

func validLocalHTTPHost(host string) bool {
	if len(host) == 0 || len(host) > 253 {
		return false
	}
	for label := range strings.SplitSeq(host, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for _, r := range label {
			if r != '-' && (r < 'a' || r > 'z') && (r < 'A' || r > 'Z') && (r < '0' || r > '9') {
				return false
			}
		}
	}
	return true
}

func localHTTPResponse(req *http.Request) *http.Response {
	table := currentHTTPMapLocal.Load()
	if table == nil || !isRunning.Load() ||
		(req.Method != http.MethodGet && req.Method != http.MethodHead) ||
		req.URL == nil || req.URL.Scheme != "http" || req.URL.User != nil || req.URL.Fragment != "" ||
		req.ContentLength != 0 || len(req.TransferEncoding) != 0 || (req.Body != nil && req.Body != http.NoBody) {
		return nil
	}
	peer, err := netip.ParseAddrPort(req.RemoteAddr)
	if err != nil || !peer.Addr().IsLoopback() {
		return nil
	}
	key, ok := localHTTPDestination(req.URL)
	if !ok {
		return nil
	}
	reply, ok := (*table)[key]
	if !ok {
		return nil
	}
	// The proxy still has both the absolute request target and the separate Host header here.
	if req.Host != "" && req.Host != req.URL.Host {
		other, ok := localHTTPDestination(&url.URL{Host: req.Host})
		if !ok || other.host != key.host || other.port != key.port {
			return nil
		}
	}
	body := io.NopCloser(strings.NewReader(reply.body))
	if req.Method == http.MethodHead {
		body = http.NoBody
	}
	return &http.Response{
		Request:       req,
		Proto:         req.Proto,
		ProtoMajor:    req.ProtoMajor,
		ProtoMinor:    req.ProtoMinor,
		StatusCode:    reply.status,
		Body:          body,
		ContentLength: int64(len(reply.body)),
		Header: http.Header{
			"Content-Type":            {reply.contentType},
			"Cache-Control":           {"no-store"},
			"X-Content-Type-Options":  {"nosniff"},
			"Content-Security-Policy": {"sandbox; default-src 'none'"},
		},
	}
}
