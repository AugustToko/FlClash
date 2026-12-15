package core

import (
	"strings"
	"testing"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	C "github.com/metacubex/mihomo/constant"
	P "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/rules"
	RP "github.com/metacubex/mihomo/rules/provider"
	"github.com/metacubex/mihomo/rules/wrapper"
	"github.com/metacubex/mihomo/tunnel"
)

func TestPreviewUsesOriginalProfileAndSelectorWithoutCountingHits(t *testing.T) {
	proxy := selectorGroup(t, "Group", "First", "Second")
	member := RP.NewInlineProvider("SiteList", P.Classical, []string{"DOMAIN,other.test", "DOMAIN-SUFFIX,example.org"}, rules.ParseRule)
	parsed, err := rules.ParseRule("RULE-SET", "SiteList", "Group", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	ignored, winning := wrapper.NewRuleWrapper(parsed), wrapper.NewRuleWrapper(parsed)
	ignored.SetDisabled(true)
	winning.(interface{ SetProfileSource(int, int64) }).SetProfileSource(27, 42)
	p := offlineRulePreview{metadata: &C.Metadata{Host: "api.example.org", NetWork: C.TCP, DstPort: 443}, providers: map[string]P.RuleProvider{"SiteList": member}, remaining: 10}
	result := p.route(tunnel.Rule, []C.Rule{ignored, winning}, map[string]C.Proxy{"Group": proxy})
	if result.Status != "matched" || result.Policy != "Group" || result.Match == nil || result.Match.Index != 1 || result.Match.ProfileLine != 27 || result.Match.ProfileID != 42 || result.Match.Entry == nil || result.Match.Entry.Payload != "example.org" {
		t.Fatalf("unexpected preview: %+v, match %+v", result, result.Match)
	}
	if len(result.Hops) != 2 || result.Hops[1].Name != "First" || winning.HitCount() != 0 || winning.MissCount() != 0 {
		t.Fatalf("hops or live rule counters changed: %+v, %d, %d", result.Hops, winning.HitCount(), winning.MissCount())
	}
}

func TestPreviewStopsAtUnresolvedEarlierPredicate(t *testing.T) {
	for _, tc := range []struct{ kind, payload, reason string }{
		{"IP-CIDR", "192.0.2.0/24", "destinationIP"},
		{"PROCESS-NAME", "client", "metadata"},
		{"DOMAIN-REGEX", "example", "ruleType"},
	} {
		first, err := rules.ParseRule(tc.kind, tc.payload, "Proxy", nil, nil)
		if err != nil {
			t.Fatal(err)
		}
		last, err := rules.ParseRule("MATCH", "", "DIRECT", nil, nil)
		if err != nil {
			t.Fatal(err)
		}
		p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP, DstPort: 443}, remaining: 10}
		result := p.route(tunnel.Rule, []C.Rule{first, last}, map[string]C.Proxy{"Proxy": namedProxy("Proxy"), "DIRECT": namedProxy("DIRECT")})
		if result.Status != "incomplete" || result.Reason != tc.reason || result.RuleIndex == nil || *result.RuleIndex != 0 || result.Match != nil || result.Policy != "" {
			t.Errorf("%s: %+v", tc.kind, result)
		}
	}
}

