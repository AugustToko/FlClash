package core

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/metacubex/http"
	"github.com/metacubex/mihomo/component/auth"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	authStore "github.com/metacubex/mihomo/listener/auth"
	httpProxy "github.com/metacubex/mihomo/listener/http"
)

func mapLocalTable(t *testing.T, rules ...HTTPMapLocalRule) localHTTPTable {
	t.Helper()
	table, err := compileHTTPMapLocal(rules)
	if err != nil {
		t.Fatal(err)
	}
	return table
}

func withLocalHTTP(t *testing.T, rules ...HTTPMapLocalRule) {
	t.Helper()
	withHTTPOptions(t, CoreOptions{HTTPMapLocal: rules})
}

func withHTTPOptions(t *testing.T, options CoreOptions) {
	t.Helper()
	rules, err := compileLocalHTTPRules(options)
	if err != nil {
		t.Fatal(err)
	}
	previous := currentHTTPRules.Swap(rules)
	running := isRunning.Swap(true)
	t.Cleanup(func() {
		currentHTTPRules.Store(previous)
		isRunning.Store(running)
	})
}

func TestHTTPMapLocalUsesExactEscapedPathAndAuthority(t *testing.T) {
	withLocalHTTP(t,
		HTTPMapLocalRule{URL: "http://A.test:80", Body: "root"},
		HTTPMapLocalRule{URL: "http://a.test/a%2fb", Body: "lower"},
		HTTPMapLocalRule{URL: "http://a.test/a%2Fb", Body: "upper"},
		HTTPMapLocalRule{URL: "http://[2001:db8:0:0::1]:8080/view", Body: "v6"},
		HTTPMapLocalRule{URL: "HTTP://a.test/a-._~!$&'()*+,;=:@/%5B%5D", Body: "escaped"},
	)
	for _, tc := range []struct{ url, host, want string }{
		{"http://a.test/", "A.TEST:80", "root"},
		{"http://A.test:080/?name=value", "", "root"},
		{"http://a.test/a%2fb?name=value", "", "lower"},
		{"http://a.test/a%2Fb", "", "upper"},
		{"http://a.test/a-._~!$&'()*+,;=:@/%5B%5D", "", "escaped"},
		{"http://a.test/a-._~!$&'()*+,;=:@/[]", "", ""},
		{"http://[2001:db8::1]:8080/view", "", "v6"},
		{"http://[2001:db8::1]/view", "", ""},
		{"http://a.test/a/b", "", ""},
		{"http://a.test/A%2fb", "", ""},
		{"http://sub.a.test/", "", ""},
		{"http://a.test:81/", "", ""},
		{"http://a.test/", "b.test", ""},
		{"http://a.test/", "a.test:81", ""},
		{"http://user@a.test/", "", ""},
		{"https://a.test/", "", ""},
	} {
		request, err := http.NewRequest(http.MethodGet, tc.url, nil)
		if err != nil {
			t.Fatal(err)
		}
		request.RemoteAddr = "[::1]:8811"
		if tc.host != "" {
			request.Host = tc.host
		}
		resp := localHTTPResponse(request)
		if tc.want == "" {
			if resp != nil {
				t.Errorf("%s with Host %q: unexpected local response", tc.url, tc.host)
			}
			continue
		}
		if resp == nil {
			t.Errorf("%s: no local response", tc.url)
			continue
		}
		body, err := io.ReadAll(resp.Body)
		_ = resp.Body.Close()
		if err != nil || string(body) != tc.want {
			t.Errorf("%s: got %q, %v, want %q", tc.url, body, err, tc.want)
		}
	}
}

