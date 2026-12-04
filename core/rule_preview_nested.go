package core

import C "github.com/metacubex/mihomo/constant"

const maxPreviewDepth = 32
const maxPreviewSteps = 32

type previewRuleStep struct {
	Depth       int    `json:"depth"`
	Type        string `json:"type"`
	Outcome     string `json:"outcome"`
	Payload     string `json:"payload,omitempty"`
	Table       string `json:"table,omitempty"`
	Index       *int   `json:"index,omitempty"`
	ProfileLine int    `json:"profileLine,omitempty"`
	ProfileID   int64  `json:"profileId,omitempty"`
}

type previewDecision struct {
	matched bool
	target  string
	entry   C.Rule
	reason  string
}

type previewLogic interface {
	PreviewChildren() []C.Rule
	PreviewSubTable() []C.Rule
}

func previewCompound(kind C.RuleType) bool {
	switch kind {
	case C.AND, C.OR, C.NOT, C.SubRules:
		return true
	}
	return false
}

func (p *offlineRulePreview) visit(rule C.Rule, resolve bool, depth int, table string, index int) previewDecision {
	if depth > maxPreviewDepth {
		p.truncated = p.tracing
		return previewDecision{reason: "limit"}
	}
	if rule == nil {
		p.truncated = p.tracing
		return previewDecision{reason: "ruleType"}
	}
	slot := len(p.trace)
	if p.tracing {
		if slot == maxPreviewSteps {
			p.truncated = true
		} else {
			step := previewRuleStep{Depth: depth, Type: rule.RuleType().String()}
			if table != "" {
				step.Table = table
				step.Index = &index
			}
			if !previewCompound(rule.RuleType()) {
				if v := rule.Payload(); len(v) <= 512 {
					step.Payload = v
				} else {
					p.truncated = true
				}
			}
			if source, ok := rule.(interface{ ProfileSource() (int, int64) }); ok {
				if line, id := source.ProfileSource(); line > 0 {
					step.ProfileLine = line
					if id > 0 {
						step.ProfileID = id
					}
				}
			}
			p.trace = append(p.trace, step)
		}
	}
	r := previewDecision{}
	disabled := false
	p.remaining--
	if p.remaining < 0 {
		r.reason = "limit"
	} else {
		if located, ok := rule.(*profileSubRule); ok {
			rule = located.Rule
		}
		if wrapper, ok := rule.(C.RuleWrapper); ok {
			if wrapper.IsDisabled() {
				disabled = true
				rule = nil
			} else {
				rule = wrapper.Unwrap()
			}
		}
		if rule != nil {
			r = p.predicate(rule, resolve, depth)
		}
	}
	if slot < len(p.trace) {
		outcome := "missed"
		if r.reason != "" {
			outcome = "incomplete"
		} else if disabled {
			outcome = "disabled"
		} else if r.matched {
			outcome = "matched"
		}
		p.trace[slot].Outcome = outcome
	}
	return r
}

func (p *offlineRulePreview) logical(rule C.Rule, resolve bool, depth int) previewDecision {
	node, ok := rule.(previewLogic)
	if !ok {
		return previewDecision{reason: "ruleType"}
	}
	kind := rule.RuleType()
	children := node.PreviewChildren()
	if (kind == C.NOT || kind == C.SubRules) && len(children) != 1 {
		return previewDecision{reason: "ruleType"}
	}
	for _, child := range children {
		r := p.visit(child, resolve, depth+1, "", 0)
		if r.reason != "" {
			return r
		}
		switch kind {
		case C.NOT:
			return previewDecision{matched: !r.matched, target: rule.Adapter()}
		case C.OR:
			if r.matched {
				return previewDecision{matched: true, target: rule.Adapter()}
			}
		case C.AND:
			if !r.matched {
				return previewDecision{}
			}
		case C.SubRules:
			if r.matched {
				return p.namedTable(rule.Adapter(), node.PreviewSubTable(), resolve, depth+1)
			}
			return previewDecision{}
		}
	}
	return previewDecision{matched: kind == C.AND, target: rule.Adapter()}
}

// Read-only predicates can reuse a nested table's decision when the live matcher checks it again.
func (p *offlineRulePreview) namedTable(name string, rules []C.Rule, resolve bool, depth int) previewDecision {
	if name == "" || len(name) > 1024 {
		return previewDecision{reason: "limit"}
	}
	for i, rule := range rules {
		slot := len(p.trace)
		r := p.visit(rule, resolve, depth, name, i)
		if r.reason != "" {
			return r
		}
		if !r.matched {
			continue
		}
		if len(r.target) > 1024 {
			if slot < len(p.trace) {
				p.trace[slot].Outcome = "incomplete"
			}
			return previewDecision{reason: "limit"}
		}
		pass := r.target == "PASS-RULE"
		if !pass && p.proxies[r.target] != nil {
			path := p.policy(r.target)
			if path.reason != "" {
				if slot < len(p.trace) {
					p.trace[slot].Outcome = "incomplete"
				}
				return previewDecision{reason: path.reason, target: r.target}
			}
			pass = path.leaf != nil && path.leaf.Type() == C.PassRule
		}
		if !pass {
			return r
		}
		if slot < len(p.trace) {
			p.trace[slot].Outcome = "skipped"
		}
	}
	return previewDecision{}
}

// Mihomo formats logical payloads recursively, including branches never evaluated.
func previewEvidenceFits(rule C.Rule) bool {
	if !previewCompound(rule.RuleType()) || rule.RuleType() == C.SubRules {
		return true
	}
	remaining := 4096
	var fits func(C.Rule, int) bool
	fits = func(r C.Rule, depth int) bool {
		if r == nil || depth > maxPreviewDepth || remaining <= 0 {
			return false
		}
		if located, ok := r.(*profileSubRule); ok {
			r = located.Rule
		}
		if wrapper, ok := r.(C.RuleWrapper); ok {
			r = wrapper.Unwrap()
		}
		remaining -= len(r.RuleType().String()) + 8
		if previewCompound(r.RuleType()) && r.RuleType() != C.SubRules {
			node, ok := r.(previewLogic)
			if !ok {
				return false
			}
			for _, child := range node.PreviewChildren() {
				if !fits(child, depth+1) {
					return false
				}
			}
		} else {
			remaining -= len(r.Payload())
		}
		return remaining >= 0
	}
	return fits(rule, 0)
}
