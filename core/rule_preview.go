package core

import (
	"net/netip"
	"strings"
	"unicode"

	C "github.com/metacubex/mihomo/constant"
	P "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/tunnel"
)

type rulePreviewParams struct {
	Host          string `json:"host"`
	Port          int    `json:"port"`
	Network       string `json:"network"`
	DestinationIP string `json:"destinationIP"`
	Process       string `json:"process"`
}

type previewHop struct {
	Name string `json:"name"`
	Type string `json:"type"`
}

type rulePreviewResult struct {
	Status    string         `json:"status"`
	Policy    string         `json:"policy,omitempty"`
	Match     *C.MatchedRule `json:"ruleMatch,omitempty"`
	Reason    string         `json:"reason,omitempty"`
	RuleIndex *int           `json:"ruleIndex,omitempty"`
	RuleType  string         `json:"ruleType,omitempty"`
	Hops      []previewHop   `json:"hops,omitempty"`
}

func (p rulePreviewParams) metadata() (*C.Metadata, error) {
	invalid := func(message string) (*C.Metadata, error) {
		return nil, &MethodError{Code: "invalid_arguments", Message: message}
	}
	host := strings.TrimSpace(p.Host)
	if len(host) == 0 || len(host) > 1024 || p.Port < 1 || p.Port > 65535 {
		return invalid("expected a host and a port between 1 and 65535")
	}
	if len(p.Process) > 256 || strings.IndexFunc(p.Process, unicode.IsControl) >= 0 {
		return invalid("invalid process name")
	}
	metadata := &C.Metadata{DstPort: uint16(p.Port), Process: strings.TrimSpace(p.Process)}
	switch p.Network {
	case "tcp":
		metadata.NetWork = C.TCP
	case "udp":
		metadata.NetWork = C.UDP
	default:
		return invalid("network must be tcp or udp")
	}
	address, err := netip.ParseAddr(host)
	if err == nil {
		if address.Zone() != "" {
			return invalid("scoped destination addresses are unsupported")
		}
		metadata.DstIP = address.Unmap()
	} else {
		if strings.ContainsAny(host, "[]:/?#@%") {
			return invalid("expected a domain name or IP address")
		}
		name, err := normalizeDomainAnalysisHost(host)
		if err != nil {
			return invalid("invalid destination host")
		}
		if address, err = netip.ParseAddr(name); err == nil {
			metadata.DstIP = address.Unmap()
		} else {
			metadata.Host = name
		}
	}
	if p.DestinationIP != "" {
		address, err := netip.ParseAddr(strings.TrimSpace(p.DestinationIP))
		if err != nil || address.Zone() != "" || (metadata.DstIP.IsValid() && metadata.DstIP != address.Unmap()) {
			return invalid("invalid or conflicting destination IP")
		}
		metadata.DstIP = address.Unmap()
	}
	return metadata, nil
}

func handleRulePreview(params rulePreviewParams) (*rulePreviewResult, error) {
	metadata, err := params.metadata()
	if err != nil {
		return nil, err
	}
	configMu.Lock()
	if currentConfig == nil {
		configMu.Unlock()
		return nil, errConfigNotApplied
	}
	mode, rules, proxies, providers := tunnel.PreviewRoutingState()
	configMu.Unlock()
	preview := offlineRulePreview{metadata: metadata, providers: providers, remaining: 100000}
	return preview.route(mode, rules, proxies), nil
}

type offlineRulePreview struct {
	metadata  *C.Metadata
	providers map[string]P.RuleProvider
	remaining int
}

func (p *offlineRulePreview) route(mode tunnel.TunnelMode, rules []C.Rule, proxies map[string]C.Proxy) *rulePreviewResult {
	fixed := func(status, name string) *rulePreviewResult {
		result := &rulePreviewResult{Status: status, Policy: name}
		result.Hops, _, result.Reason = previewPolicy(proxies[name], p.metadata.NetWork)
		if result.Reason != "" {
			result.Status = "incomplete"
		}
		return result
	}
	switch mode {
	case tunnel.Direct:
		return fixed("direct", "DIRECT")
	case tunnel.Global:
		return fixed("global", "GLOBAL")
	}
	for index, rule := range rules {
		matched, entry, reason := p.evaluate(rule, true)
		if reason != "" {
			return &rulePreviewResult{Status: "incomplete", Reason: reason, RuleIndex: &index, RuleType: rule.RuleType().String()}
		}
		if !matched {
			continue
		}
		name := rule.Adapter()
		if len(name) > 1024 {
			return &rulePreviewResult{Status: "incomplete", Reason: "limit", RuleIndex: &index, RuleType: rule.RuleType().String()}
		}
		proxy := proxies[name]
		if proxy == nil {
			continue
		}
		hops, skip, reason := previewPolicy(proxy, p.metadata.NetWork)
		if skip {
			continue
		}
		if reason != "" {
			return &rulePreviewResult{Status: "incomplete", Reason: reason, RuleIndex: &index, RuleType: rule.RuleType().String(), Hops: hops, Policy: name}
		}
		return &rulePreviewResult{Status: "matched", Policy: name, Hops: hops, Match: tunnel.PreviewMatch(index, rule, name, entry)}
	}
	return fixed("fallback", "DIRECT")
}

