package core

import (
	"testing"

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
	p := rulePreviewParams{Host: "Example.ORG", Port: 53, Network: "udp", Process: "com.example.app", DestinationIP: "::ffff:192.0.2.1"}
	m, err := p.metadata()
	if err != nil || m.Host != "example.org" || m.DstIP.String() != "192.0.2.1" || m.NetWork != C.UDP || m.Process != p.Process {
		t.Fatalf("metadata %+v: %v", m, err)
	}
	for _, bad := range []rulePreviewParams{
		{Host: "https://example.org", Port: 443, Network: "tcp"},
		{Host: "example.org", Port: 65536, Network: "tcp"},
		{Host: "192.0.2.1", DestinationIP: "192.0.2.2", Port: 443, Network: "tcp"},
		{Host: "example.org", Process: "app\nname", Port: 443, Network: "tcp"},
	} {
		if _, err := bad.metadata(); err == nil {
			t.Errorf("accepted %+v", bad)
		}
	}
}

func TestPreviewNoResolveCanSkipAnUnresolvedCIDR(t *testing.T) {
	p := offlineRulePreview{metadata: &C.Metadata{Host: "example.org", NetWork: C.TCP}, remaining: 5}
	rule, err := rules.ParseRule("IP-CIDR", "192.0.2.0/24", "DIRECT", []string{"no-resolve"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	matched, _, reason := p.evaluate(rule, true)
	if matched || reason != "" {
		t.Fatalf("no-resolve requested DNS: %t, %q", matched, reason)
	}
}
