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
	SourceIP      string `json:"sourceIP"`
	SourcePort    *int   `json:"sourcePort"`
	ProcessPath   string `json:"processPath"`
}

type previewHop struct {
	Name string `json:"name"`
	Type string `json:"type"`
}

type rulePreviewResult struct {
	InputVersion   int               `json:"inputVersion,omitempty"`
	Status         string            `json:"status"`
	Policy         string            `json:"policy,omitempty"`
	Match          *C.MatchedRule    `json:"ruleMatch,omitempty"`
	Reason         string            `json:"reason,omitempty"`
	RuleIndex      *int              `json:"ruleIndex,omitempty"`
	RuleType       string            `json:"ruleType,omitempty"`
	Hops           []previewHop      `json:"hops,omitempty"`
	Trace          []previewRuleStep `json:"trace,omitempty"`
	TraceRuleIndex *int              `json:"traceRuleIndex,omitempty"`
	TraceTruncated bool              `json:"traceTruncated,omitempty"`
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
	if len(p.ProcessPath) > 4096 || strings.IndexFunc(p.ProcessPath, unicode.IsControl) >= 0 {
		return invalid("invalid process path")
	}
	metadata.ProcessPath = p.ProcessPath
	if p.SourcePort != nil {
		if *p.SourcePort < 1 || *p.SourcePort > 65535 {
			return invalid("source port must be between 1 and 65535")
		}
		metadata.SrcPort = uint16(*p.SourcePort)
	}
	if p.SourceIP != "" {
		ip, err := netip.ParseAddr(strings.TrimSpace(p.SourceIP))
		if err != nil || ip.Zone() != "" {
			return invalid("invalid source IP")
		}
		metadata.SrcIP = ip.Unmap()
	}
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
	result := preview.route(mode, rules, proxies)
	if params.SourceIP != "" || params.SourcePort != nil || params.ProcessPath != "" {
		result.InputVersion = 2
	}
	return result, nil
}

type offlineRulePreview struct {
	metadata           *C.Metadata
	providers          map[string]P.RuleProvider
	remaining          int
	proxies            map[string]C.Proxy
	paths              map[string]previewPolicyPath
	strategies         map[string]any
	trace              []previewRuleStep
	tracing, truncated bool
	endpointsSwapped   bool
}

