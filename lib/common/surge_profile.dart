import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cidr.dart';
import 'mitm_network.dart';
import 'surge_rules.dart';

enum SurgeProfileIssue {
  invalid,
  unsupported,
  unsupportedRule,
  invalidUrl,
  invalidHost,
  invalidPort,
  invalidCidr,
  emptyGroup,
  emptyRuleSet,
  missingPolicy,
  loop,
  duplicate,
  limit,
}

/// Never retain the input line. A credential or signed URL may be part of it.
final class SurgeProfileException implements Exception {
  const SurgeProfileException(
    this.line,
    this.section,
    this.issue, {
    this.cycle = const [],
  });

  final int line;
  final String section;
  final SurgeProfileIssue issue;
  final List<int> cycle;

  @override
  String toString() => 'SurgeProfileException($line, $section, ${issue.name})';
}

const _sections = {
  'general': 'General',
  'proxy': 'Proxy',
  'proxy group': 'Proxy Group',
  'rule': 'Rule',
  'host': 'Host',
};

const _unsupportedSections = {
  'script': 'Script',
  'mitm': 'MITM',
  'url rewrite': 'URL Rewrite',
  'header rewrite': 'Header Rewrite',
  'body rewrite': 'Body Rewrite',
  'map local': 'Map Local',
};

const _builtIns = {'DIRECT', 'REJECT', 'REJECT-DROP'};
const maxSurgeRuleSetBytes = 16 * 1024 * 1024;
const _maxLines = 100000;
const _maxLineLength = 65536;
const _reserved = {..._builtIns, 'GLOBAL', 'PASS', 'PASS-RULE', 'COMPATIBLE'};
final _control = RegExp(r'[\x00-\x08\x0b-\x1f\x7f]');
final _host = RegExp(r'^[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*\.?$');
final _domain = RegExp(r'^[a-zA-Z0-9*?_.-]+$');
final _decimal = RegExp(r'^[0-9]+$');
final _space = RegExp(r'\s');
final _uuid = RegExp(r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$');

bool _isComment(String line) =>
    line.startsWith('#') || line.startsWith(';') || line.startsWith('//');

String _content(_Line line, String raw) {
  if (line.number > _maxLines || raw.length > _maxLineLength) line.fail(.limit);
  final text = raw.trim();
  if (text.startsWith('#!') || text.startsWith('//!')) line.fail(.unsupported);
  if (_isComment(text)) return '';
  if (_control.hasMatch(raw)) line.fail();
  return text;
}

String surgeRuleSetUrl(String url) => const _Line(1, 'Ruleset').url(url);

/// Keep one line per source line so a Core validation error points at the same row.
Uint8List convertSurgeRuleSet(Uint8List bytes) {
  const first = _Line(1, 'Ruleset');
  if (bytes.length > maxSurgeRuleSetBytes) first.fail(.limit);
  final String content;
  try {
    content = utf8.decode(bytes);
  } on FormatException {
    first.fail();
  }
  final parser = _SurgeProfile();
  final result = StringBuffer();
  var empty = true;
  for (final (index, raw) in LineSplitter.split(content).indexed) {
    final line = _Line(index + 1, 'Ruleset');
    final text = _content(line, raw);
    if (text.isNotEmpty) {
      final fields = line.fields(text, nested: true);
      result.write(
        parser._rule(line, fields.map(line.value).toList(), inline: true),
      );
      empty = false;
    }
    result.writeln();
  }
  if (empty) first.fail(.emptyRuleSet);
  return utf8.encode(result.toString());
}

/// A different first content line leaves the document to the YAML importer.
Map<String, Object?>? tryParseSurgeProfile(String text) {
  final lines = LineSplitter.split(text);
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty || _isComment(line)) continue;
    if (!line.startsWith('[')) return null;
    if (text.length > 16 * 1024 * 1024) {
      throw const SurgeProfileException(1, 'Surge', .limit);
    }
    return _SurgeProfile().read(lines);
  }
  return null;
}

typedef _Definition = Map<String, Object?>;
typedef _Statement = ({_Line line, List<String> fields});

final class _Line {
  const _Line(this.number, this.section);

  final int number;
  final String section;