func TestHTTPMapLocalRejectsInvalidOrDuplicateRules(t *testing.T) {
	const valid = "http://a.test/"
	reject := func(rules ...HTTPMapLocalRule) {
		t.Helper()
		table, err := compileHTTPMapLocal(rules)
		var failure *MethodError
		if table != nil || !errors.As(err, &failure) || failure.Code != "invalid_arguments" {
			t.Fatalf("got table %p and error %v, want invalid_arguments", table, err)
		}
		if strings.Contains(err.Error(), "private-value") {
			t.Fatal("a validation error included a configured value")
		}
	}
	for _, raw := range []string{
		"", "/path", "https://a.test/", "http://", "http:opaque", "http://a.test:",
		"http://a.test:0", "http://a.test:65536", "http://a.test:not-port", "http://a..test",
		"http://-bad.test", "http://*.test", "http://[a.test]", "http://[::1%25zone]/",
		"http://user:private-value@a.test/", "http://a.test/?private-value", "http://a.test/?",
		"http://a.test/#", "http://a.test/#private-value", "http://a.test/a b", "http://a.test/%zz",
		"http://a.test/文件", "http://é.test/", "http://a.test/\r\n", "http://a.test/\\b",
		valid + strings.Repeat("a", maxLocalHTTPURL-len(valid)+1),
	} {
		reject(HTTPMapLocalRule{URL: raw})
	}
	for _, char := range "\"<>^\x60{|}[]" {
		reject(HTTPMapLocalRule{URL: valid + string(char)})
	}
	for _, status := range []int{0, 101, 199, 204, 205, 300, 302, 399, 600} {
		reject(HTTPMapLocalRule{URL: valid, Status: &status})
	}
	for _, contentType := range []string{
		"text", "*/*", "text/*", "text/plain; charset=", "text/plain\r\nX: private-value",
		"text/plain; charset=utf-8; Charset=ascii", `text/plain; x="\a"; x=a`,
		"text/plain; data=\x00", "text/plain; data=" + strings.Repeat("x", maxHTTPMapLocalContentType),
	} {
		reject(HTTPMapLocalRule{URL: valid, ContentType: contentType})
	}
	mapLocalTable(t, HTTPMapLocalRule{URL: valid, ContentType: `text/plain; x="a\;b"; X="a;b"`})
	reject(HTTPMapLocalRule{URL: valid}, HTTPMapLocalRule{URL: "http://A.TEST:80"})
	reject(HTTPMapLocalRule{URL: "http://[::1]"}, HTTPMapLocalRule{URL: "http://[0:0::1]/"})
	reject(HTTPMapLocalRule{URL: valid, Body: strings.Repeat("文", maxHTTPMapLocalBody/3+1)})

	rules := make([]HTTPMapLocalRule, maxHTTPMapLocalRules)
	for i := range rules {
		rules[i] = HTTPMapLocalRule{URL: fmt.Sprintf("%s%d", valid, i)}
		if i < maxHTTPMapLocalTotal/maxHTTPMapLocalBody {
			rules[i].Body = strings.Repeat("x", maxHTTPMapLocalBody)
		}
	}
	mapLocalTable(t, rules...)
	reject(append(rules, HTTPMapLocalRule{URL: valid})...)
	rules[len(rules)-1].Body = "x"
	reject(rules...)
}

func TestHTTPMapLocalOptionsReplaceOnlyAfterFullValidation(t *testing.T) {
	withCurrentConfig(t, &config.Config{General: &config.General{}, Controller: &config.Controller{}})
	withSkipCertVerify(t, false)
	withLocalHTTP(t)
	isRunning.Store(false)
	var setup SetupParams
	if err := json.Unmarshal([]byte(`{"options":{"http-map-local":[{"url":"http://a.test/","status":null}]}}`), &setup); err != nil {
		t.Fatal(err)
	}
	if err := applyOptions(setup.Options); err != nil {
		t.Fatal(err)
	}
	before := currentHTTPRules.Load()
	key, _ := parseLocalHTTPURL("http://a.test/")
	if before == nil || before.mappings[key] != (localHTTPReply{status: 200, contentType: "text/plain; charset=utf-8"}) {
		t.Fatal("setup did not apply default status and content type")
	}
	if err := updateConfig(&UpdateParams{}); err != nil || currentHTTPRules.Load() != before {
		t.Fatalf("unrelated update lost the active rules: %v", err)
	}
	lan := true
	err := updateConfig(&UpdateParams{AllowLan: &lan, Options: &CoreOptions{
		SkipCertVerify: true,
		HTTPMapLocal: []HTTPMapLocalRule{
			{URL: "http://new.test", Body: "replaced"},
			{URL: "https://invalid.test"},
		},
	}})
	if err == nil || currentHTTPRules.Load() != before || skipCertVerify.Load() || currentConfig.General.AllowLan {
		t.Fatal("a rejected batch changed active options")
	}
	for _, raw := range []string{`{"http-map-local":[]}`, `{"http-map-local":null}`, `{}`} {
		currentHTTPRules.Store(before)
		var options CoreOptions
		if err := json.Unmarshal([]byte(raw), &options); err != nil {
			t.Fatal(err)
		}
		if err := updateConfig(&UpdateParams{Options: &options}); err != nil || currentHTTPRules.Load() != nil {
			t.Fatalf("%s should disable Map Local: %v", raw, err)
		}
	}
}

type localHTTPTestConn struct {
	net.Conn
	peer netip.AddrPort
}

