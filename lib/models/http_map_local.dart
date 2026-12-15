import 'dart:convert';
import 'dart:io';

import 'package:freezed_annotation/freezed_annotation.dart';

part 'generated/http_map_local.freezed.dart';
part 'generated/http_map_local.g.dart';

const maxHttpMapLocalRules = 64;
const maxHttpMapLocalBodyBytes = 64 * 1024;
const maxHttpMapLocalTotalBytes = 256 * 1024;

enum HttpMapLocalIssue {
  invalidUrl,
  invalidStatus,
  invalidContentType,
  bodyTooLarge,
  duplicateUrl,
  tooManyRules,
  totalTooLarge,
}

@freezed
abstract class HttpMapLocalRule with _$HttpMapLocalRule {
  const factory HttpMapLocalRule({
    required String url,
    @Default(200) int status,
    @Default('text/plain; charset=utf-8') String contentType,
    @Default('') String body,
  }) = _HttpMapLocalRule;

  factory HttpMapLocalRule.fromJson(Map<String, Object?> json) =>
      _$HttpMapLocalRuleFromJson(json);
}

final _httpUrl = RegExp(r'^http://([^/]+)(/.*)?$', caseSensitive: false);
final _dnsLabel = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?$');
final _invalidEscape = RegExp(r'%(?![0-9a-fA-F]{2})');
final _httpPath = RegExp(r'''^[-a-zA-Z0-9._~!$&'()*+,;=:@/%]*$''');
final _httpAuthority = RegExp(r'^(\[[^\]]+\]|[^:\[\]]+)(?::([0-9]+))?$');
final _mediaType = RegExp(
  r'''[!#$%&'+.^_`|~0-9a-zA-Z-]+/[!#$%&'+.^_`|~0-9a-zA-Z-]+''',
);
final _mediaParameter = RegExp(
  r'''; *([!#$%&'*+.^_`|~0-9a-zA-Z-]+) *= *([!#$%&'*+.^_`|~0-9a-zA-Z-]+|"(?:[\x20-\x21\x23-\x5b\x5d-\x7e]|\\[\x20-\x7e])*")''',
);

String? httpMapLocalUrlKey(String value) {
  if (value.length > 4096 ||
      value.codeUnits.any((unit) => unit <= 32 || unit > 126) ||
      value.contains(RegExp(r'[?#\\]')) ||
      _invalidEscape.hasMatch(value)) {
    return null;
  }
  final match = _httpUrl.firstMatch(value);
  final uri = Uri.tryParse(value);
  if (match == null ||
      uri == null ||
      uri.userInfo.isNotEmpty ||
      !_httpPath.hasMatch(match[2] ?? '/')) {
    return null;
  }
  final authority = match[1]!;
  if (authority.endsWith(':') ||
      authority.contains('@') ||
      authority.contains('%')) {
    return null;
  }
  final hostPort = _httpAuthority.firstMatch(authority);
  if (hostPort == null) return null;
  final port = int.tryParse(hostPort[2] ?? '80', radix: 10);
  if (port == null || port < 1 || port > 65535) return null;
  var host = uri.host;
  if (authority.startsWith('[')) {
    host = host.replaceAll('[', '').replaceAll(']', '');
    final address = InternetAddress.tryParse(host);
    if (address?.type != InternetAddressType.IPv6 || host.contains('%')) {
      return null;
    }
    host =
        '[${address!.rawAddress.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}]';
  } else if (host.isEmpty ||
      host.length > 253 ||
      host
          .split('.')
          .any((label) => label.length > 63 || !_dnsLabel.hasMatch(label))) {
    return null;
  }
  return '${host.toLowerCase()}:$port${match[2] ?? '/'}';
}

bool _validContentType(String value) {
  if (value.isEmpty) return true;
  if (value.length > 256 ||
      value.codeUnits.any((unit) => unit < 32 || unit > 126)) {
    return false;
  }
  final text = value.trim();
  final media = _mediaType.matchAsPrefix(text);
  if (media == null) return false;
  final parameters = <String, String>{};
  var index = media.end;
  while (index < text.length) {
    while (index < text.length && text[index] == ' ') {
      index++;
    }
    if (index == text.length || text.substring(index) == ';') return true;
    final parameter = _mediaParameter.matchAsPrefix(text, index);
    if (parameter == null) return false;
    final name = parameter[1]!.toLowerCase();
    var parsed = parameter[2]!;
    if (parsed.startsWith('"')) {
      parsed = parsed
          .substring(1, parsed.length - 1)
          .replaceAllMapped(
            RegExp(r'\\([()<>@,;:\\"/\[\]?=])'),
            (match) => match[1]!,
          );
    }
    if (parameters.containsKey(name) && parameters[name] != parsed) {
      return false;
    }
    parameters[name] = parsed;
    index = parameter.end;
  }
  return true;
}

HttpMapLocalIssue? validateHttpMapLocalRules(List<HttpMapLocalRule> rules) {
  if (rules.length > maxHttpMapLocalRules) {
    return HttpMapLocalIssue.tooManyRules;
  }
  final keys = <String>{};
  var total = 0;
  for (final rule in rules) {
    final key = httpMapLocalUrlKey(rule.url);
    if (key == null) return HttpMapLocalIssue.invalidUrl;
    if (!keys.add(key)) return HttpMapLocalIssue.duplicateUrl;
    if (rule.status < 200 ||
        rule.status == 204 ||
        rule.status == 205 ||
        rule.status >= 300 && rule.status < 400 ||
        rule.status > 599) {
      return HttpMapLocalIssue.invalidStatus;
    }
    if (!_validContentType(rule.contentType)) {
      return HttpMapLocalIssue.invalidContentType;
    }
    final bytes = utf8.encode(rule.body).length;
    if (bytes > maxHttpMapLocalBodyBytes) {
      return HttpMapLocalIssue.bodyTooLarge;
    }
    total += bytes;
    if (total > maxHttpMapLocalTotalBytes) {
      return HttpMapLocalIssue.totalTooLarge;
    }
  }
  return null;
}