  Never fail([SurgeProfileIssue issue = .invalid]) =>
      throw SurgeProfileException(number, section, issue);

  int numberIn(
    String text,
    int low,
    int high, [
    SurgeProfileIssue issue = .invalid,
  ]) {
    final value = _decimal.hasMatch(text) ? int.tryParse(text) : null;
    if (value == null || value < low || value > high) fail(issue);
    return value;
  }

  bool flag(String text) => switch (text.toLowerCase()) {
    'true' => true,
    'false' => false,
    _ => fail(),
  };

  String host(String text) {
    if (text.length > 253 ||
        text.contains('%') ||
        (!_host.hasMatch(text) && InternetAddress.tryParse(text) == null)) {
      fail(.invalidHost);
    }
    return text;
  }

  String url(String text, {bool dns = false}) {
    final schemes = dns
        ? const {'https', 'h3', 'tls', 'quic', 'tcp'}
        : const {'https', 'http'};
    final uri = Uri.tryParse(text);
    if (text.length > 2048 ||
        _space.hasMatch(text) ||
        text.contains(r'\') ||
        uri == null ||
        !uri.hasAuthority ||
        !schemes.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasPort && (uri.port < 1 || uri.port > 65535) ||
        dns &&
            !const {'https', 'h3'}.contains(uri.scheme) &&
            (uri.path.isNotEmpty || uri.hasQuery)) {
      fail(.invalidUrl);
    }
    host(uri.host);
    return text;
  }

  String dnsServer(String value) {
    if (value == 'system') return 'system://';
    if (value.contains('://')) {
      return mitmDnsServer(url(value, dns: true)) ?? fail(.invalidUrl);
    }
    if (value.contains('%')) fail(.invalidHost);
    if (InternetAddress.tryParse(value) != null) return value;
    final split = value.lastIndexOf(':');
    if (split < 0) fail(.invalidHost);
    var address = value.substring(0, split);
    if (address.startsWith('[') && address.endsWith(']')) {
      address = address.substring(1, address.length - 1);
    }
    if (InternetAddress.tryParse(address) == null) fail(.invalidHost);
    numberIn(value.substring(split + 1), 1, 65535, .invalidPort);
    return value;
  }

  String value(String raw) {
    final text = raw.trim();
    if (text.isEmpty) fail();
    if (!text.startsWith('"') && !text.startsWith("'")) return text;
    final quote = text[0];
    if (text.length < 3 || !text.endsWith(quote)) fail();
    return text
        .substring(1, text.length - 1)
        .replaceAllMapped(RegExp(r'''\\(["'\\])'''), (match) => match[1]!);
  }

  (String, String) assignment(String text) {
    final equals = text.indexOf('=');
    if (equals <= 0) fail();
    return (
      value(text.substring(0, equals)),
      value(text.substring(equals + 1)),
    );
  }

  List<String> fields(String text, {bool nested = false}) {
    var depth = 0;
    final items = <String>[];
    var start = 0;
    var end = text.length;
    String? quote;
    for (var index = 0; index < text.length; index++) {
      final char = text[index];
      if (quote != null) {
        if (char == r'\') {
          index++;
        } else if (char == quote) {
          quote = null;
        }
      } else if (char == '"' || char == "'") {
        var previous = index - 1;
        while (previous >= start && text[previous].trim().isEmpty) {
          previous--;
        }
        if (previous < start ||
            text[previous] == '=' ||
            text[previous] == ',') {
          quote = char;
        } else if (char == '"') {
          fail();
        }
      } else if (nested && char == '(') {
        depth++;
      } else if (nested && char == ')') {
        if (--depth < 0) fail();
      } else if (char == ',' && depth == 0) {
        items.add(text.substring(start, index).trim());
        start = index + 1;
      } else if ((char == '#' || char == ';' || text.startsWith('//', index)) &&
          (index == 0 || text[index - 1].trim().isEmpty)) {
        if (text.startsWith('#!', index) || text.startsWith('//!', index)) {
          fail(.unsupported);
        }
        end = index;
        break;
      }
    }
    if (quote != null || depth != 0) fail();
    items.add(text.substring(start, end).trim());
    if (items.any((item) => item.isEmpty)) fail();
    return items;
  }

  Map<String, String> options(Iterable<String> fields) {
    final result = <String, String>{};
    for (final field in fields) {
      final (rawKey, argument) = assignment(field);
      final key = rawKey.toLowerCase();
      if (result.containsKey(key)) fail();
      result[key] = argument;
    }
    return result;
  }
}

final class _SurgeProfile {
  final _proxies = <String, _Definition>{};
  final _aliases = <String, String>{};
  final _groups = <String, _Statement>{};
  final _sources = <String, _Line>{};
  final _rules = <_Statement>[];
  final _inline = <String, List<String>>{};
  final _providers = <String, _Definition>{};
  final _remoteNames = <String, String>{};
  final _general = <String, _Statement>{};
  final _resolverPolicy = <String, String>{};