func (c localHTTPTestConn) RemoteAddr() net.Addr {
	return net.TCPAddrFromAddrPort(c.peer)
}

type localHTTPTestTunnel struct {
	C.Tunnel
	calls atomic.Int32
}

func (tunnel *localHTTPTestTunnel) HandleTCPConn(conn net.Conn, metadata *C.Metadata) {
	defer conn.Close()
	tunnel.calls.Add(1)
	if metadata.Type == C.HTTPS || metadata.DstPort == 443 {
		return
	}
	req, err := http.ReadRequest(bufio.NewReader(conn))
	if err != nil {
		return
	}
	_, _ = io.Copy(io.Discard, req.Body)
	_ = req.Body.Close()
	_, _ = io.WriteString(conn, "HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\norigin")
}

type localHTTPTestProxy struct {
	conn   net.Conn
	reader *bufio.Reader
	tunnel *localHTTPTestTunnel
}

func openLocalHTTPProxy(t *testing.T, peer string, store auth.AuthStore) *localHTTPTestProxy {
	t.Helper()
	client, server := net.Pipe()
	deadline := time.Now().Add(5 * time.Second)
	_ = client.SetDeadline(deadline)
	_ = server.SetDeadline(deadline)
	tunnel := &localHTTPTestTunnel{}
	inbound := localHTTPTestConn{Conn: server, peer: netip.MustParseAddrPort(peer)}
	done := make(chan struct{})
	go func() {
		defer close(done)
		httpProxy.HandleConn(inbound, tunnel, store)
	}()
	t.Cleanup(func() {
		_ = client.Close()
		_ = server.Close()
		select {
		case <-done:
		case <-time.After(5 * time.Second):
			t.Error("HTTP proxy did not exit")
		}
	})
	return &localHTTPTestProxy{conn: client, reader: bufio.NewReader(client), tunnel: tunnel}
}

func (proxy *localHTTPTestProxy) exchange(t *testing.T, request string) (*http.Response, string) {
	t.Helper()
	if _, err := io.WriteString(proxy.conn, request); err != nil {
		t.Fatal(err)
	}
	method, _, _ := strings.Cut(request, " ")
	resp, err := http.ReadResponse(proxy.reader, &http.Request{Method: method})
	if err != nil {
		t.Fatal(err)
	}
	body, err := io.ReadAll(resp.Body)
	_ = resp.Body.Close()
	if err != nil {
		t.Fatal(err)
	}
	return resp, string(body)
}

func TestHTTPMapLocalProxyHandlesHEADAndHotReloadOnOneConnection(t *testing.T) {
	const target = "http://a.test/view"
	const prefix = " " + target + "?a=1 HTTP/1.1\r\nHost: A.test:80\r\nProxy-Connection: keep-alive\r\n\r\n"
	const body = "你好"
	const media = "text/html; charset=utf-8"
	status := 201
	withSkipCertVerify(t, false)
	withLocalHTTP(t, HTTPMapLocalRule{URL: target, Status: &status, Body: body, ContentType: media})
	proxy := openLocalHTTPProxy(t, "127.0.0.1:8082", authStore.Nil)
	resp, content := proxy.exchange(t, "HEAD"+prefix)
	if resp.StatusCode != 201 || resp.ContentLength != int64(len(body)) || content != "" || resp.Close {
		t.Fatalf("HEAD: status %d, length %d, body %q, close %v", resp.StatusCode, resp.ContentLength, content, resp.Close)
	}
	resp, content = proxy.exchange(t, "GET"+prefix)
	if resp.StatusCode != 201 || content != body || resp.Header.Get("Content-Type") != media ||
		resp.Header.Get("Cache-Control") != "no-store" || resp.Header.Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("GET: status %d, headers %v, body %q", resp.StatusCode, resp.Header, content)
	}
	if err := applyOptions(CoreOptions{HTTPMapLocal: []HTTPMapLocalRule{{URL: target, Body: "updated"}}}); err != nil {
		t.Fatal(err)
	}
	_, content = proxy.exchange(t, "GET"+prefix)
	if content != "updated" || proxy.tunnel.calls.Load() != 0 {
		t.Fatalf("reload: body %q, forwarded %d", content, proxy.tunnel.calls.Load())
	}
	if err := applyOptions(CoreOptions{}); err != nil {
		t.Fatal(err)
	}
	_, content = proxy.exchange(t, "GET"+prefix)
	if content != "origin" || proxy.tunnel.calls.Load() != 1 {
		t.Fatalf("disabled: body %q, forwarded %d", content, proxy.tunnel.calls.Load())
	}
}