func TestPreviewInputsUseOnlyExplicitAddressAndProcess(t *testing.T) {
	port := 65535
	p := rulePreviewParams{
		Host: "Example.ORG", Port: 53, Network: "udp", Process: "com.example.app", DestinationIP: "::ffff:192.0.2.1",
		SourceIP: "::ffff:198.51.100.24", SourcePort: &port, ProcessPath: "/Applications/Example App/Example",
	}
	m, err := p.metadata()
	if err != nil || m.Host != "example.org" || m.DstIP.String() != "192.0.2.1" || m.NetWork != C.UDP ||
		m.Process != p.Process || m.ProcessPath != p.ProcessPath || m.SrcIP.String() != "198.51.100.24" || int(m.SrcPort) != port {
		t.Fatalf("metadata %+v: %v", m, err)
	}
	zero, tooLarge := 0, 65536
	for _, bad := range []rulePreviewParams{
		{Host: "https://example.org", Port: 443, Network: "tcp"},
		{Host: "example.org", Port: 65536, Network: "tcp"},
		{Host: "192.0.2.1", DestinationIP: "192.0.2.2", Port: 443, Network: "tcp"},
		{Host: "example.org", Process: "app\nname", Port: 443, Network: "tcp"},
		{Host: "example.org", SourceIP: "client.example", Port: 443, Network: "tcp"},
		{Host: "example.org", SourceIP: "fe80::1%eth0", Port: 443, Network: "tcp"},
		{Host: "example.org", SourcePort: &zero, Port: 443, Network: "tcp"},
		{Host: "example.org", SourcePort: &tooLarge, Port: 443, Network: "tcp"},
		{Host: "example.org", ProcessPath: "app\npath", Port: 443, Network: "tcp"},
		{Host: "example.org", ProcessPath: strings.Repeat("界", 1366), Port: 443, Network: "tcp"},
	} {
		if _, err := bad.metadata(); err == nil {
			t.Errorf("accepted %+v", bad)
		}
	}
}

func TestPreviewSourceAndProcessRulesRequireTheirOwnInput(t *testing.T) {
	port := 51000
	input := rulePreviewParams{Host: "example.org", Port: 443, Network: "tcp", SourceIP: "2001:db8::25", SourcePort: &port, ProcessPath: "/opt/Browser App"}
	explicit, err := input.metadata()
	if err != nil {
		t.Fatal(err)
	}
	omitted := &C.Metadata{Host: "example.org", NetWork: C.TCP, DstPort: 443, Process: "Browser App"}
	for _, tc := range []struct {
		kind, payload, missing string
	}{
		{"SRC-IP-CIDR", "2001:db8::/32", "sourceIP"},
		{"SRC-IP-SUFFIX", "::25/16", "sourceIP"},
		{"SRC-PORT", "51000", "sourcePort"},
		{"PROCESS-PATH", "/opt/browser app", "processPath"},
		{"PROCESS-PATH-WILDCARD", "/OPT/* App", "processPath"},
	} {
		rule := parsePreviewRule(t, tc.kind, tc.payload, "DIRECT", nil)
		p := offlineRulePreview{metadata: explicit, remaining: 5}
		if r := p.visit(rule, true, 0, "", 0); !r.matched || r.reason != "" {
			t.Fatalf("%s with explicit input: %+v", tc.kind, r)
		}
		p.metadata = omitted
		if r := p.visit(rule, true, 0, "", 0); r.matched || r.reason != tc.missing {
			t.Fatalf("%s with missing input: %+v", tc.kind, r)
		}
	}
}