  Map<String, Object?> read(Iterable<String> lines) {
    var section = 'Surge';
    var ruleSet = '';
    _Line? lastRule;
    for (final (index, raw) in lines.indexed) {
      final line = _Line(index + 1, section);
      final text = _content(line, raw);
      if (text.isEmpty) continue;
      final fields = line.fields(
        text,
        nested: section == 'Rule' || section == 'Ruleset',
      );
      if (text.startsWith('[')) {
        if (fields.length != 1 || !fields.single.endsWith(']')) line.fail();
        final header = fields.single
            .substring(1, fields.single.length - 1)
            .trim();
        final key = header.toLowerCase();
        if (key.startsWith('ruleset ')) {
          section = 'Ruleset';
          ruleSet = header.substring('ruleset '.length).trim();
          if (ruleSet.isEmpty ||
              ruleSet.length > 64 ||
              ruleSet.contains(RegExp(r'[,/:*()]')) ||
              surgeBuiltInRuleSets.containsKey(ruleSet.toUpperCase()) ||
              _inline.containsKey(ruleSet)) {
            _Line(line.number, section).fail();
          }
          if (_inline.length >= 128) _Line(line.number, section).fail(.limit);
          _inline[ruleSet] = [];
        } else {
          section =
              _sections[key] ??
              _Line(
                line.number,
                _unsupportedSections[key] ?? 'Surge',
              ).fail(.unsupported);
        }
        if (section == 'Rule') lastRule = _Line(line.number, section);
        continue;
      }
      switch (section) {
        case 'Rule':
          if (_rules.isNotEmpty &&
              _rules.last.fields.first.toUpperCase() == 'FINAL') {
            _rules.last.line.fail();
          }
          lastRule = line;
          _rules.add((line: line, fields: fields.map(line.value).toList()));
        case 'Ruleset':
          _inline[ruleSet]!.add(
            _rule(line, fields.map(line.value).toList(), inline: true),
          );
        case 'Proxy' || 'Proxy Group' || 'General' || 'Host':
          _assignment(line, fields);
        default:
          line.fail();
      }
    }
    if (_rules.isEmpty || _rules.last.fields.first.toUpperCase() != 'FINAL') {
      (lastRule ?? _Line(lines.length, 'Rule')).fail();
    }
    final settings = _settings();
    final groups = _policies(settings);
    return {
      'proxies': _proxies.values.toList(),
      'proxy-groups': groups,
      'rules': [for (final (:line, :fields) in _rules) _rule(line, fields)],
      'rule-providers': _providers,
      if (settings.dns.isNotEmpty) 'dns': settings.dns,
    };
  }

  void _assignment(_Line line, List<String> fields) {
    final section = line.section;
    final (name, first) = line.assignment(fields.first);
    fields[0] = first;
    final statement = (line: line, fields: fields);
    switch (section) {
      case 'General':
        final key = name.toLowerCase();
        if (_general.containsKey(key)) line.fail();
        _general[key] = statement;
      case 'Host':
        if (!_domain.hasMatch(name) ||
            fields.length != 1 ||
            !first.startsWith('server:')) {
          line.fail(.unsupported);
        }
        if (_resolverPolicy.containsKey(name)) line.fail();
        _resolverPolicy[name] = line.dnsServer(first.substring(7).trim());
      default:
        if (name.length > (section == 'Proxy' ? 255 : 64) ||
            name != name.trim() ||
            name.contains(',') ||
            _reserved.contains(name.toUpperCase())) {
          line.fail();
        }
        if (_sources.containsKey(name)) line.fail(.duplicate);
        if (_sources.length >= 10000) line.fail(.limit);
        _sources[name] = line;
        if (section == 'Proxy Group') {
          _groups[name] = statement;
        } else if (fields.length == 1 &&
            _builtIns.contains(first.toUpperCase())) {
          _aliases[name] = first.toUpperCase();
        } else {
          _proxies[name] = _readProxy(line, name, fields);
        }
    }
  }

