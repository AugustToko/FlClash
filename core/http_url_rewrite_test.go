package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/metacubex/http"
	"github.com/metacubex/mihomo/component/auth"
	"github.com/metacubex/mihomo/config"
	authStore "github.com/metacubex/mihomo/listener/auth"
)

func TestHTTPURLRewriteValidation(t *testing.T) {
	const pattern = "http://a.test/api/*"
	reject := func(rules ...HTTPURLRewriteRule) {
		t.Helper()
		table, err := compileHTTPURLRewrite(rules)
		var failure *MethodError
		if table != nil || !errors.As(err, &failure) || failure.Code != "invalid_arguments" {
			t.Fatalf("got %v, %v, want invalid_arguments", table, err)
		}
		if strings.Contains(err.Error(), "secret") {
			t.Fatal("a configured value appeared in a validation error")
		}
	}
	for _, raw := range []string{
		"", "/relative", "https://a.test/", "http://a.test**", "http://*.test/",
		"http://a.test/*/b", "http://a.test/**", "http://a.test/ap%i*", "http://a.test/\r\n",
		"http://a.test/api?secret", "http://a.test/#secret", "http://user:secret@a.test/",
		"http://a.test/" + strings.Repeat("x", maxLocalHTTPURL),
	} {
		reject(HTTPURLRewriteRule{Pattern: raw, Action: "reject"})
	}
	for _, raw := range []string{
		"", "/relative", "//b.test/", "ws://b.test/", "https://b.test:", "http://b.test:0/",
		"https://b.test:65536/", "http://b.test/**", "http://*.test/", "https://b.test/$2",
		"https://b.test/$1/$1", "https://b.test/$1/end", "https://b.test/$10", "https://$1",
		"https://secret@b.test/", "https://b.test/?secret", "https://b.test/#secret",
		"https://b.test/\r\nX: secret", "https://b.test/\\x", "https://b.test/%zz",
		"https://b.test/" + strings.Repeat("x", maxLocalHTTPURL),
		"http://A.test:80/api/$1", "http://a.test/api/loop",
	} {
		reject(HTTPURLRewriteRule{Pattern: pattern, Action: "302", Destination: raw})
	}
	for _, action := range []string{"", "301", "308", "header", "secret", "reject"} {
		reject(HTTPURLRewriteRule{Pattern: pattern, Action: action, Destination: "http://b.test/"})
	}
	reject(HTTPURLRewriteRule{Pattern: "http://a.test/", Action: "307", Destination: "http://b.test/$1"})
	reject(HTTPURLRewriteRule{Pattern: "http://a.test/", Action: "307", Destination: "HTTP://A.test:080"})
	reject(
		HTTPURLRewriteRule{Pattern: pattern, Action: "reject"},
		HTTPURLRewriteRule{Pattern: "http://A.test:80/api/*", Action: "307", Destination: "https://b.test/"},
	)
	reject(
		HTTPURLRewriteRule{Pattern: "http://[0:0::1]/*", Action: "reject"},
		HTTPURLRewriteRule{Pattern: "http://[::1]:80/*", Action: "reject"},
	)
	rules := make([]HTTPURLRewriteRule, maxHTTPURLRewriteRules)
	for i := range rules {
		rules[i] = HTTPURLRewriteRule{Pattern: fmt.Sprintf("http://a.test/api/%d*", i), Action: "307", Destination: "https://a.test/api/$1"}
	}
	if _, err := compileHTTPURLRewrite(rules); err != nil {
		t.Fatal(err)
	}
	reject(append(rules, HTTPURLRewriteRule{Pattern: pattern, Action: "reject"})...)
}

