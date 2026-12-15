import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connection/traffic_ranking.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

TrackerInfo _row(
  String id, {
  String host = '',
  String address = '',
  String sourceIP = '',
  String sourcePort = '',
  String process = '',
  String forced = '',
  String? target,
  List<String> chains = const [],
  int upload = 0,
  int download = 0,
}) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026),
  metadata: Metadata(
    host: host,
    destinationIP: address,
    sourceIP: sourceIP,
    sourcePort: sourcePort,
    process: process,
    specialProxy: forced,
  ),
  chains: chains,
  rule: 'Domain',
  rulePayload: host,
  upload: upload,
  download: download,
  ruleMatch: target == null
      ? null
      : (
          index: 0,
          table: '',
          type: 'Domain',
          payload: host,
          target: target,
          profileLine: null,
          profileId: null,
          entry: null,
        ),
);

void main() {
  test('source groups use the reported address alone, including IPv6', () {
    final sample = TrafficSnapshot.capture([
      _row('a', sourceIP: '192.0.2.1', sourcePort: '8080', download: 4),
      _row('b', sourceIP: '192.0.2.1', sourcePort: '443', upload: 5),
      _row('c', sourceIP: '2001:db8::2', download: 10),
      _row('d', address: '192.0.2.1', process: 'browser', upload: 1),
      _row('e', sourceIP: '::', download: 2),
      _row('f', sourceIP: '0.0.0.0', download: 3),
    ]);
    final ranked = sample.rank(TrafficDimension.sourceIP, TrafficMetric.total);
    expect(ranked.map((g) => g.key), ['2001:db8::2', '192.0.2.1', '']);
    expect(ranked.map((g) => g.sample.total), [10, 9, 6]);
    expect(ranked.map((g) => g.sample.connections), [1, 2, 3]);
  });

  test(
    'each ID contributes only its latest cumulative counters and metadata',
    () {
      final first = _row('a', host: 'old.test', upload: 50, download: 90);
      final other = _row('b', host: 'new.test', upload: 5, download: 10);
      final latest = _row('a', host: 'NEW.test', upload: 80, download: 120);
      final rows = [first, other, latest];
      final sample = TrafficSnapshot.capture(rows);
      final group = sample
          .rank(TrafficDimension.host, TrafficMetric.total)
          .single;

      expect(group.key, 'new.test');
      expect(group.sample.requests, [latest, other]);
      expect(group.sample.upload, 85);
      expect(group.sample.download, 130);
      expect(group.sample.total, 215);
      expect(() => group.sample.requests.clear(), throwsUnsupportedError);
      expect(
        TrafficSnapshot.capture(
          rows,
          matches: (row) => row.metadata.host == 'old.test',
        ).requests,
        isEmpty,
      );
    },
  );

  test('a saved snapshot and its drilldown survive updates and eviction', () {
    var log = ConnectionLog(1)
        .open([_row('opened', download: 35), _row('closed', download: 65)])
        .close(['closed'], DateTime.utc(2026, 1, 2));
    final before = TrafficSnapshot.capture(log.list);
    log = log.updateTraffic({'opened': (upload: 9, download: 70)}).close([
      'opened',
    ], DateTime.utc(2026, 1, 3));

    expect(before.total, 100);
    expect(before.requests.first.id, 'closed');
    expect(before.requests.last.isActive, isTrue);
    expect(
      before
          .rank(TrafficDimension.process, TrafficMetric.upload)
          .single
          .sample
          .total,
      100,
    );
    final after = TrafficSnapshot.capture(log.list);
    expect(after.total, 79);
    expect(after.requests.single.isActive, isFalse);
  });

  test(
    'host, policy and process partition all traffic, including unknowns',
    () {
      final sample = TrafficSnapshot.capture([
        _row(
          'a',
          host: 'home.test',
          process: 'Browser',
          target: 'Work',
          chains: ['Leaf', 'Other'],
          upload: 16,
        ),
        _row(
          'b',
          address: '2001:db8::2',
          forced: 'Forced',
          chains: ['Leaf'],
          download: 8,
        ),
        _row(
          'c',
          host: 'cdn.test',
          process: 'Browser',
          chains: ['Leaf', 'Outer'],
          upload: 4,
        ),
        _row('d', download: 2),
      ]);

      Map<String, int> groups(TrafficDimension by) => {
        for (final group in sample.rank(by, TrafficMetric.total))
          group.key: group.sample.total,
      };
      expect(groups(TrafficDimension.host), {
        'home.test': 16,
        '2001:db8::2': 8,
        'cdn.test': 4,
        '': 2,
      });
      expect(groups(TrafficDimension.policy), {
        'Work': 16,
        'Forced': 8,
        'Outer': 4,
        '': 2,
      });
      expect(groups(TrafficDimension.process), {'Browser': 20, '': 10});

      for (final by in TrafficDimension.values) {
        for (final metric in TrafficMetric.values) {
          final ranked = sample.rank(by, metric);
          expect(
            ranked
                .expand((group) => group.sample.requests)
                .map((row) => row.id),
            unorderedEquals(['a', 'b', 'c', 'd']),
          );
          expect(
            ranked.fold<double>(
              0,
              (sum, group) => sum + group.sample.shareOf(sample, metric),
            ),
            closeTo(1, 1e-12),
          );
        }
      }
    },
  );

  test('ranking is descending with stable key order and zero-safe shares', () {
    final sample = TrafficSnapshot.capture([
      _row('a', host: 'a.test', upload: 15),
      _row('b', host: 'b.test', download: 17),
      _row('c', host: 'c.test', upload: 12, download: 5),
      _row('d', host: 'a.test'),
    ]);
    List<String> order(TrafficMetric metric) => [
      for (final group in sample.rank(TrafficDimension.host, metric)) group.key,
    ];
    expect(order(TrafficMetric.total), ['b.test', 'c.test', 'a.test']);
    expect(order(TrafficMetric.download), ['b.test', 'c.test', 'a.test']);
    expect(order(TrafficMetric.upload), ['a.test', 'c.test', 'b.test']);
    expect(order(TrafficMetric.connections), ['a.test', 'b.test', 'c.test']);
    final empty = TrafficSnapshot.capture([]);
    final zero = TrafficSnapshot.capture([_row('z')]);
    expect(empty.rank(TrafficDimension.policy, TrafficMetric.total), isEmpty);
    expect(zero.shareOf(zero, TrafficMetric.total), 0);
    expect(zero.shareOf(zero, TrafficMetric.connections), 1);
  });

  test('the window applies to matching IDs and stops once it is full', () {
    const length = 20000;
    final rows = [
      for (var n = 0; n < length; n++)
        _row('$n', host: n.isEven ? 'keep.test' : 'drop.test', download: n),
    ];
    var checked = 0;
    final sample = TrafficSnapshot.capture(
      rows,
      matches: (row) {
        checked++;
        return row.metadata.host == 'keep.test';
      },
    );
    expect(checked, TrafficSnapshot.limit * 2);
    expect(sample.requests, hasLength(TrafficSnapshot.limit));
    expect(sample.requests.first.id, '${length - 2}');
    expect(sample.requests.last.id, '${length - 2 * TrafficSnapshot.limit}');
    expect(
      sample.total,
      TrafficSnapshot.limit * (length - TrafficSnapshot.limit - 1),
    );
  });
}