  ({_Definition dns, String? testUrl, int? timeout}) _settings() {
    final plain = <String>{};
    final encrypted = <String>{};
    final dns = <String, Object?>{};
    String? testUrl;
    int? timeout;
    for (final MapEntry(:key, value: (:line, :fields)) in _general.entries) {
      final values = fields.map(line.value).toList();
      String single() => values.length == 1 ? values.single : line.fail();
      switch (key) {
        case 'dns-server' || 'encrypted-dns-server':
          for (final value in values) {
            if (key == 'encrypted-dns-server' &&
                value == 'off' &&
                values.length == 1) {
              continue;
            }
            if (key == 'encrypted-dns-server' && !value.contains('://')) {
              line.fail(.invalidUrl);
            }
            final server = line.dnsServer(value);
            if (server == 'system://' || !server.contains('://')) {
              plain.add(server);
            } else {
              encrypted.add(server);
            }
          }
        case 'always-real-ip':
          if (!values.every(_domain.hasMatch)) line.fail(.invalidHost);
          dns['fake-ip-filter'] = values;
        case 'proxy-test-url':
          testUrl = line.url(single());
        case 'test-timeout':
          timeout = line.numberIn(single(), 1, 600) * 1000;
        default:
          line.fail(.unsupported);
      }
    }
    if (_resolverPolicy.isNotEmpty) dns['nameserver-policy'] = _resolverPolicy;
    if (encrypted.isNotEmpty) {
      dns['nameserver'] = encrypted.toList();
      dns['default-nameserver'] = plain.isEmpty
          ? ['system://']
          : plain.toList();
    } else if (plain.isNotEmpty) {
      dns['nameserver'] = plain.toList();
    } else if (_general.containsKey('encrypted-dns-server')) {
      // An explicit "off" must also override FlClash's encrypted DNS baseline.
      dns['nameserver'] = ['system://'];
    }
    return (dns: dns, testUrl: testUrl, timeout: timeout);
  }

  String _target(_Line line, String name) {
    final upper = name.toUpperCase();
    if (_builtIns.contains(upper)) return upper;
    if (!_sources.containsKey(name)) line.fail(.missingPolicy);
    return _aliases[name] ?? name;
  }