func TestHTTPURLRewriteProxyOrderAndHotReload(t *testing.T) {
	const target = "http://a.test/api/a%2Fb"
	const prefix = " " + target + "?secret=private HTTP/1.1\r\nHost: A.TEST:80\r\nProxy-Connection: keep-alive\r\n\r\n"
	const broad = "http://a.test/api/*"
	redirect := HTTPURLRewriteRule{Pattern: broad, Action: "307", Destination: "https://b.test:8443/new/$1"}
	block := HTTPURLRewriteRule{Pattern: target, Action: "reject"}
	options := CoreOptions{
		HTTPMapLocal:   []HTTPMapLocalRule{{URL: target, Body: "mapped"}},
		HTTPURLRewrite: []HTTPURLRewriteRule{redirect, block},
	}
	withHTTPOptions(t, options)
	withSkipCertVerify(t, false)
	proxy := openLocalHTTPProxy(t, "[::1]:8082", authStore.Nil)

	check := func(method string, status int, location string) {
		t.Helper()
		resp, body := proxy.exchange(t, method+prefix)
		if resp.StatusCode != status || resp.Header.Get("Location") != location ||
			resp.Close || body != "" || resp.ContentLength > 0 || proxy.tunnel.calls.Load() != 0 {
			t.Fatalf("%s: status %d, headers %v, body %q, length %d, close %t, forwarded %d",
				method, resp.StatusCode, resp.Header, body, resp.ContentLength, resp.Close, proxy.tunnel.calls.Load())
		}
		if resp.Header.Get("Cache-Control") != "no-store" || resp.Header.Get("X-Content-Type-Options") != "nosniff" ||
			location != "" && resp.Header.Get("Referrer-Policy") != "no-referrer" {
			t.Errorf("missing safety headers: %v", resp.Header)
		}
	}
	check("HEAD", 307, "https://b.test:8443/new/a%2Fb")
	check("GET", 307, "https://b.test:8443/new/a%2Fb")
	options.HTTPURLRewrite = []HTTPURLRewriteRule{block, redirect}
	if err := applyOptions(options); err != nil {
		t.Fatal(err)
	}
	check("HEAD", 403, "")
	check("GET", 403, "")
	options.HTTPURLRewrite = []HTTPURLRewriteRule{{Pattern: target, Action: "302", Destination: "http://b.test/landing"}}
	if err := applyOptions(options); err != nil {
		t.Fatal(err)
	}
	check("GET", 302, "http://b.test/landing")
	options.HTTPURLRewrite = nil
	if err := applyOptions(options); err != nil {
		t.Fatal(err)
	}
	_, body := proxy.exchange(t, "GET"+prefix)
	if body != "mapped" || proxy.tunnel.calls.Load() != 0 {
		t.Fatalf("rewrite disabled: got %q, forwarded %d", body, proxy.tunnel.calls.Load())
	}
	if err := applyOptions(CoreOptions{}); err != nil {
		t.Fatal(err)
	}
	_, body = proxy.exchange(t, "GET"+prefix)
	if body != "origin" || proxy.tunnel.calls.Load() != 1 {
		t.Fatalf("both disabled: got %q, forwarded %d", body, proxy.tunnel.calls.Load())
	}
}