func TestPreviewSourceSetsSwapAndRestoreEachEndpoint(t *testing.T) {
	port := 49152
	input := rulePreviewParams{Host: "app.example.org", Port: 443, Network: "tcp", SourceIP: "192.0.2.10", SourcePort: &port}
	for _, tc := range []struct {
		behavior P.RuleBehavior
		rows     []string
		omitIP   bool
		omitPort bool
		reason   string
	}{
		{P.IPCIDR, []string{"192.0.2.0/24"}, false, false, ""},
		{P.IPCIDR, []string{"192.0.2.0/24"}, true, false, "sourceIP"},
		{P.Domain, []string{"app.example.org"}, true, true, ""},
		{P.Classical, []string{"AND,((SRC-PORT,443),(DST-PORT,49152),(IP-CIDR,192.0.2.0/24))"}, false, false, ""},
		{P.Classical, []string{"DST-PORT,0"}, false, true, "sourcePort"},
		{P.Classical, []string{"DOMAIN,app.example.org", "IP-CIDR,192.0.2.0/24"}, true, true, ""},
		{P.Classical, []string{"SRC-IP-CIDR,192.0.2.0/24"}, false, false, "destinationIP"},
		{P.Classical, []string{"GEOIP,LAN"}, true, true, "sourceIP"},
		{P.Classical, []string{"SRC-GEOIP,LAN"}, false, false, "destinationIP"},
		{P.Classical, []string{"OR,((RULE-SET,ports,src),(DOMAIN,never.test))"}, true, true, ""},
	} {
		params := input
		if tc.omitIP {
			params.SourceIP = ""
		}
		if tc.omitPort {
			params.SourcePort = nil
		}
		m, err := params.metadata()
		if err != nil {
			t.Fatal(err)
		}
		srcIP, dstIP, srcPort, dstPort := m.SrcIP, m.DstIP, m.SrcPort, m.DstPort
		providers := map[string]P.RuleProvider{
			"outer": RP.NewInlineProvider("outer", tc.behavior, tc.rows, rules.ParseRule),
			"ports": RP.NewInlineProvider("ports", P.Classical, []string{"DST-PORT,443"}, rules.ParseRule),
		}
		rule, err := rules.ParseRule("RULE-SET", "outer", "DIRECT", []string{"src"}, nil)
		if err != nil {
			t.Fatal(err)
		}
		p := offlineRulePreview{metadata: m, providers: providers, remaining: 20}
		r := p.visit(rule, true, 0, "", 0)
		if r.reason != tc.reason || r.matched != (tc.reason == "") {
			t.Fatalf("%v %v: %+v", tc.behavior, tc.rows, r)
		}
		if p.endpointsSwapped || m.SrcIP != srcIP || m.DstIP != dstIP || m.SrcPort != srcPort || m.DstPort != dstPort {
			t.Fatalf("%v left endpoints swapped: %+v", tc.rows, m)
		}
	}
}

func TestPreviewLANRulesUseLocalEndpointsOnly(t *testing.T) {
	for _, tc := range []struct {
		kind, country, option, dst, src string
		matched                         bool
		reason                          string
	}{
		{"GEOIP", "LAN", "", "10.1.2.3", "", true, ""},
		{"GEOIP", "lAn", "no-resolve", "fd00::1", "", true, ""},
		{"GEOIP", "lan", "", "::1", "", true, ""},
		{"GEOIP", "LAN", "", "fe80::7", "", true, ""},
		{"GEOIP", "LAN", "", "203.0.113.10", "10.1.2.3", false, ""},
		{"GEOIP", "LAN", "", "2001:db8::10", "", false, ""},
		{"GEOIP", "LAN", "", "", "10.1.2.3", false, "destinationIP"},
		{"GEOIP", "LAN", "no-resolve", "", "", false, ""},
		{"GEOIP", "LAN", "src", "203.0.113.10", "192.168.1.3", true, ""},
		{"SRC-GEOIP", "LAN", "", "", "fd00::1", true, ""},
		{"SRC-GEOIP", "LAN", "", "10.1.2.3", "2001:db8::1", false, ""},
		{"SRC-GEOIP", "LAN", "", "10.1.2.3", "", false, "sourceIP"},
	} {
		params := rulePreviewParams{Host: "example.org", Port: 443, Network: "tcp", DestinationIP: tc.dst, SourceIP: tc.src}
		metadata, err := params.metadata()
		if err != nil {
			t.Fatal(err)
		}
		rule, err := rules.ParseRule(tc.kind, tc.country, "DIRECT", []string{tc.option}, nil)
		if err != nil {
			t.Fatal(err)
		}
		p := offlineRulePreview{metadata: metadata, remaining: 5}
		got := p.visit(rule, true, 0, "", 0)
		if got.matched != tc.matched || got.reason != tc.reason {
			t.Errorf("%+v: decision %+v", tc, got)
		}
	}
}

type previewCountryRule struct{ C.Rule }

func (previewCountryRule) Payload() string { return "us" }

