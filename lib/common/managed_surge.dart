import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/enum/enum.dart' show SurgeRuleSetType;
import 'package:fl_clash/models/clash_config.dart';

import 'surge_profile.dart';
import 'yaml.dart';
import 'yaml_writer.dart';

const _cachePrefix = '# flclash-surge ';
const _maxSnapshotBytes = 48 * 1024 * 1024;

final class ManagedSurgeSet {
  const ManagedSurgeSet({
    required this.name,
    this.entries,
    this.url,
    this.domainSet = false,
    this.cacheKey,
    this.updated,
  });

  final String name;
  final String? url;
  final bool domainSet;
  final Uint8List? entries;
  final String? cacheKey;
  final int? updated;
}

typedef ManagedSurgeDraft = ({
  String body,
  Duration interval,
  List<Map<String, dynamic>> proxies,
  List<ManagedSurgeSet> sets,
});

typedef _CachedSet = ({int updated, Uint8List entries, bool domainSet});

String _inlineDomain(String entry) {
  const exact = 'DOMAIN,';
  const suffix = 'DOMAIN-SUFFIX,';
  if (entry.startsWith(exact)) return entry.substring(exact.length);
  if (entry.startsWith(suffix)) return '+.${entry.substring(suffix.length)}';
  throw const SurgeProfileException(1, 'DOMAIN-SET', .unsupportedRule);
}

// Only a digest and fetch time travel with the converted file. Saving them
// separately could leave a refreshed timestamp next to an older rule set.
Map<String, _CachedSet> _readCache(String path) {
  final file = File(path);
  if (!file.existsSync() || file.lengthSync() > _maxSnapshotBytes) return {};
  try {
    return _decodeCache(utf8.decode(file.readAsBytesSync()));
  } on FileSystemException {
    rethrow;
  } catch (_) {
    return {};
  }
}

Map<String, _CachedSet> _decodeCache(String text) {
  final first = LineSplitter.split(text).firstOrNull;
  if (first == null ||
      !first.startsWith(_cachePrefix) ||
      first.length > 65536) {
    return {};
  }
  final metadata = jsonDecode(first.substring(_cachePrefix.length)) as Map;
  if (metadata.length > 128) return {};
  final tree = loadPlainYaml(text) as Map;
  final providers = tree['rule-providers'] as Map;
  final cache = <String, _CachedSet>{};
  final labels = <String>{};
  var remaining = maxSurgeRuleSetBytes;
  for (final entry in metadata.entries) {
    if (entry.value case [final String label, final int updated]) {
      if (!labels.add(label)) return {};
      if (providers[label] case {
        'type': 'inline',
        'behavior': final String behavior,
        'payload': final List payload,
      }) {
        if (behavior != 'classical' && behavior != 'domain') return {};
        final domainSet = behavior == 'domain';
        final values = payload.cast<String>();
        final entries = domainSet
            ? convertSurgeDomainSet(
                utf8.encode(
                  values
                      .map(
                        (value) =>
                            value.startsWith('+.') ? value.substring(1) : value,
                      )
                      .join('\n'),
                ),
              )
            : utf8.encode(values.join('\n'));
        remaining -= entries.length;
        if (remaining < 0 || entries.isEmpty) return {};
        cache[entry.key as String] = (
          updated: updated,
          entries: entries,
          domainSet: domainSet,
        );
      }
    }
  }
  return cache;
}

ManagedSurgeDraft prepareManagedSurge(
  ({Uint8List bytes, String source, String? cachePath, int now}) input,
) {
  final (:config, :interval) = readManagedSurgeProfile(
    input.bytes,
    input.source,
  );
  if (config['dns'] case final Map<String, Object?> dns) {
    if (dns['nameserver-policy'] case final Map<String, String> policies) {
      dns['nameserver-policy'] = {
        for (final entry in policies.entries)
          entry.key: entry.value.split(', '),
      };
    }
    config['dns'] = {
      ...baselineDns.overrideJson(baselineDnsOverrideKeys),
      ...dns,
    };
  }
  final providers =
      config.remove('rule-providers') as Map<String, Map<String, Object?>>;
  final sets = <ManagedSurgeSet>[];
  Map<String, _CachedSet>? cache;
  for (final MapEntry(key: name, value: provider) in providers.entries) {
    if (provider['payload'] case final List<String> payload) {
      sets.add(
        ManagedSurgeSet(name: name, entries: utf8.encode(payload.join('\n'))),
      );
      continue;
    }
    final url = provider['url'] as String;
    final type = provider['surge-type'] as String;
    final domainSet = type == SurgeRuleSetType.domainSet.name;
    final cadence = provider['update-interval'] as int;
    final key = sha256.convert(utf8.encode('$type@$url')).toString();
    _CachedSet? reuse;
    if (input.cachePath case final path? when cadence != 0) {
      cache ??= _readCache(path);
      final previous = cache[key];
      if (previous != null &&
          previous.domainSet == domainSet &&
          previous.updated > 0 &&
          previous.updated <= input.now &&
          (cadence < 0 || input.now - previous.updated < cadence * 1000)) {
        reuse = previous;
      }
    }
    sets.add(
      ManagedSurgeSet(
        name: name,
        url: url,
        domainSet: domainSet,
        entries: reuse?.entries,
        cacheKey: key,
        updated: reuse?.updated ?? input.now,
      ),
    );
  }
  return (
    interval: interval,
    body: writeYaml(config),
    proxies: config['proxies'] as List<Map<String, dynamic>>,
    sets: sets,
  );
}

Uint8List encodeManagedSurge(
  ({String body, List<ManagedSurgeSet> sets, Map<String, Uint8List> downloads})
  input,
) {
  final metadata = <String, List<Object>>{};
  final providers = <String, Object?>{};
  for (final set in input.sets) {
    final bytes = set.entries ?? input.downloads[set.name]!;
    final payload = LineSplitter.split(
      utf8.decode(bytes),
    ).where((line) => line.isNotEmpty).toList();
    if (payload.isEmpty) {
      throw const SurgeProfileException(1, 'Ruleset', .emptyRuleSet);
    }
    providers[set.name] = {
      'type': 'inline',
      'behavior': set.domainSet ? 'domain' : 'classical',
      'payload': set.domainSet ? payload.map(_inlineDomain).toList() : payload,
    };
    if (set.cacheKey case final key?) {
      metadata[key] = [set.name, set.updated!];
    }
  }
  final out = StringBuffer();
  if (metadata.isNotEmpty) out.writeln('$_cachePrefix${jsonEncode(metadata)}');
  out.write(input.body);
  if (providers.isNotEmpty) out.write(writeYaml({'rule-providers': providers}));
  final bytes = utf8.encode(out.toString());
  if (bytes.length > _maxSnapshotBytes) {
    throw const SurgeProfileException(1, 'Surge', .limit);
  }
  return bytes;
}