  List<_Definition> _policies(
    ({_Definition dns, String? testUrl, int? timeout}) settings,
  ) {
    final groups = <_Definition>[];
    final remaining = _proxies.keys.toSet();
    final graph = <String, List<String>>{};
    for (final MapEntry(key: name, value: proxy) in _proxies.entries) {
      if (proxy['dialer-proxy'] case final String dialer) {
        final target = _target(_sources[name]!, dialer);
        proxy['dialer-proxy'] = target;
        graph[name] = [target];
      }
    }
    for (final MapEntry(key: name, value: (:line, :fields))
        in _groups.entries) {
      final type = fields.first.toLowerCase();
      if (!const {
        'select',
        'url-test',
        'fallback',
        'load-balance',
      }.contains(type)) {
        line.fail(.unsupported);
      }
      final members = <String>[];
      final parameters = <String>[];
      for (final field in fields.skip(1)) {
        if (field.contains('=')) {
          parameters.add(field);
        } else {
          members.add(_target(line, line.value(field)));
        }
      }
      remaining.removeAll(members);
      graph[name] = members;
      final options = line.options(parameters);
      bool? flag(String key) => switch (options.remove(key)) {
        final text? => line.flag(text),
        null => null,
      };
      final all = flag('include-all-proxies');
      if (all == true && _proxies.isNotEmpty) {
        // One shared node keeps all-proxy groups linear in the profile size.
        graph[''] ??= _proxies.keys.toList();
        graph[name] = [...members, ''];
      } else if (members.isEmpty) {
        line.fail(.emptyGroup);
      }
      final group = <String, Object?>{
        'name': name,
        'type': type,
        if (members.isNotEmpty) 'proxies': members,
        'include-all-proxies': ?all,
        'hidden': ?flag('hidden'),
        if (options.remove('icon-url') case final icon?) 'icon': line.url(icon),
      };
      if (type != 'select') {
        group['interval'] = line.numberIn(
          options.remove('interval') ?? '600',
          1,
          2147483647,
        );
        if (settings.testUrl case final url?) group['url'] = url;
        if (settings.timeout case final timeout?) group['timeout'] = timeout;
      }
      if (type == 'url-test') {
        group['tolerance'] = line.numberIn(
          options.remove('tolerance') ?? '100',
          0,
          65535,
        );
      }
      if (type == 'load-balance') {
        if (flag('persistent') != true) line.fail(.unsupported);
        group['strategy'] = 'consistent-hashing';
      }
      if (options.isNotEmpty) line.fail(.unsupported);
      groups.add(group);
    }
    _validateGraph(graph);
    // Only proxies explicitly named by a group reach appProxiesPayload.
    if (remaining.isNotEmpty) {
      var label = 'Surge';
      for (var index = 2; _sources.containsKey(label); index++) {
        label = 'Surge $index';
      }
      groups.add({
        'name': label,
        'type': 'select',
        'hidden': true,
        'proxies': remaining.toList(),
      });
    }
    return groups;
  }

  void _validateGraph(Map<String, List<String>> graph) {
    final unresolved = <String, int>{};
    final parents = <String, List<String>>{};
    for (final MapEntry(key: name, value: targets) in graph.entries) {
      var count = 0;
      for (final target in targets) {
        if (graph.containsKey(target)) {
          parents.putIfAbsent(target, () => []).add(name);
          count++;
        }
      }
      unresolved[name] = count;
    }
    final ready = [
      for (final MapEntry(:key, :value) in unresolved.entries)
        if (value == 0) key,
    ];
    while (ready.isNotEmpty) {
      final item = ready.removeLast();
      unresolved.remove(item);
      for (final parent in parents[item] ?? const <String>[]) {
        final count = unresolved[parent]! - 1;
        unresolved[parent] = count;
        if (count == 0) ready.add(parent);
      }
    }
    if (unresolved.isEmpty) return;
    final seen = <String>{};
    var next = unresolved.keys.first;
    while (seen.add(next)) {
      next = graph[next]!.firstWhere(unresolved.containsKey);
    }
    final loop = seen
        .skipWhile((name) => name != next)
        .where((name) => name.isNotEmpty)
        .map((name) => _sources[name]!)
        .toList();
    final first = loop.first;
    throw SurgeProfileException(
      first.number,
      first.section,
      .loop,
      cycle: [for (final line in loop) line.number],
    );
  }

  String _provider(_Line line, String reference) {
    final builtin = reference.toUpperCase();
    final payload = surgeBuiltInRuleSets[builtin] ?? _inline[reference];
    if (payload != null) {
      if (payload.isEmpty) line.fail();
      final name = surgeBuiltInRuleSets.containsKey(builtin)
          ? builtin
          : reference;
      _providers[name] = {'type': 'inline', 'payload': payload};
      return name;
    }
    final url = line.url(reference);
    return _remoteNames.putIfAbsent(url, () {
      if (_remoteNames.length >= 128) line.fail(.limit);
      var name = 'Surge ${_remoteNames.length + 1}';
      while (_inline.containsKey(name)) {
        name += '-';
      }
      _providers[name] = {'type': 'http', 'url': url};
      return name;
    });
  }

