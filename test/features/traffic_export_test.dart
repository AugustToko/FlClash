import 'dart:convert';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connection/traffic_export.dart';
import 'package:fl_clash/features/connection/traffic_ranking.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/traffic_history.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a snapshot exports only the selected aggregate and counts', () async {
    final time = DateTime.utc(2028, 3, 1);
    final snapshot = TrafficSnapshot.capture([
      TrackerInfo(
        id: 'private-id',
        start: time,
        metadata: const Metadata(
          host: 'hidden.test',
          sourceIP: '2001:db8::1',
          sourcePort: '54321',
          processPath: '/private/program',
        ),
        chains: const ['private-node'],
        rule: 'MATCH',
        rulePayload: 'private-rule',
        upload: 7,
        download: 5,
      ),
    ]);
    const by = TrafficDimension.sourceIP;
    const metric = TrafficMetric.connections;
    final export = TrafficExport(
      capturedAt: time,
      dimension: by,
      order: metric,
      filters: const {},
      filteredLog: true,
      totals: snapshot,
      groups: snapshot
          .rank(by, metric)
          .map((g) => (key: g.key, totals: g.sample)),
    );
    expect(
      export.fileName,
      'traffic-snapshot-sourceIP-${time.millisecondsSinceEpoch}.json',
    );
    final text = utf8.decode(await export.encode());
    expect(text, isNot(contains('private')));
    expect(text, isNot(contains('hidden.test')));
    expect(text, isNot(contains('54321')));
    final json = jsonDecode(text) as Map;
    expect(json['scope'], 'snapshot');
    expect(json['connectionLimit'], TrafficSnapshot.limit);
    expect(json['filteredLog'], isTrue);
    expect(json['dimension'], 'sourceIP');
    expect(json['order'], 'connections');
    expect(json['totals'], {
      'uploadBytes': 7,
      'downloadBytes': 5,
      'totalBytes': 12,
      'connections': 1,
    });
    expect(json['groups'], [
      {'key': '2001:db8::1', 'kind': 'value', ...json['totals'] as Map},
    ]);
  });

  test(
    'history freezes the calendar, filters, units and bucket kinds',
    () async {
      const totals = TrafficTotals(upload: 12345, download: 67890);
      final filters = {TrafficDimension.policy: 'O\'Hare "日"\nWork'};
      final export = TrafficExport(
        capturedAt: DateTime(2028, 3, 2),
        dimension: TrafficDimension.host,
        order: TrafficMetric.upload,
        period: TrafficPeriod.lastMonth,
        filters: filters,
        totals: totals,
        groups: const [
          (key: 'other', totals: TrafficTotals(upload: 12345, download: 0)),
          (key: '', totals: TrafficTotals(upload: 0, download: 67889)),
          (key: null, totals: TrafficTotals(upload: 0, download: 1)),
        ],
      );
      filters.clear();
      final data = jsonDecode(utf8.decode(await export.encode())) as Map;
      expect(data['scope'], 'history');
      expect(data['period'], 'lastMonth');
      expect(data['localStartDate'], '2028-02-01');
      expect(data['localEndDate'], '2028-02-29');
      expect(data['filters'], {'policy': 'O\'Hare "日"\nWork'});
      expect(data['totals'], {
        'uploadBytes': 12345,
        'downloadBytes': 67890,
        'totalBytes': 80235,
      });
      final groups = (data['groups'] as List).cast<Map>();
      expect(groups.map((g) => g['kind']), ['value', 'unknown', 'other']);
      expect(groups.map((g) => g['key']), ['other', '', null]);
      expect(groups.every((g) => !g.containsKey('connections')), isTrue);
    },
  );
}
