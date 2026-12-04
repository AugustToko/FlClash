import 'package:fl_clash/models/common.dart';

enum RulePreviewStatus { matched, fallback, direct, global, incomplete }

enum RulePreviewReason {
  destinationIP,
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

  const CoreRulePreview({
    required this.status,
    this.policy,
    this.ruleMatch,
    this.reason,
    this.ruleIndex,
    this.ruleType,
    this.hops = const [],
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
