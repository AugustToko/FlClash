package core

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/component/resource"
	"github.com/metacubex/mihomo/constant"
	cp "github.com/metacubex/mihomo/constant/provider"
	rp "github.com/metacubex/mihomo/rules/provider"
	"github.com/metacubex/mihomo/tunnel"
)

func TestClassifyRuleSetPicksTheBehaviorTheEntriesFit(t *testing.T) {
	cases := []struct {
		name     string
		entries  []string
		behavior cp.RuleBehavior
		keys     []string
	}{
		{"domains", []string{"example.com", "+.example.org", "*.example.net"}, cp.Domain, []string{"example.com", "+.example.org", "*.example.net"}},
		{"ranges and bare addresses", []string{"10.0.0.0/8", "1.1.1.1", "2001:db8::1"}, cp.IPCIDR, []string{"10.0.0.0/8", "1.1.1.1/32", "2001:db8::1/128"}},
		{"domain rules", []string{"DOMAIN,example.com", "domain-suffix, example.org"}, cp.Domain, []string{"example.com", "+.example.org"}},
		{"range rules", []string{"IP-CIDR,10.0.0.0/8", "IP-CIDR6,2001:db8::/32"}, cp.IPCIDR, []string{"10.0.0.0/8", "2001:db8::/32"}},
		{"a keyword rule", []string{"DOMAIN,example.com", "DOMAIN-KEYWORD,example"}, cp.Classical, nil},
		{"a rule with an option", []string{"IP-CIDR,10.0.0.0/8,no-resolve"}, cp.Classical, nil},
		{"domain and range rules together", []string{"DOMAIN,example.com", "IP-CIDR,10.0.0.0/8"}, cp.Classical, nil},
		{"a wildcard in a literal domain rule", []string{"DOMAIN-SUFFIX,.example.com"}, cp.Classical, nil},
		{"a stray line among rules", []string{"DOMAIN,example.com", "example.org"}, cp.Classical, nil},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			behavior, keys, err := classifyRuleSet(c.entries)
			if err != nil {
				t.Fatalf("classify: %v", err)
			}
			if behavior != c.behavior || !slices.Equal(keys, c.keys) {
				t.Fatalf("classify = %s %q, want %s %q", behavior, keys, c.behavior, c.keys)
			}
		})
	}
}

func TestClassifyRuleSetRejectsWhatHasNoBehavior(t *testing.T) {
	if _, _, err := classifyRuleSet(nil); err != errRuleSetEmpty {
		t.Errorf("empty set: err = %v, want %v", err, errRuleSetEmpty)
	}
	if _, _, err := classifyRuleSet([]string{"example.com", "10.0.0.0/8"}); err != errRuleSetMixed {
		t.Errorf("mixed set: err = %v, want %v", err, errRuleSetMixed)
	}
}

func TestCompileRuleSetReadsEachSourceFormat(t *testing.T) {
	var domainMrs strings.Builder
	if err := rp.ConvertToMrs([]byte("example.com\n"), cp.Domain, cp.TextRule, &domainMrs); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name     string
		source   string
		info     RuleSetInfo
		compiles bool
	}{
		{"yaml domains", "payload:\n  - '+.example.com'\n", RuleSetInfo{Behavior: "domain", Format: "yaml"}, true},
		{"text ranges with comments", "# ranges\n10.0.0.0/8\n\n// more\n192.168.0.0/16\n", RuleSetInfo{Behavior: "ipcidr", Format: "text"}, true},
		{"yaml classical", "payload:\n  - DOMAIN-KEYWORD,example\n", RuleSetInfo{Behavior: "classical", Format: "yaml"}, false},
		{"text classical", "PROCESS-NAME,curl\n", RuleSetInfo{Behavior: "classical", Format: "text"}, false},
		{"mrs", domainMrs.String(), RuleSetInfo{Behavior: "domain", Format: "mrs"}, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			info, mrs, err := compileRuleSet([]byte(c.source), false)
			if err != nil {
				t.Fatalf("compile: %v", err)
			}
			if *info != c.info {
				t.Fatalf("info = %+v, want %+v", *info, c.info)
			}
			if (mrs != nil) != c.compiles {
				t.Fatalf("produced mrs = %t, want %t", mrs != nil, c.compiles)
			}
		})
	}
}

func TestCompileRuleSetRejectsUnusableSources(t *testing.T) {
	cases := map[string]struct {
		source string
		err    error
	}{
		"empty yaml":         {"payload: []\n", errRuleSetEmpty},
		"only invalid names": {"bad/name\n", errRuleSetEmpty},
		"mixed lines":        {"example.com\n10.0.0.0/8\n", errRuleSetMixed},
		"broken mrs":         {string(zstdMagic) + "garbage", errRuleSetInvalid},
	}
	for name, c := range cases {
		if _, _, err := compileRuleSet([]byte(c.source), false); err != c.err {
			t.Errorf("%s: err = %v, want %v", name, err, c.err)
		}
	}
}