func TestHTTPMapLocalReloadPublishesOneConsistentResponse(t *testing.T) {
	const target = "http://a.test/"
	first := HTTPMapLocalRule{URL: target, Body: "first"}
	status := 404
	second := HTTPMapLocalRule{URL: target, Status: &status, Body: "second"}
	withSkipCertVerify(t, false)
	withLocalHTTP(t, first)
	request, err := http.NewRequest(http.MethodGet, target, nil)
	if err != nil {
		t.Fatal(err)
	}
	request.RemoteAddr = "127.0.0.1:8082"
	setRunning(false)
	if localHTTPResponse(request) != nil {
		t.Fatal("stopped listener still served a local response")
	}
	setRunning(true)
	done := make(chan error, 1)
	go func() {
		for range 500 {
			resp := localHTTPResponse(request)
			if resp == nil {
				done <- errors.New("local response disappeared during reload")
				return
			}
			body, err := io.ReadAll(resp.Body)
			_ = resp.Body.Close()
			if err != nil || !(resp.StatusCode == 200 && string(body) == first.Body ||
				resp.StatusCode == status && string(body) == second.Body) {
				done <- fmt.Errorf("inconsistent response: %d, %q, %v", resp.StatusCode, body, err)
				return
			}
		}
		done <- nil
	}()
	for i := range 500 {
		rule := first
		if i%2 == 0 {
			rule = second
		}
		if err := applyOptions(CoreOptions{HTTPMapLocal: []HTTPMapLocalRule{rule}}); err != nil {
			t.Error(err)
			break
		}
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}

func TestHTTPMapLocalProxyRequiresAuthentication(t *testing.T) {
	const request = "GET http://a.test/ HTTP/1.1\r\nHost: a.test\r\n"
	withLocalHTTP(t, HTTPMapLocalRule{URL: "http://a.test", Body: "local"})
	store := authStore.NewAuthStore(auth.NewAuthenticator([]auth.AuthUser{{User: "user", Pass: "pass"}}))
	for _, tc := range []struct {
		header string
		status int
		body   string
	}{
		{"", 407, ""},
		{"Proxy-Authorization: Basic dXNlcjpiYWQ=\r\n", 403, ""},
		{"Proxy-Authorization: Basic dXNlcjpwYXNz\r\n", 200, "local"},
	} {
		proxy := openLocalHTTPProxy(t, "[::1]:8082", store)
		resp, body := proxy.exchange(t, request+tc.header+"\r\n")
		if resp.StatusCode != tc.status || body != tc.body || proxy.tunnel.calls.Load() != 0 {
			t.Errorf("status %d, body %q, forwarded %d", resp.StatusCode, body, proxy.tunnel.calls.Load())
		}
	}
}

func TestHTTPMapLocalProxyLeavesOtherTrafficAlone(t *testing.T) {
	const local = "127.0.0.1:8082"
	const get = "GET http://a.test/ HTTP/1.1\r\nHost: a.test\r\n"
	withLocalHTTP(t, HTTPMapLocalRule{URL: "http://a.test", Body: "local"})
	for _, tc := range []struct {
		name, peer, request string
		status              int
		body                string
	}{
		{"other path", local, "GET http://a.test/other HTTP/1.1\r\nHost: a.test\r\n\r\n", 200, "origin"},
		{"different authority", local, "GET http://b.test/ HTTP/1.1\r\nHost: a.test\r\n\r\n", 200, "origin"},
		{"LAN", "192.0.2.1:8082", get + "\r\n", 200, "origin"},
		{"body", local, get + "Content-Length: 3\r\n\r\nabc", 200, "origin"},
		{"post", local, "POST http://a.test/ HTTP/1.1\r\nHost: a.test\r\nContent-Length: 0\r\n\r\n", 200, "origin"},
		{"upgrade", local, get + "Connection: Upgrade\r\nUpgrade: websocket\r\n\r\n", 200, "origin"},
		{"HTTPS", local, "GET https://a.test/ HTTP/1.1\r\nHost: a.test\r\n\r\n", 502, ""},
		{"tunnel", local, "CONNECT a.test:443 HTTP/1.1\r\nHost: a.test:443\r\n\r\n", 200, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			proxy := openLocalHTTPProxy(t, tc.peer, authStore.Nil)
			resp, body := proxy.exchange(t, tc.request)
			if resp.StatusCode != tc.status || body != tc.body || proxy.tunnel.calls.Load() != 1 {
				t.Fatalf("status %d, body %q, forwarded %d", resp.StatusCode, body, proxy.tunnel.calls.Load())
			}
		})
	}
}