// Only predicates with known inputs and local, bounded evaluation may run here.
func (p *offlineRulePreview) evaluate(rule C.Rule, allowResolution bool) (bool, C.Rule, string) {
	p.remaining--
	if p.remaining < 0 {
		return false, nil, "limit"
	}
	if wrapper, ok := rule.(C.RuleWrapper); ok {
		if wrapper.IsDisabled() {
			return false, nil, ""
		}
		rule = wrapper.Unwrap()
	}
	switch rule.RuleType() {
	case C.Domain, C.DomainSuffix, C.DomainKeyword, C.DomainWildcard, C.DstPort, C.Network, C.MATCH, C.IPCIDR, C.IPSuffix:
	case C.ProcessName, C.ProcessNameWildcard:
		if p.metadata.Process == "" {
			return false, nil, "metadata"
		}
	case C.RuleSet:
		return p.evaluateSet(rule, allowResolution)
	case C.SrcGEOIP, C.SrcIPASN, C.SrcIPCIDR, C.SrcIPSuffix, C.SrcPort, C.InPort, C.DSCP, C.InUser, C.InName, C.InType, C.ProcessPath, C.Uid, C.RematchName:
		return false, nil, "metadata"
	default:
		return false, nil, "ruleType"
	}
	var helper C.RuleMatchHelper
	needsIP := false
	if allowResolution && !p.metadata.DstIP.IsValid() && (rule.RuleType() == C.IPCIDR || rule.RuleType() == C.IPSuffix) {
		helper.ResolveIP = func() { needsIP = true }
	}
	matched, _ := rule.Match(p.metadata, helper)
	if needsIP {
		return false, nil, "destinationIP"
	}
	return matched, nil, ""
}

func (p *offlineRulePreview) evaluateSet(rule C.Rule, allowResolution bool) (bool, C.Rule, string) {
	opts, ok := rule.(interface{ PreviewOptions() (bool, bool) })
	if !ok {
		return false, nil, "ruleType"
	}
	source, noResolve := opts.PreviewOptions()
	if source {
		return false, nil, "metadata"
	}
	provider := p.providers[rule.Payload()]
	if provider == nil {
		return false, nil, ""
	}
	strategy := provider.Strategy()
	if strategy == nil {
		return false, nil, ""
	}
	switch provider.Behavior() {
	case P.Classical:
		members, ok := strategy.(interface{ PreviewRules() []C.Rule })
		if !ok {
			return false, nil, "ruleType"
		}
		for _, member := range members.PreviewRules() {
			matched, _, reason := p.evaluate(member, allowResolution && !noResolve)
			if reason != "" {
				return false, nil, reason
			}
			if matched {
				return true, member, ""
			}
		}
		return false, nil, ""
	case P.IPCIDR:
		if !p.metadata.DstIP.IsValid() {
			if noResolve || !allowResolution {
				return false, nil, ""
			}
			return false, nil, "destinationIP"
		}
	case P.Domain:
	default:
		return false, nil, "ruleType"
	}
	matcher, ok := strategy.(interface {
		Match(*C.Metadata, C.RuleMatchHelper) bool
	})
	if !ok {
		return false, nil, "ruleType"
	}
	return matcher.Match(p.metadata, C.RuleMatchHelper{}), nil, ""
}

func previewPolicy(proxy C.Proxy, network C.NetWork) ([]previewHop, bool, string) {
	var hops []previewHop
	udpAllowed := true
	for proxy != nil {
		if len(hops) >= 16 || len(proxy.Name()) > 1024 {
			return hops, false, "limit"
		}
		kind := proxy.Type()
		hops = append(hops, previewHop{proxy.Name(), kind.String()})
		switch kind {
		case C.Selector:
			selector, ok := proxy.Adapter().(interface{ PreviewSelection() (C.Proxy, bool) })
			if !ok {
				return hops, false, "dynamicPolicy"
			}
			next, udp := selector.PreviewSelection()
			if next == nil {
				return hops, false, "dynamicPolicy"
			}
			proxy = next
			udpAllowed = udpAllowed && udp
		case C.LoadBalance, C.URLTest, C.Fallback, C.Relay:
			return hops, false, "dynamicPolicy"
		case C.Rematch:
			return hops, false, "rematch"
		case C.Pass:
			return hops, true, ""
		default:
			return hops, network == C.UDP && (!udpAllowed || !proxy.SupportUDP()), ""
		}
	}
	return hops, false, "dynamicPolicy"
}