func TestConvertedDomainSetMrsPreservesExactAndSuffixMatching(t *testing.T) {
	info, mrs, err := compileRuleSet([]byte("DOMAIN,exact.example.test\n\nDOMAIN-SUFFIX,ads.example.test\n"), false)
	if err != nil || info == nil || info.Behavior != "domain" || len(mrs) == 0 {
		t.Fatalf("compile = %+v, %v, %d bytes", info, err, len(mrs))
	}
	path := filepath.Join(t.TempDir(), "domains.mrs")
	if err := os.WriteFile(path, mrs, 0o600); err != nil {
		t.Fatal(err)
	}
	rp.SetTunnel(tunnel.Tunnel)
	set := rp.NewRuleSetProvider("converted-domains", cp.Domain, cp.MrsRule, 0,
		resource.NewFileVehicle(path), nil, nil, nil).(*rp.RuleSetProvider)
	t.Cleanup(func() {
		_ = set.Close()
		settleMessageBatcher()
	})
	if err := set.Initial(); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		host string
		want bool
	}{
		{"exact.example.test", true},
		{"child.exact.example.test", false},
		{"ads.example.test", true},
		{"a.ads.example.test", true},
		{"a.b.ads.example.test", true},
		{"notads.example.test", false},
		{"example.test", false},
		{"ads.example.test.invalid", false},
	} {
		if got := set.Match(&constant.Metadata{Host: tc.host}, constant.RuleMatchHelper{}); got != tc.want {
			t.Errorf("Match(%q) = %t, want %t", tc.host, got, tc.want)
		}
	}
}

func TestCompileRuleSetKeepsAnEmptySetAsClassical(t *testing.T) {
	cases := map[string]RuleSetInfo{
		"":                {Behavior: "classical", Format: "text"},
		"# nothing yet\n": {Behavior: "classical", Format: "text"},
		"payload: []\n":   {Behavior: "classical", Format: "yaml"},
	}
	for source, want := range cases {
		info, mrs, err := compileRuleSet([]byte(source), true)
		if err != nil || *info != want || mrs != nil {
			t.Errorf("%q: info = %+v, mrs = %t, err = %v; want %+v", source, info, mrs != nil, err, want)
		}
	}
	if _, _, err := compileRuleSet([]byte("bad/name\n"), true); err != errRuleSetEmpty {
		t.Errorf("entries none of which parse: err = %v, want %v", err, errRuleSetEmpty)
	}
}

func withRuleSetHome(t *testing.T) string {
	t.Helper()
	previous := constant.Path.HomeDir()
	home := t.TempDir()
	constant.SetHomeDir(home)
	isInit.Store(true)
	t.Cleanup(func() {
		constant.SetHomeDir(previous)
		isInit.Store(false)
	})
	return filepath.Join(home, "providers", "rules")
}

func TestHandleCompileRuleSetWritesTheMrsBesideTheSource(t *testing.T) {
	dir := withRuleSetHome(t)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "set"), []byte("DOMAIN-SUFFIX,example.com\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	info, err := handleCompileRuleSet(CompileRuleSetParams{Name: "set"})
	if err != nil {
		t.Fatalf("compile: %v", err)
	}
	if *info != (RuleSetInfo{Behavior: "domain", Format: "text"}) {
		t.Fatalf("info = %+v", *info)
	}
	dump, err := handleDumpRuleSet(PathParams{Path: filepath.Join(dir, "set.mrs")})
	if err != nil || dump != "+.example.com\n" {
		t.Fatalf("dump = %q, %v", dump, err)
	}
}

func TestRuleSetInfoAcknowledgesStrictValidationOnlyOnSuccess(t *testing.T) {
	for _, strict := range []bool{false, true} {
		info := ruleSetInfo(cp.TextRule, cp.Classical)
		info.ValidatedClassical = strict
		body, err := json.Marshal(info)
		if err != nil {
			t.Fatal(err)
		}
		var reply map[string]any
		if err := json.Unmarshal(body, &reply); err != nil {
			t.Fatal(err)
		}
		if value, present := reply["validated-classical"]; present != strict || strict && value != true {
			t.Errorf("unexpected validation receipt for strict=%t: %s", strict, body)
		}
	}
}

