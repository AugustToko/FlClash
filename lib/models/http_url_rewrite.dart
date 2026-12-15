import 'package:freezed_annotation/freezed_annotation.dart';

import 'http_map_local.dart';

part 'generated/http_url_rewrite.freezed.dart';
part 'generated/http_url_rewrite.g.dart';

const maxHttpUrlRewriteRules = 64;

@JsonEnum(valueField: 'wire')
enum HttpUrlRewriteAction {
  redirect302('302'),
  redirect307('307'),
  reject('reject');

  const HttpUrlRewriteAction(this.wire);

  final String wire;
}

enum HttpUrlRewriteIssue {
  invalidPattern,
  invalidDestination,
  redirectLoop,
  duplicatePattern,
  tooManyRules,
}

@freezed
abstract class HttpUrlRewriteRule with _$HttpUrlRewriteRule {
  const factory HttpUrlRewriteRule({
    required String pattern,
    required HttpUrlRewriteAction action,
    @Default('') String destination,
  }) = _HttpUrlRewriteRule;

  factory HttpUrlRewriteRule.fromJson(Map<String, Object?> json) =>
      _$HttpUrlRewriteRuleFromJson(json);
}

String? httpUrlRewritePatternKey(String pattern) {
  final wildcard = pattern.indexOf('*');
  if (wildcard >= 0 && wildcard != pattern.length - 1) return null;
  return httpMapLocalUrlKey(pattern);
}

HttpUrlRewriteIssue? validateHttpUrlRewriteRule(
  HttpUrlRewriteRule rule,
  Set<String> otherPatterns,
) {
  final pattern = httpUrlRewritePatternKey(rule.pattern);
  if (pattern == null) return HttpUrlRewriteIssue.invalidPattern;
  if (otherPatterns.contains(pattern)) {
    return HttpUrlRewriteIssue.duplicatePattern;
  }
  if (rule.action == HttpUrlRewriteAction.reject) {
    return rule.destination.isEmpty
        ? null
        : HttpUrlRewriteIssue.invalidDestination;
  }
  final destination = rule.destination;
  final wildcard = pattern.endsWith('*');
  final capture = destination.indexOf(r'$');
  if (destination.length > 4096 ||
      destination.contains('*') ||
      capture >= 0 &&
          (!wildcard ||
              capture != destination.length - 2 ||
              !destination.endsWith(r'$1'))) {
    return HttpUrlRewriteIssue.invalidDestination;
  }
  final secure = destination.toLowerCase().startsWith('https://');
  final target = httpMapLocalUrlKey(
    secure ? destination.replaceRange(0, 5, 'http') : destination,
  );
  if (target == null) return HttpUrlRewriteIssue.invalidDestination;
  if (!secure &&
      (wildcard
          ? target.startsWith(pattern.substring(0, pattern.length - 1))
          : target == pattern)) {
    return HttpUrlRewriteIssue.redirectLoop;
  }
  return null;
}

HttpUrlRewriteIssue? validateHttpUrlRewriteRules(
  List<HttpUrlRewriteRule> rules,
) {
  if (rules.length > maxHttpUrlRewriteRules) {
    return HttpUrlRewriteIssue.tooManyRules;
  }
  final patterns = <String>{};
  for (final rule in rules) {
    final issue = validateHttpUrlRewriteRule(rule, patterns);
    if (issue != null) return issue;
    patterns.add(httpUrlRewritePatternKey(rule.pattern)!);
  }
  return null;
}
