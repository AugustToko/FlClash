import 'dart:convert';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/traffic_history.dart';
import 'package:flutter/foundation.dart';

import 'traffic_ranking.dart';

final class TrafficExport {
  TrafficExport({
    required DateTime capturedAt,
    required TrafficDimension dimension,
    required TrafficMetric order,
    required Map<TrafficDimension, String> filters,
    required TrafficTotals totals,
    required Iterable<TrafficBreakdown> groups,
    TrafficPeriod? period,
    bool filteredLog = false,
  }) : fileName =
           'traffic-${period?.name ?? 'snapshot'}-${dimension.name}-'
           '${capturedAt.millisecondsSinceEpoch}.json',
       _data = {
         'version': 1,
         'capturedAt': capturedAt.toUtc().toIso8601String(),
         'scope': period == null ? 'snapshot' : 'history',
         if (period == null) ...{
           'connectionLimit': TrafficSnapshot.limit,
           'filteredLog': filteredLog,
         } else ...{
           'period': period.name,
           'localStartDate': _date(period.range(capturedAt).start),
           'localEndDate': _date(period.range(capturedAt).end),
           'groupLimit': historyGroupLimit,
         },
         'dimension': dimension.name,
         'order': order.name,
         'filters': {
           for (final MapEntry(:key, :value) in filters.entries)
             key.name: value,
         },
         'totals': _counts(totals),
         'groups': [
           for (final group in groups)
             {
               'key': group.key,
               'kind': switch (group.key) {
                 null => 'other',
                 '' => 'unknown',
                 _ => 'value',
               },
               ..._counts(group.totals),
             },
         ],
       };

  final String fileName;
  final Map<String, Object?> _data;

  static String _date(int day) {
    final digits = day.toString().padLeft(8, '0');
    return '${digits.substring(0, 4)}-${digits.substring(4, 6)}-${digits.substring(6)}';
  }

  static Map<String, int> _counts(TrafficTotals totals) => {
    'uploadBytes': totals.upload,
    'downloadBytes': totals.download,
    'totalBytes': totals.total,
    'connections': ?totals.connections,
  };

  Future<Uint8List> encode() => compute(_encode, _data);

  static Uint8List _encode(Map<String, Object?> data) =>
      utf8.encode(const JsonEncoder.withIndent('  ').convert(data));
}