func TestPreviewCountryRulesStayUnsupported(t *testing.T) {
	for _, kind := range []string{"GEOIP", "SRC-GEOIP"} {
		rule := previewCountryRule{parsePreviewRule(t, kind, "LAN", "DIRECT", nil)}
		p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org"}, remaining: 5}
		if got := p.visit(rule, true, 0, "", 0); got.reason != "ruleType" || got.matched {
			t.Errorf("%s: country rule evaluated offline: %+v", kind, got)
		}
	}
}

func TestPreviewNoResolveCanSkipAnUnresolvedCIDR(t *testing.T) {
	p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP}, remaining: 5}
	rule, err := rules.ParseRule("IP-CIDR", "192.0.2.0/24", "DIRECT", []string{"no-resolve"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	result := p.visit(rule, true, 0, "", 0)
	if result.matched || result.reason != "" {
		t.Fatalf("no-resolve requested DNS: %+v", result)
	}
}

func parsePreviewRule(t *testing.T, kind, payload, target string, tables map[string][]C.Rule) C.Rule {
	t.Helper()
	r, err := rules.ParseRule(kind, payload, target, nil, tables)
	if err != nil {
		t.Fatal(err)
	}
	return r
}

func TestPreviewShortCircuitAndLastRejectedRule(t *testing.T) {
	for _, tc := range []struct {
		kind, expression, status, outcome, inner string
		visited, winner                          int
	}{
		{"OR", "((DOMAIN,example.org),(PROCESS-NAME,unknown))", "matched", "matched", "matched", 2, 0},
		{"AND", "((DOMAIN,other.test),(PROCESS-NAME,unknown))", "matched", "missed", "missed", 2, 2},
		{"AND", "((PROCESS-NAME,unknown),(DOMAIN,other.test))", "incomplete", "incomplete", "incomplete", 2, 0},
		{"NOT", "((DOMAIN,other.test))", "matched", "matched", "missed", 2, 0},
		{"NOT", "((PROCESS-NAME,unknown))", "incomplete", "incomplete", "incomplete", 2, 0},
	} {
		compound := parsePreviewRule(t, tc.kind, tc.expression, "Group", nil)
		disabled := wrapper.NewRuleWrapper(compound)
		disabled.SetDisabled(true)
		final := parsePreviewRule(t, "MATCH", "", "DIRECT", nil)
		p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP}, remaining: 20}
		r := p.route(tunnel.Rule, []C.Rule{compound, disabled, final}, map[string]C.Proxy{"Group": namedProxy("Group"), "DIRECT": namedProxy("DIRECT")})
		if r.Status != tc.status || len(r.Trace) != tc.visited || r.TraceRuleIndex == nil || *r.TraceRuleIndex != 0 ||
			r.Trace[0].Outcome != tc.outcome || r.Trace[1].Outcome != tc.inner || r.Trace[1].Depth != 1 {
			t.Fatalf("%s %s: %+v", tc.kind, tc.expression, r)
		}
		switch tc.status {
		case "matched":
			if r.Match == nil || r.Match.Index != tc.winner {
				t.Fatalf("%s %s: unexpected match %+v", tc.kind, tc.expression, r.Match)
			}
		case "incomplete":
			if r.Reason != "metadata" || r.Match != nil {
				t.Fatalf("%s %s: unexpected reason or match %+v", tc.kind, tc.expression, r)
			}
		}
	}
}

