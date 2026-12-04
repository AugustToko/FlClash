import 'package:fl_clash/models/common.dart';

enum RulePreviewStatus { matched, fallback, direct, global, incomplete }

enum RulePreviewOutcome {
  matched,
  missed,
  incomplete,
  skipped,
  policySkipped,
  disabled,
}

class RulePreviewStep {
  static final _outcomes = RulePreviewOutcome.values.asNameMap();

  final int depth;
  final String type;
  final String payload;
  final RulePreviewOutcome outcome;
  final ({String table, int index})? position;
  final int? profileLine;
  final int? profileId;

  const RulePreviewStep({
    required this.depth,
    required this.type,
    required this.outcome,
    this.payload = '',
    this.position,
    this.profileLine,
    this.profileId,
  });

  static RulePreviewStep? _read(Object? value, int maxDepth) {
    if (value is! Map) return null;
    final depth = value['depth'];
    final type = value['type'];
    final outcome = _outcomes[value['outcome']];
    if (depth is! int ||
        depth < 0 ||
        depth > maxDepth ||
        type is! String ||
        type.isEmpty ||
        type.length > 64 ||
        outcome == null) {
      return null;
    }
    final line = value['profileLine'];
    final id = value['profileId'];
    return RulePreviewStep(
      depth: depth,
      type: type,
      outcome: outcome,
      payload: switch (value['payload']) {
        final String payload when payload.length <= 512 => payload,
        _ => '',
      },
      position: switch (value) {
        {'table': final String table, 'index': final int index}
            when table.isNotEmpty &&
                table.length <= 1024 &&
                index >= 0 &&
                index < 0x7fffffff =>
          (table: table, index: index),
        _ => null,
      },
      profileLine: line is int && line > 0 ? line : null,
      profileId: line is int && line > 0 && id is int && id > 0 ? id : null,
    );
  }
}

enum RulePreviewReason {
  destinationIP,
  sourceIP,
  sourcePort,
  processPath,
  metadata,
  ruleType,
  dynamicPolicy,
  rematch,
  limit,
  unknown,
}

class CoreRulePreview {
  final RulePreviewStatus status;
  final String? policy;
  final ConnectionRuleMatch? ruleMatch;
  final RulePreviewReason? reason;
  final int? ruleIndex;
  final String? ruleType;
  final List<({String name, String type})> hops;
  final List<RulePreviewStep> trace;
  final int? traceRuleIndex;
  final bool traceTruncated;

  const CoreRulePreview({
    required this.status,
    this.policy,
    this.ruleMatch,
    this.reason,
    this.ruleIndex,
    this.ruleType,
    this.hops = const [],
    this.trace = const [],
    this.traceRuleIndex,
    this.traceTruncated = false,
  });

  factory CoreRulePreview.fromJson(Map<String, Object?> json) {
    final status = RulePreviewStatus.values.asNameMap()[json['status']];
    if (status == null) {
      throw const FormatException('Unknown rule preview status');
    }
    final incomplete = status == RulePreviewStatus.incomplete;
    final policy = json['policy'];
    final reason = json['reason'];
    if (incomplete && (reason is! String || reason.isEmpty) ||
        !incomplete && (policy is! String || policy.isEmpty)) {
      throw const FormatException('Incomplete rule preview response');
    }

    final trace = <RulePreviewStep>[];
    final rows = json['trace'];
    final supportsTrace =
        status == RulePreviewStatus.matched ||
        status == RulePreviewStatus.fallback ||
        incomplete;
    var traceTruncated = supportsTrace && json['traceTruncated'] == true;
    if (supportsTrace && rows is List) {
      for (final row in rows.take(32)) {
        final step = RulePreviewStep._read(
          row,
          trace.isEmpty ? 0 : trace.last.depth + 1,
        );
        if (step == null) break;
        trace.add(step);
      }
      traceTruncated |= trace.length < rows.length;
    }
    return CoreRulePreview(
      status: status,
      policy: policy as String?,
      reason: incomplete
          ? RulePreviewReason.values.asNameMap()[reason] ??
                RulePreviewReason.unknown
          : null,
      ruleIndex: switch (json['ruleIndex']) {
        final int index when incomplete && index >= 0 => index,
        _ => null,
      },
      ruleType: incomplete ? json['ruleType'] as String? : null,
      ruleMatch: status == RulePreviewStatus.matched
          ? connectionRuleMatchFromJson(json['ruleMatch'])
          : null,
      trace: List.unmodifiable(trace),
      traceRuleIndex: switch (json['traceRuleIndex']) {
        final int index
            when trace.isNotEmpty && index >= 0 && index < 0x7fffffff =>
          index,
        _ => null,
      },
      traceTruncated: traceTruncated,
      hops: List.unmodifiable([
        for (final hop in json['hops'] as List? ?? const [])
          switch (hop) {
            {'name': final String name, 'type': final String type}
                when name.isNotEmpty && type.isNotEmpty =>
              (name: name, type: type),
            _ => throw const FormatException('Invalid policy hop'),
          },
      ]),
    );
  }
}
