package core

import (
	"io"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"sync/atomic"

	"github.com/metacubex/http"
)

const maxLocalHTTPURL = 4096

type localHTTPKey struct {
	scheme string
	host   string
	port   uint16
	path   string
}

type localHTTPReply struct {
	status      int
	contentType string
	body        string
	location    string
}

type localHTTPRules struct {
	mappings localHTTPTable
	rewrites []localHTTPRewrite
}

var currentHTTPRules atomic.Pointer[localHTTPRules]

func compileLocalHTTPRules(options CoreOptions) (*localHTTPRules, error) {
	if len(options.HTTPMapLocal) == 0 && len(options.HTTPURLRewrite) == 0 {
		return nil, nil
	}
	mappings, err := compileHTTPMapLocal(options.HTTPMapLocal)
	if err != nil {
		return nil, err
	}
	rewrites, err := compileHTTPURLRewrite(options.HTTPURLRewrite)
	if err != nil {
		return nil, err
	}
	return &localHTTPRules{mappings: mappings, rewrites: rewrites}, nil
}

func (rules *localHTTPRules) match(key localHTTPKey) (localHTTPReply, bool) {
	for _, rule := range rules.rewrites {
		if rule.matches(key) {
			return rule.reply(key.path), true
		}
	}
	reply, ok := rules.mappings[key]
	return reply, ok
}

func parseLocalHTTPURL(raw string) (localHTTPKey, bool) {
	key, ok := parseLocalWebURL(raw)
	return key, ok && key.scheme == "http"
}

func parseLocalWebURL(raw string) (localHTTPKey, bool) {
	if len(raw) > maxLocalHTTPURL || strings.ContainsAny(raw, "?#\\") {
		return localHTTPKey{}, false
	}
	for i := range len(raw) {
		if raw[i] <= ' ' || raw[i] > '~' {
			return localHTTPKey{}, false
		}
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.User != nil {
		return localHTTPKey{}, false
	}
	return localHTTPDestination(u)
}

func localHTTPDestination(u *url.URL) (localHTTPKey, bool) {
	if u.Host == "" || strings.HasSuffix(u.Host, ":") ||
		len(u.Path) > maxLocalHTTPURL || len(u.RawPath) > maxLocalHTTPURL {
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
	if u.Scheme == "https" {
		port = 443
	}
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
	return localHTTPKey{scheme: u.Scheme, host: host, port: port, path: path}, true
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
	rules := currentHTTPRules.Load()
	if rules == nil || !isRunning.Load() ||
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
	// The proxy still has both the absolute request target and the separate Host header here.
	if req.Host != "" && req.Host != req.URL.Host {
		other, ok := localHTTPDestination(&url.URL{Host: req.Host})
		if !ok || other.host != key.host || other.port != key.port {
			return nil
		}
	}
	reply, ok := rules.match(key)
	if !ok {
		return nil
	}
	var body io.ReadCloser = http.NoBody
	if req.Method != http.MethodHead && reply.body != "" {
		body = io.NopCloser(strings.NewReader(reply.body))
	}
	headers := http.Header{
		"Cache-Control":           {"no-store"},
		"X-Content-Type-Options":  {"nosniff"},
		"Content-Security-Policy": {"sandbox; default-src 'none'"},
	}
	if reply.contentType != "" {
		headers.Set("Content-Type", reply.contentType)
	}
	if reply.location != "" {
		headers.Set("Location", reply.location)
		headers.Set("Referrer-Policy", "no-referrer")
	}
	return &http.Response{
		Request:       req,
		Proto:         req.Proto,
		ProtoMajor:    req.ProtoMajor,
		ProtoMinor:    req.ProtoMinor,
		StatusCode:    reply.status,
		Body:          body,
		ContentLength: int64(len(reply.body)),
		Header:        headers,
	}
}
