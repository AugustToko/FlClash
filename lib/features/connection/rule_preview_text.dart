import 'package:fl_clash/core/rule_preview.dart';
import 'package:fl_clash/l10n/l10n.dart';

import 'tracker_texts.dart';

String? rulePreviewStatusText(AppLocalizations l, CoreRulePreview result) =>
    switch (result.status) {
      RulePreviewStatus.direct => l.actionDirectMode,
      RulePreviewStatus.global => l.connectionRuleGlobal,
      RulePreviewStatus.fallback => l.rulePreviewFallback,
      RulePreviewStatus.matched => null,
      RulePreviewStatus.incomplete => switch (result.reason) {
        RulePreviewReason.destinationIP => l.rulePreviewNeedsIp,
        RulePreviewReason.sourceIP => l.rulePreviewNeedsSourceIp,
        RulePreviewReason.sourcePort => l.rulePreviewNeedsSourcePort,
        RulePreviewReason.processPath => l.rulePreviewNeedsProcessPath,
        RulePreviewReason.metadata => l.rulePreviewNeedsMetadata,
        RulePreviewReason.ruleType => l.rulePreviewUnsupportedRule,
        RulePreviewReason.dynamicPolicy => l.rulePreviewDynamicPolicy,
        RulePreviewReason.rematch => l.rulePreviewRematch,
        RulePreviewReason.limit => l.rulePreviewLimit,
        _ => l.rulePreviewIncomplete,
      },
    };

String rulePreviewStepCaption(AppLocalizations l, RulePreviewStep step) => [
  switch (step.outcome) {
    RulePreviewOutcome.matched => l.rulePreviewPredicateMatched,
    RulePreviewOutcome.missed => l.rulePreviewPredicateMissed,
    RulePreviewOutcome.incomplete => l.rulePreviewPredicateUnknown,
    RulePreviewOutcome.skipped => l.rulePreviewPredicateSkipped,
    RulePreviewOutcome.policySkipped => l.rulePreviewPredicatePolicySkipped,
    RulePreviewOutcome.disabled => l.rulePreviewPredicateDisabled,
  },
  if (step.position case final position?)
    l.rulePreviewNamedRule(position.table, position.index + 1),
  if (step.profileLine case final line?)
    switch (step.profileId) {
      final id? => l.rulePreviewSourceFileLine('$id.yaml', line),
      null => l.rulePreviewSourceLine(line),
    },
].join(' · ');

String rulePreviewTraceTitle(AppLocalizations l, CoreRulePreview result) =>
    switch (result.traceRuleIndex) {
      final index? => l.rulePreviewTraceMainRule(index + 1),
      null => l.rulePreviewRuleTrace,
    };

String rulePreviewTraceText(AppLocalizations l, CoreRulePreview result) {
  final incomplete = result.status == RulePreviewStatus.incomplete;
  final lines = [
    ?rulePreviewStatusText(l, result),
    if (result.policy case final policy?)
      '${incomplete ? l.rulePreviewCandidate : l.ruleTarget} · $policy',
    if (result.ruleMatch case final match?) matchedRulePosition(l, match),
    if (incomplete && result.ruleIndex != null && result.ruleType != null)
      l.rulePreviewStoppedAt(result.ruleIndex! + 1, result.ruleType!),
    rulePreviewTraceTitle(l, result),
    for (final step in result.trace)
      '${'  ' * step.depth}${ruleConditionText(step.type, step.payload)} · ${rulePreviewStepCaption(l, step)}',
    if (result.traceTruncated) l.rulePreviewTraceLimited,
  ];
  return lines
      .map((line) => line.replaceAll('\r', r'\r').replaceAll('\n', r'\n'))
      .join('\n');
}