func (p *offlineRulePreview) route(mode tunnel.TunnelMode, rules []C.Rule, proxies map[string]C.Proxy) *rulePreviewResult {
	p.proxies = proxies
	fixed := func(status, name string) *rulePreviewResult {
		path := p.policy(name)
		result := &rulePreviewResult{Status: status, Policy: name, Hops: path.hops, Reason: path.reason}
		if path.leaf != nil && path.leaf.Type() == C.Rematch {
			result.Reason = "rematch"
		}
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
	var previous []previewRuleStep
	previousIndex := -1
	var previousTruncated bool
	remember := func(index int, skipped bool) {
		if len(p.trace) == 0 || p.trace[0].Outcome == "disabled" {
			return
		}
		if skipped {
			p.trace[0].Outcome = "policySkipped"
		}
		previous, p.trace = p.trace, previous[:0]
		previousIndex, previousTruncated = index, p.truncated
	}
	for i, rule := range rules {
		if rule == nil {
			index := i
			return &rulePreviewResult{Status: "incomplete", Reason: "ruleType", RuleIndex: &index}
		}
		p.tracing = previewCompound(rule.RuleType()) || rule.RuleType() == C.RuleSet
		p.trace, p.truncated = p.trace[:0], false
		r := p.visit(rule, true, 0, "", 0)
		if !r.matched && r.reason == "" {
			remember(i, false)
			continue
		}
		name := r.target
		var path previewPolicyPath
		if len(name) > 1024 {
			name = ""
			r.reason = "limit"
		}
		if proxies[name] == nil && r.reason == "" {
			remember(i, true)
			continue
		}
		if name != "" {
			path = p.policy(name)
		}
		if r.reason == "" {
			r.reason = path.reason
			if leaf := path.leaf; leaf != nil {
				if leaf.Type() == C.Rematch {
					r.reason = "rematch"
				} else if leaf.Type() == C.Pass || (p.metadata.NetWork == C.UDP && (!path.udp || !leaf.SupportUDP())) {
					remember(i, true)
					continue
				}
			}
		}
		index := i
		result := &rulePreviewResult{Status: "matched", Policy: name, Hops: path.hops, Trace: p.trace, TraceTruncated: p.truncated}
		if len(result.Trace) > 0 {
			result.TraceRuleIndex = &index
		} else if r.reason == "" && previousIndex >= 0 {
			result.Trace, result.TraceRuleIndex, result.TraceTruncated = previous, &previousIndex, previousTruncated
		}
		if r.reason != "" {
			result.Status = "incomplete"
			result.Reason = r.reason
			result.RuleIndex = &index
			result.RuleType = rule.RuleType().String()
		} else if previewEvidenceFits(rule) {
			if rule.RuleType() == C.RuleSet && r.entry != nil && !previewEvidenceFits(r.entry) {
				r.entry = nil
			}
			result.Match = tunnel.PreviewMatch(index, rule, name, r.entry)
		}
		return result
	}
	result := fixed("fallback", "DIRECT")
	if previousIndex >= 0 {
		result.Trace, result.TraceRuleIndex, result.TraceTruncated = previous, &previousIndex, previousTruncated
	}
	return result
}

// Only predicates with known inputs and local, bounded evaluation may run here.
func (p *offlineRulePreview) predicate(rule C.Rule, allowResolution bool, depth int) previewDecision {
	kind := rule.RuleType()
	if (kind == C.GEOIP || kind == C.SrcGEOIP) && rule.Payload() != "lan" {
		return previewDecision{reason: "ruleType"}
	}
	var helper C.RuleMatchHelper
	needsIP := false
	switch kind {
	case C.Domain, C.DomainSuffix, C.DomainKeyword, C.DomainWildcard, C.Network, C.MATCH:
	case C.IPCIDR, C.IPSuffix, C.GEOIP:
		if !p.metadata.DstIP.IsValid() {
			if p.endpointsSwapped {
				return previewDecision{reason: "sourceIP"}
			}
			if allowResolution {
				helper.ResolveIP = func() { needsIP = true }
			}
		}
	case C.SrcIPCIDR, C.SrcIPSuffix, C.SrcGEOIP:
		if !p.metadata.SrcIP.IsValid() {
			if p.endpointsSwapped {
				return previewDecision{reason: "destinationIP"}
			}
			return previewDecision{reason: "sourceIP"}
		}
	case C.SrcPort, C.DstPort:
		if (!p.endpointsSwapped && kind == C.SrcPort && p.metadata.SrcPort == 0) ||
			(p.endpointsSwapped && kind == C.DstPort && p.metadata.DstPort == 0) {
			return previewDecision{reason: "sourcePort"}
		}
	case C.ProcessName, C.ProcessNameWildcard:
		if p.metadata.Process == "" {
			return previewDecision{reason: "metadata"}
		}
	case C.ProcessPath, C.ProcessPathWildcard:
		if p.metadata.ProcessPath == "" {
			return previewDecision{reason: "processPath"}
		}
	case C.RuleSet:
		return p.evaluateSet(rule, allowResolution, depth)
	case C.AND, C.OR, C.NOT, C.SubRules:
		return p.logical(rule, allowResolution, depth)
	case C.InPort, C.DSCP, C.InUser, C.InName, C.InType, C.Uid, C.RematchName:
		return previewDecision{reason: "metadata"}
	default:
		return previewDecision{reason: "ruleType"}
	}
	matched, _ := rule.Match(p.metadata, helper)
	if needsIP {
		return previewDecision{reason: "destinationIP"}
	}
	return previewDecision{matched: matched, target: rule.Adapter()}
}

func (p *offlineRulePreview) evaluateSet(rule C.Rule, allowResolution bool, depth int) previewDecision {
	opts, ok := rule.(interface{ PreviewOptions() (bool, bool) })
	if !ok {
		return previewDecision{reason: "ruleType"}
	}
	source, noResolve := opts.PreviewOptions()
	provider := p.providers[rule.Payload()]
	if provider == nil {
		return previewDecision{}
	}
	strategy, seen := p.strategies[rule.Payload()]
	if !seen {
		if len(p.strategies) >= 512 {
			return previewDecision{reason: "limit"}
		}
		strategy = provider.Strategy()
		if p.strategies == nil {
			p.strategies = make(map[string]any)
		}
		p.strategies[rule.Payload()] = strategy
	}
	if strategy == nil {
		return previewDecision{}
	}
	if source {
		p.swapRuleEndpoints()
		defer p.swapRuleEndpoints()
		allowResolution = false
	}
	switch provider.Behavior() {
	case P.Classical:
		members, ok := strategy.(interface{ PreviewRules() []C.Rule })
		if !ok {
			return previewDecision{reason: "ruleType"}
		}
		for _, member := range members.PreviewRules() {
			r := p.visit(member, allowResolution && !noResolve, depth+1, "", 0)
			if r.reason != "" {
				return r
			}
			if r.matched {
				return previewDecision{matched: true, target: rule.Adapter(), entry: member}
			}
		}
		return previewDecision{}
	case P.IPCIDR:
		if !p.metadata.DstIP.IsValid() {
			if p.endpointsSwapped {
				return previewDecision{reason: "sourceIP"}
			}
			if noResolve || !allowResolution {
				return previewDecision{}
			}
			return previewDecision{reason: "destinationIP"}
		}
	case P.Domain:
	default:
		return previewDecision{reason: "ruleType"}
	}
	matcher, ok := strategy.(interface {
		Match(*C.Metadata, C.RuleMatchHelper) bool
	})
	if !ok {
		return previewDecision{reason: "ruleType"}
	}
	return previewDecision{matched: matcher.Match(p.metadata, C.RuleMatchHelper{}), target: rule.Adapter()}
}

// Source rule sets swap only endpoints and disable DNS, including for nested members.
func (p *offlineRulePreview) swapRuleEndpoints() {
	p.metadata.SwapSrcDst()
	p.endpointsSwapped = !p.endpointsSwapped
}

type previewPolicyPath struct {
	hops   []previewHop
	leaf   C.Proxy
	udp    bool
	reason string
}

func (p *offlineRulePreview) policy(name string) previewPolicyPath {
	if path, ok := p.paths[name]; ok {
		return path
	}
	path := previewPath(p.proxies[name])
	if len(path.hops) > 1 {
		if len(p.paths) >= 128 {
			return previewPolicyPath{reason: "limit"}
		}
		if p.paths == nil {
			p.paths = make(map[string]previewPolicyPath)
		}
		p.paths[name] = path
	}
	return path
}

func previewPath(proxy C.Proxy) previewPolicyPath {
	path := previewPolicyPath{udp: true}
	for proxy != nil {
		if len(path.hops) >= 16 || len(proxy.Name()) > 1024 {
			path.reason = "limit"
			return path
		}
		kind := proxy.Type()
		path.hops = append(path.hops, previewHop{proxy.Name(), kind.String()})
		switch kind {
		case C.Selector:
			selector, ok := proxy.Adapter().(interface{ PreviewSelection() (C.Proxy, bool) })
			if !ok {
				path.reason = "dynamicPolicy"
				return path
			}
			next, udp := selector.PreviewSelection()
			proxy = next
			path.udp = path.udp && udp
		case C.LoadBalance, C.URLTest, C.Fallback, C.Relay:
			path.reason = "dynamicPolicy"
			return path
		default:
			path.leaf = proxy
			return path
		}
	}
	path.reason = "dynamicPolicy"
	return path
}