func TestHTTPURLRewriteCaptureIsAnEscapedPathSuffix(t *testing.T) {
	const target = "https://b.test/files/"
	withHTTPOptions(t, CoreOptions{HTTPURLRewrite: []HTTPURLRewriteRule{
		{Pattern: "http://[0:0::1]:8080/v1/*", Action: "302", Destination: target + "$1"},
	}})
	for _, tc := range []struct{ path, want string }{
		{"/v1/", target},
		{"/v1/%61%2fb%3Fx=1?ignored", target + "%61%2fb%3Fx=1"},
		{"/v1/child/$1/%0D%0A", target + "child/$1/%0D%0A"},
		{"/v1//other.test/one", target + "/other.test/one"},
		{"/v1", ""},
		{"/V1/path", ""},
		{"/v1%2Fpath", ""},
		{"/v1/a[b]", ""},
	} {
		req, err := http.NewRequest(http.MethodGet, "http://[::1]:8080"+tc.path, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.RemoteAddr = "127.0.0.1:9191"
		resp := localHTTPResponse(req)
		if tc.want == "" {
			if resp != nil {
				t.Errorf("unexpected match for %s", tc.path)
			}
		} else if resp == nil || resp.StatusCode != 302 || resp.Header.Get("Location") != tc.want {
			t.Errorf("path %q: got %v, want %q", tc.path, resp, tc.want)
		}
	}
	for _, extra := range []int{0, 1} {
		req, err := http.NewRequest(http.MethodGet, "http://[::1]:8080/v1/"+strings.Repeat("x", maxLocalHTTPURL-len(target)+extra), nil)
		if err != nil {
			t.Fatal(err)
		}
		req.RemoteAddr = "127.0.0.1:9191"
		resp := localHTTPResponse(req)
		if resp == nil || extra == 0 && (resp.StatusCode != 302 || len(resp.Header.Get("Location")) != maxLocalHTTPURL) ||
			extra == 1 && (resp.StatusCode != 414 || resp.Header.Get("Location") != "") {
			t.Errorf("incorrect handling of expanded length %d", maxLocalHTTPURL+extra)
		}
	}
}

func TestHTTPURLRewriteOnlyForLocalAuthenticatedBodylessHTTP(t *testing.T) {
	const local = "127.0.0.1:8082"
	const start = "GET http://a.test/view HTTP/1.1\r\nHost: a.test\r\n"
	const authHeader = "Proxy-Authorization: Basic dXNlcjpwYXNz\r\n"
	withHTTPOptions(t, CoreOptions{HTTPURLRewrite: []HTTPURLRewriteRule{
		{Pattern: "http://a.test/*", Action: "302", Destination: "https://b.test/$1"},
	}})
	store := authStore.NewAuthStore(auth.NewAuthenticator([]auth.AuthUser{{User: "user", Pass: "pass"}}))
	for _, tc := range []struct {
		name, peer, request string
		status              int
		forwarded           int32
	}{
		{"unauthenticated", local, start + "\r\n", 407, 0},
		{"invalid auth", local, start + "Proxy-Authorization: Basic dXNlcjpiYWQ=\r\n\r\n", 403, 0},
		{"authenticated", local, start + authHeader + "\r\n", 302, 0},
		{"LAN", "192.0.2.1:8082", start + authHeader + "\r\n", 200, 1},
		{"GET body", local, start + authHeader + "Content-Length: 3\r\n\r\nabc", 200, 1},
		{"chunked", local, start + authHeader + "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n", 200, 1},
		{"POST", local, "POST http://a.test/view HTTP/1.1\r\nHost: a.test\r\n" + authHeader + "\r\n", 200, 1},
		{"authority mismatch", local, "GET http://a.test/view HTTP/1.1\r\nHost: b.test\r\n" + authHeader + "\r\n", 200, 1},
		{"upgrade", local, start + authHeader + "Connection: Upgrade\r\nUpgrade: websocket\r\n\r\n", 200, 1},
		{"tunnel", local, "CONNECT a.test:443 HTTP/1.1\r\nHost: a.test:443\r\n" + authHeader + "\r\n", 200, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			proxy := openLocalHTTPProxy(t, tc.peer, store)
			resp, _ := proxy.exchange(t, tc.request)
			if resp.StatusCode != tc.status || (resp.Header.Get("Location") != "") != (tc.status == 302) {
				t.Errorf("status %d, headers %v", resp.StatusCode, resp.Header)
			}
			if tc.name != "tunnel" && proxy.tunnel.calls.Load() != tc.forwarded {
				t.Errorf("forwarded %d times, want %d", proxy.tunnel.calls.Load(), tc.forwarded)
			}
		})
	}
}

func TestHTTPURLRewriteOptionsRejectWholeBatch(t *testing.T) {
	withCurrentConfig(t, &config.Config{General: &config.General{}, Controller: &config.Controller{}})
	withSkipCertVerify(t, false)
	withLocalHTTP(t)
	var setup SetupParams
	if err := json.Unmarshal([]byte(`{"options":{"http-map-local":[{"url":"http://b.test/"}],"http-url-rewrite":[{"pattern":"http://a.test/*","action":"307","destination":"https://b.test/$1"}]}}`), &setup); err != nil {
		t.Fatal(err)
	}
	if err := applyOptions(setup.Options); err != nil {
		t.Fatal(err)
	}
	before := currentHTTPRules.Load()
	if before == nil || len(before.mappings) != 1 || len(before.rewrites) != 1 {
		t.Fatal("missing setup options")
	}
	lan := true
	bad := setup.Options
	bad.HTTPMapLocal = []HTTPMapLocalRule{{URL: "http://new.test/"}}
	bad.HTTPURLRewrite = append(bad.HTTPURLRewrite, HTTPURLRewriteRule{Pattern: "https://invalid.test/", Action: "reject"})
	bad.SkipCertVerify = true
	err := updateConfig(&UpdateParams{AllowLan: &lan, Options: &bad})
	if err == nil || currentHTTPRules.Load() != before || skipCertVerify.Load() || currentConfig.General.AllowLan {
		t.Fatal("invalid rewrite partially published options")
	}
	if err := updateConfig(&UpdateParams{}); err != nil || currentHTTPRules.Load() != before {
		t.Fatal("unrelated update replaced rules")
	}
	for _, raw := range []string{`{"http-url-rewrite":[]}`, `{"http-url-rewrite":null}`, `{}`} {
		currentHTTPRules.Store(before)
		var options CoreOptions
		if err := json.Unmarshal([]byte(raw), &options); err != nil {
			t.Fatal(err)
		}
		if err := updateConfig(&UpdateParams{Options: &options}); err != nil || currentHTTPRules.Load() != nil {
			t.Fatalf("%s should disable URL rewrite: %v", raw, err)
		}
	}
}