  String _rule(
    _Line line,
    List<String> parts, {
    bool inline = false,
    int depth = 0,
  }) {
    final type = parts.first.toUpperCase();
    final hasTarget = !inline && depth == 0;
    if (type == 'FINAL') {
      if (!hasTarget || parts.length != 2) line.fail();
      return 'MATCH,${_target(line, parts[1])}';
    }
    final count = hasTarget ? 3 : 2;
    if (parts.length != count && parts.length != count + 1) line.fail();
    final noResolve = parts.length > count;
    if (noResolve &&
        (parts.last.toLowerCase() != 'no-resolve' ||
            !const {
              'IP-CIDR',
              'IP-CIDR6',
              'IP-ASN',
              'GEOIP',
              'RULE-SET',
            }.contains(type))) {
      line.fail(.unsupported);
    }
    var value = parts[1];
    if (!const {'AND', 'OR', 'NOT'}.contains(type) &&
        (value.contains(',') || depth > 0 && value.contains(RegExp(r'[()]')))) {
      line.fail();
    }
    var action = type;
    switch (type) {
      case 'AND' || 'OR' || 'NOT':
        if (depth >= 10) line.fail(.limit);
        String inner(String item) {
          if (!item.startsWith('(') || !item.endsWith(')')) line.fail();
          return item.substring(1, item.length - 1);
        }
        final operands = line.fields(inner(value), nested: true);
        if (operands.length > 128) line.fail(.limit);
        if (type == 'NOT' && operands.length != 1) line.fail();
        final children = <String>[];
        for (final operand in operands) {
          final fields = line.fields(inner(operand), nested: true);
          final child = _rule(
            line,
            fields.map(line.value).toList(),
            inline: inline,
            depth: depth + 1,
          );
          children.add('($child)');
        }
        value = '(${children.join(',')})';
      case 'DOMAIN' || 'DOMAIN-SUFFIX' || 'DOMAIN-KEYWORD' || 'DOMAIN-WILDCARD':
        if (!_domain.hasMatch(value)) line.fail(.invalidHost);
      case 'IP-CIDR' || 'IP-CIDR6':
        if (!isCidr(value) || (type == 'IP-CIDR6') != value.contains(':')) {
          line.fail(.invalidCidr);
        }
      case 'SRC-IP':
        action = 'SRC-IP-CIDR';
        value = mitmRoute(value) ?? line.fail(.invalidCidr);
      case 'DEST-PORT' || 'SRC-PORT' || 'IN-PORT':
        if (type == 'DEST-PORT') action = 'DST-PORT';
        value = surgePortRange(value) ?? value;
        final ports = value.split('-');
        if (ports.length > 2) line.fail(.invalidPort);
        final start = line.numberIn(ports.first, 0, 65535, .invalidPort);
        line.numberIn(ports.last, start, 65535, .invalidPort);
      case 'PROTOCOL':
        action = 'NETWORK';
        value = value.toUpperCase();
        if (value != 'TCP' && value != 'UDP') line.fail(.unsupportedRule);
      case 'PROCESS-NAME':
        if (value.startsWith('/')) action = 'PROCESS-PATH';
      case 'IP-ASN':
        line.numberIn(value, 1, 4294967295);
      case 'GEOIP':
        if (!RegExp(r'^[a-zA-Z]{2}$').hasMatch(value)) line.fail();
      case 'RULE-SET' when !inline:
        value = _provider(line, value);
      default:
        line.fail(.unsupportedRule);
    }
    return [
      action,
      value,
      if (hasTarget) _target(line, parts[2]),
      if (noResolve) 'no-resolve',
    ].join(',');
  }
}

const _ciphers = {
  'aes-128-gcm',
  'aes-192-gcm',
  'aes-256-gcm',
  'chacha20-ietf-poly1305',
  'xchacha20-ietf-poly1305',
  'aes-128-ctr',
  'aes-192-ctr',
  'aes-256-ctr',
  'aes-128-cfb',
  'aes-192-cfb',
  'aes-256-cfb',
  'rc4-md5',
  'chacha20-ietf',
  'chacha20',
  'none',
};

_Definition _readProxy(_Line line, String name, List<String> fields) {
  final protocol = fields.first.toLowerCase();
  final type = switch (protocol) {
    'https' || 'http' => 'http',
    'socks5-tls' || 'socks5' => 'socks5',
    'ss' || 'trojan' || 'vmess' || 'vless' || 'hysteria2' => protocol,
    _ => line.fail(.unsupported),
  };
  if (fields.length < 3) line.fail();
  final proxy = <String, Object?>{
    'name': name,
    'type': type,
    'server': line.host(line.value(fields[1])),
    'port': line.numberIn(line.value(fields[2]), 1, 65535, .invalidPort),
  };
  final positional =
      (type == 'http' || type == 'socks5') &&
      fields.length > 3 &&
      !fields[3].contains('=');
  if (positional && fields.length < 5) line.fail();
  final options = line.options(fields.skip(positional ? 5 : 3));
  String take(String key) => options.remove(key) ?? line.fail();
  var tls = protocol == 'https' || protocol == 'socks5-tls';
  if (tls) proxy['tls'] = true;
  switch (type) {
    case 'http' || 'socks5':
      if (positional) {
        proxy['username'] = line.value(fields[3]);
        proxy['password'] = line.value(fields[4]);
      } else if (options.containsKey('username') ||
          options.containsKey('password')) {
        proxy['username'] = take('username');
        proxy['password'] = take('password');
      }
    case 'ss':
      final cipher = take('encrypt-method').toLowerCase();
      if (!_ciphers.contains(cipher)) line.fail(.unsupported);
      proxy['cipher'] = cipher;
      proxy['password'] = cipher == 'none'
          ? options.remove('password') ?? ''
          : take('password');
    case 'trojan' || 'hysteria2':
      tls = true;
      proxy['password'] = take('password');
      if (type == 'hysteria2' && options.containsKey('download-bandwidth')) {
        final bandwidth = take('download-bandwidth');
        proxy['down'] = line.numberIn(bandwidth, 1, 1000000).toString();
      }
    case 'vmess' || 'vless':
      final user = take('username');
      if (!_uuid.hasMatch(user)) line.fail();
      proxy['uuid'] = user;
      tls = line.flag(options.remove('tls') ?? 'false');
      proxy['tls'] = tls;
      if (type == 'vmess') {
        if (!line.flag(options.remove('vmess-aead') ?? 'false')) {
          line.fail(.unsupported);
        }
        final cipher = options.remove('encrypt-method') ?? 'aes-128-gcm';
        if (!const {'aes-128-gcm', 'chacha20-ietf-poly1305'}.contains(cipher)) {
          line.fail(.unsupported);
        }
        proxy['alterId'] = 0;
        proxy['cipher'] = cipher;
      }
  }
  if (type == 'socks5' || type == 'ss') {
    if (options.remove('udp-relay') case final udp?) {
      proxy['udp'] = line.flag(udp);
    }
  }
  if (type == 'vmess' || type == 'vless' || type == 'trojan') {
    proxy['udp'] = true;
    if (line.flag(options.remove('ws') ?? 'false')) {
      final path = options.remove('ws-path') ?? '/';
      if (!path.startsWith('/')) line.fail();
      final headers = <String, String>{};
      if (options.remove('ws-headers') case final raw?) {
        for (final pair in raw.split('|')) {
          final split = pair.indexOf(':');
          if (split <= 0 || split == pair.length - 1) line.fail();
          final key = pair.substring(0, split).trim();
          if (!RegExp(r'^[A-Za-z0-9-]+$').hasMatch(key) ||
              headers.containsKey(key)) {
            line.fail();
          }
          headers[key] = pair.substring(split + 1).trim();
        }
      }
      proxy['network'] = 'ws';
      proxy['ws-opts'] = {
        'path': path,
        if (headers.isNotEmpty) 'headers': headers,
      };
    }
  }
  if (tls) {
    if (type != 'socks5' && options.containsKey('sni')) {
      final sni = take('sni');
      final key = type == 'vmess' || type == 'vless' ? 'servername' : 'sni';
      proxy[key] = line.host(sni);
    }
    if (options.remove('skip-cert-verify') case final skip?) {
      proxy['skip-cert-verify'] = line.flag(skip);
    }
  }
  if (options.remove('tfo') case final tfo?) proxy['tfo'] = line.flag(tfo);
  if (options.remove('underlying-proxy') case final target?) {
    proxy['dialer-proxy'] = target;
  }
  if (options.isNotEmpty) line.fail(.unsupported);
  return proxy;
}