func TestPreviewNamedTableRoutingAndSource(t *testing.T) {
	tables := map[string][]C.Rule{}
	outer := parsePreviewRule(t, "SUB-RULE", "(DOMAIN,example.org)", "outer", tables)
	nested := parsePreviewRule(t, "SUB-RULE", "(DOMAIN,example.org)", "inner", tables)
	tables["outer"] = []C.Rule{
		parsePreviewRule(t, "MATCH", "", "PASS-RULE", nil),
		&profileSubRule{Rule: nested, line: 44, profileID: 7},
	}
	tables["inner"] = []C.Rule{parsePreviewRule(t, "MATCH", "", "DIRECT", nil)}
	p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP}, remaining: 20}
	r := p.route(tunnel.Rule, []C.Rule{outer}, map[string]C.Proxy{"DIRECT": namedProxy("DIRECT")})
	if r.Status != "matched" || r.Policy != "DIRECT" || r.Match == nil || r.Match.Type != C.SubRules.String() || len(r.Trace) != 6 {
		t.Fatalf("unexpected named table result: %+v", r)
	}
	skip, source, leaf := r.Trace[2], r.Trace[3], r.Trace[5]
	if skip.Table != "outer" || skip.Index == nil || *skip.Index != 0 || skip.Outcome != "skipped" ||
		source.Index == nil || *source.Index != 1 || source.ProfileLine != 44 || source.ProfileID != 7 ||
		leaf.Table != "inner" || leaf.Index == nil || *leaf.Index != 0 || leaf.Depth != 2 || leaf.Outcome != "matched" {
		t.Fatalf("unexpected trace: %+v", r.Trace)
	}
}

func TestPreviewPassSkipsWholeOuterRule(t *testing.T) {
	tables := map[string][]C.Rule{}
	outer := parsePreviewRule(t, "SUB-RULE", "(DOMAIN,example.org)", "inner", tables)
	tables["inner"] = []C.Rule{
		parsePreviewRule(t, "MATCH", "", "PASS", nil),
		parsePreviewRule(t, "MATCH", "", "ignored", nil),
	}
	final := parsePreviewRule(t, "MATCH", "", "DIRECT", nil)
	p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP}, remaining: 10}
	proxies := map[string]C.Proxy{"PASS": adapter.NewProxy(outbound.NewPass()), "ignored": namedProxy("ignored"), "DIRECT": namedProxy("DIRECT")}
	r := p.route(tunnel.Rule, []C.Rule{outer, final}, proxies)
	if r.Status != "matched" || r.Match == nil || r.Match.Index != 1 || r.Policy != "DIRECT" || r.TraceRuleIndex == nil ||
		*r.TraceRuleIndex != 0 || len(r.Trace) != 3 || r.Trace[0].Outcome != "policySkipped" {
		t.Fatalf("unexpected PASS result: %+v", r)
	}
}

func TestPreviewTruncationDoesNotChangeWinnerAndBoundsRecursiveProviders(t *testing.T) {
	expr := "(" + strings.Repeat("(DOMAIN,miss.test),", maxPreviewSteps+5) + "(DOMAIN,example.org))"
	wide := parsePreviewRule(t, "OR", expr, "DIRECT", nil)
	proxies := map[string]C.Proxy{"DIRECT": namedProxy("DIRECT")}
	p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP}, remaining: 100}
	r := p.route(tunnel.Rule, []C.Rule{wide}, proxies)
	if r.Status != "matched" || r.Policy != "DIRECT" || len(r.Trace) != maxPreviewSteps || !r.TraceTruncated || r.Trace[0].Outcome != "matched" {
		t.Fatalf("unexpected bounded trace: %+v", r)
	}
	cycle := RP.NewInlineProvider("cycle", P.Classical, []string{"OR,((RULE-SET,cycle),(DOMAIN,example.org))"}, rules.ParseRule)
	recursive := parsePreviewRule(t, "RULE-SET", "cycle", "DIRECT", nil)
	p = offlineRulePreview{metadata: p.metadata, remaining: 100000, providers: map[string]P.RuleProvider{"cycle": cycle}}
	r = p.route(tunnel.Rule, []C.Rule{recursive}, proxies)
	if r.Status != "incomplete" || r.Reason != "limit" || !r.TraceTruncated || len(r.Trace) != maxPreviewSteps || p.remaining < 99900 {
		t.Fatalf("unbounded recursive provider: %+v, remaining %d", r, p.remaining)
	}
}