func TestValidateConvertedRuleSetChecksEveryCondition(t *testing.T) {
	dir := withRuleSetHome(t)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "stage")
	params := CompileRuleSetParams{Name: "stage", ValidateClassical: true}
	write := func(text string) {
		t.Helper()
		if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	for _, text := range []string{
		"DOMAIN-SUFFIX,example.test\n",
		"IP-CIDR,192.0.2.0/24\n",
		"\nDST-PORT,443-65535\nNETWORK,TCP\nSRC-IP-CIDR,192.0.2.1/32\nAND,((NETWORK,TCP),(DST-PORT,443))\n",
	} {
		write(text)
		info, err := handleCompileRuleSet(params)
		if err != nil || *info != (RuleSetInfo{Behavior: "classical", Format: "text", ValidatedClassical: true}) {
			t.Fatalf("validate = %+v %v", info, err)
		}
		if _, err := os.Stat(path + ".mrs"); !os.IsNotExist(err) {
			t.Fatalf("strict validation created a second file: %v", err)
		}
	}
	for _, entry := range []string{
		"PROTOCOL,TCP", "DEST-PORT,443", "SRC-IP,192.0.2.1", "DST-PORT,private-secret",
		"MATCH,private-secret", "RULE-SET,private-secret", "SUB-RULE,private-secret",
		"NETWORK,QUIC", "IP-CIDR,192.0.2.0/79", "AND,((NETWORK,TCP),(UNKNOWN,x))",
	} {
		text := "DOMAIN,example.test\n\n" + entry + "\nNETWORK,TCP\n"
		write(text)
		_, err := handleCompileRuleSet(params)
		var detail *MethodError
		if !errors.As(err, &detail) || detail.Code != "rule_set_bad_entry" || detail.Details.(map[string]any)["line"] != 3 {
			t.Fatalf("entry %q: %v", entry, err)
		}
		if strings.Contains(detail.Message, "private-secret") || len(detail.Details.(map[string]any)) != 1 {
			t.Fatal("rule text leaked into validation details")
		}
		if got, err := os.ReadFile(path); err != nil || string(got) != text {
			t.Fatalf("validation changed the input: %v", err)
		}
	}
	write("\n\n")
	if _, err := handleCompileRuleSet(params); err != errRuleSetEmpty {
		t.Fatalf("blank set: %v", err)
	}
	params.URL = "https://example.test/rules"
	if _, err := handleCompileRuleSet(params); err == nil {
		t.Fatal("requested a download in strict local validation mode")
	}
}

func TestHandleCompileRuleSetWritesThroughNoPlantedLink(t *testing.T) {
	dir := withRuleSetHome(t)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "set"), []byte("DOMAIN-SUFFIX,example.com\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	outside := filepath.Join(t.TempDir(), "outside")
	if err := os.WriteFile(outside, []byte("kept"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "set.mrs.tmp")); err != nil {
		t.Skipf("symlink: %v", err)
	}
	if _, err := handleCompileRuleSet(CompileRuleSetParams{Name: "set"}); err != nil {
		t.Fatalf("compile: %v", err)
	}
	if got, _ := os.ReadFile(outside); string(got) != "kept" {
		t.Fatalf("the link target was written: %q", got)
	}
	if info, err := os.Lstat(filepath.Join(dir, "set.mrs")); err != nil || !info.Mode().IsRegular() {
		t.Fatalf("set.mrs = %v, %v", info, err)
	}
}

func TestHandleCompileRuleSetTakesOnlyAFileName(t *testing.T) {
	withRuleSetHome(t)
	for _, name := range []string{"", "..", "../profiles/1", "a/b", `a\b`, ".hidden"} {
		_, err := handleCompileRuleSet(CompileRuleSetParams{Name: name})
		var methodErr *MethodError
		if !errors.As(err, &methodErr) || methodErr.Code != "invalid_arguments" {
			t.Errorf("name %q: err = %v, want invalid_arguments", name, err)
		}
	}
}

func TestHandleCompileRuleSetKeepsTheLastDownloadOnFailure(t *testing.T) {
	dir := withRuleSetHome(t)
	body := "example.com\n"
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(body))
	}))
	defer server.Close()

	if _, err := handleCompileRuleSet(CompileRuleSetParams{Name: "remote", URL: server.URL}); err != nil {
		t.Fatalf("first download: %v", err)
	}
	body = "example.com\n10.0.0.0/8\n"
	if _, err := handleCompileRuleSet(CompileRuleSetParams{Name: "remote", URL: server.URL}); err != errRuleSetMixed {
		t.Fatalf("second download: err = %v, want %v", err, errRuleSetMixed)
	}
	source, err := os.ReadFile(filepath.Join(dir, "remote"))
	if err != nil || string(source) != "example.com\n" {
		t.Fatalf("source = %q, %v; want the first download", source, err)
	}
	if dump, err := handleDumpRuleSet(PathParams{Path: filepath.Join(dir, "remote.mrs")}); err != nil || dump != "example.com\n" {
		t.Fatalf("mrs dump = %q, %v; want the first download", dump, err)
	}
}

func TestHandleCompileRuleSetRejectsAnEmptyDownload(t *testing.T) {
	withRuleSetHome(t)
	server := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
	defer server.Close()

	if _, err := handleCompileRuleSet(CompileRuleSetParams{Name: "remote", URL: server.URL}); err != errRuleSetEmpty {
		t.Fatalf("err = %v, want %v", err, errRuleSetEmpty)
	}
}

func TestHandleCompileRuleSetReportsAFailedRequest(t *testing.T) {
	withRuleSetHome(t)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	}))
	defer server.Close()

	_, err := handleCompileRuleSet(CompileRuleSetParams{Name: "remote", URL: server.URL})
	var methodErr *MethodError
	if !errors.As(err, &methodErr) || methodErr.Code != "request_bad_response" {
		t.Fatalf("err = %v, want request_bad_response", err)
	}
	if details, _ := methodErr.Details.(map[string]any); details["statusCode"] != http.StatusNotFound {
		t.Fatalf("details = %v, want the status code", methodErr.Details)
	}
}
