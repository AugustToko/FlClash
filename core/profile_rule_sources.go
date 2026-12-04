package core

import (
	"path/filepath"
	"strconv"
	"strings"

	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"go.yaml.in/yaml/v3"
)

// The YAML writer drains the document before Mihomo constructs its rules.
type profileRuleSources struct {
	profileID   int64
	rules       []int
	overlayRows int
	tables      map[string][]int
}

func sourceProfileID(path string) int64 {
	id, ok := strings.CutSuffix(filepath.Base(path), ".yaml")
	if !ok || len(id) == 0 || id[0] < '1' || id[0] > '9' {
		return 0
	}
	value, err := strconv.ParseInt(id, 10, 64)
	if err != nil {
		return 0
	}
	return value
}

func (s *profileRuleSources) collect(profile, merged, tables *yaml.Node) {
	if merged = resolveAlias(merged); merged != nil && merged.Kind == yaml.SequenceNode {
		s.rules = profileRuleLines(profile)
		s.overlayRows = len(merged.Content) - len(s.rules)
	}
	if tables = resolveAlias(tables); tables == nil || tables.Kind != yaml.MappingNode {
		return
	}
	// Decoding node values expands merge keys but retains the original rule positions.
	var sequences map[string]yaml.Node
	if err := tables.Decode(&sequences); err != nil {
		return
	}
	s.tables = make(map[string][]int, len(sequences))
	for name, sequence := range sequences {
		s.tables[name] = profileRuleLines(&sequence)
	}
}

func profileRuleLines(node *yaml.Node) []int {
	node = resolveAlias(node)
	if node == nil || node.Kind != yaml.SequenceNode {
		return nil
	}
	lines := make([]int, len(node.Content))
	for i, item := range node.Content {
		lines[i] = item.Line
	}
	return lines
}

func (s *profileRuleSources) attach(cfg *config.Config) {
	// Decoding null into []string can omit a row and invalidate all subsequent positions.
	if len(cfg.Rules) == s.overlayRows+len(s.rules) && s.overlayRows >= 0 {
		for i, line := range s.rules {
			if rule, ok := cfg.Rules[s.overlayRows+i].(interface{ SetProfileSource(int, int64) }); ok {
				rule.SetProfileSource(line, s.profileID)
			}
		}
	}
	for name, lines := range s.tables {
		rules := cfg.SubRules[name]
		if len(lines) != len(rules) {
			continue
		}
		for i, line := range lines {
			rules[i] = &profileSubRule{Rule: rules[i], line: line, profileID: s.profileID}
		}
	}
}

type profileSubRule struct {
	C.Rule
	line      int
	profileID int64
}

func (r *profileSubRule) ProfileSource() (int, int64) { return r.line, r.profileID }
