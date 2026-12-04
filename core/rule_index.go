package core

import (
	"sync"
	"time"

	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type ruleKey struct {
	kind    string
	payload string
	adapter string
}

// Trackers without a captured match can still resolve a legacy index from their route.
type ruleTable struct {
	mu     sync.Mutex
	rules  []C.Rule
	since  time.Time
	seen   time.Time
	byRule map[C.Rule]int
	byKey  map[ruleKey]int
}

var currentRuleTable ruleTable

// A config apply observes the list it swaps in. One swapped in elsewhere, as by the external
// controller, is found only when next asked for, and counts from when the last was still seen.
func (t *ruleTable) refresh() bool {
	rules := tunnel.RulesSnapshot()
	last := t.seen
	t.seen = time.Now()
	if t.byRule != nil && len(rules) == len(t.rules) && (len(rules) == 0 || &rules[0] == &t.rules[0]) {
		return false
	}
	t.rules = rules
	t.since = last
	t.byRule = make(map[C.Rule]int, len(rules))
	t.byKey = make(map[ruleKey]int, len(rules))
	for index, rule := range rules {
		if _, ok := t.byRule[rule]; !ok {
			t.byRule[rule] = index
		}
		key := ruleKey{rule.RuleType().String(), rule.Payload(), rule.Adapter()}
		if _, ok := t.byKey[key]; !ok {
			t.byKey[key] = index
		}
	}
	return true
}

func (t *ruleTable) observe() {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.refresh() {
		t.since = t.seen
	}
}

func (t *ruleTable) indexOfRule(rule C.Rule, metadata *C.Metadata) *int {
	if rule == nil || metadata.SpecialRules != "" {
		return nil
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.refresh()
	index, ok := t.byRule[rule]
	return found(index, ok)
}

// A listed connection opened before the current list was routed by one since replaced.
func (t *ruleTable) indexOf(info *statistic.TrackerInfo, listed bool) *int {
	if info.Rule == "" || info.Metadata == nil || len(info.Chain) == 0 {
		return nil
	}
	match := info.Metadata.RuleMatch
	if (match != nil && match.Table != "") || (match == nil && info.Metadata.SpecialRules != "") {
		return nil
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.refresh()
	if listed && info.Start.Before(t.since) {
		return nil
	}
	if match != nil {
		if match.Index < 0 || match.Index >= len(t.rules) {
			return nil
		}
		rule := t.rules[match.Index]
		if rule.RuleType().String() != match.Type || rule.Payload() != match.Payload || rule.Adapter() != match.Target {
			return nil
		}
		return &match.Index
	}
	// Chain.Last names the leaf; the rule's policy ends the chain.
	index, ok := t.byKey[ruleKey{info.Rule, info.RulePayload, info.Chain[len(info.Chain)-1]}]
	return found(index, ok)
}

func found(index int, ok bool) *int {
	if !ok {
		return nil
	}
	return &index
}

type requestInfo struct {
	*statistic.TrackerInfo
	RuleIndex  *int           `json:"ruleIndex,omitempty"`
	RuleMatch  *C.MatchedRule `json:"ruleMatch,omitempty"`
	DnsQueries []uint64       `json:"dnsQueries,omitempty"`
}

type connectionSnapshot struct {
	DownloadTotal int64         `json:"downloadTotal"`
	UploadTotal   int64         `json:"uploadTotal"`
	Connections   []requestInfo `json:"connections"`
	Memory        uint64        `json:"memory"`
}

func requestFromTrackerInfo(info *statistic.TrackerInfo, listed bool) requestInfo {
	request := requestInfo{TrackerInfo: info, RuleIndex: currentRuleTable.indexOf(info, listed)}
	if info.Rule != "" && info.Metadata != nil {
		request.RuleMatch = info.Metadata.RuleMatch
	}
	return request
}

func newRequestInfo(tracker statistic.Tracker) requestInfo {
	info := tracker.Info()
	request := requestFromTrackerInfo(info, false)
	request.DnsQueries = currentDnsTrail.linkedQueries(info.Metadata, info.Start, dialedAddr(info))
	return request
}

func newConnectionSnapshot(snapshot *statistic.Snapshot) *connectionSnapshot {
	result := &connectionSnapshot{
		DownloadTotal: snapshot.DownloadTotal,
		UploadTotal:   snapshot.UploadTotal,
		Memory:        snapshot.Memory,
	}
	for _, info := range snapshot.Connections {
		result.Connections = append(result.Connections, requestFromTrackerInfo(info, true))
	}
	return result
}

type ruleEntry struct {
	Type    string `json:"type"`
	Payload string `json:"payload"`
	Target  string `json:"target"`
}

type ruleList struct {
	Rules []ruleEntry `json:"rules"`
}

// handleGetRules lists the table ruleIndex points into, written as a tracker names its rule.
func handleGetRules() ruleList {
	t := &currentRuleTable
	t.mu.Lock()
	defer t.mu.Unlock()
	t.refresh()
	list := ruleList{Rules: make([]ruleEntry, 0, len(t.rules))}
	for _, rule := range t.rules {
		list.Rules = append(list.Rules, ruleEntry{rule.RuleType().String(), rule.Payload(), rule.Adapter()})
	}
	return list
}
