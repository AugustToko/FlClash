import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/models/traffic_history.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

extension _MetricFormat on TrafficMetric {
  String format(TrafficTotals sample) => this == TrafficMetric.connections
      ? sample.connections!.toString()
      : valueOf(sample).traffic.show;
}

IconButtonData trafficOrderAction(
  AppLocalizations l, {
  required TrafficMetric order,
  required bool includeConnections,
  required ValueChanged<TrafficMetric> onChanged,
}) => IconButtonData(
  glyph: AppGlyphs.sort,
  tooltip: l.sort,
  onPressed: null,
  menuItems: () => [
    for (final metric in TrafficMetric.values)
      if (includeConnections || metric != TrafficMetric.connections)
        PopupMenuItem(
          label: metric.label,
          checked: order == metric,
          onPressed: () => onChanged(metric),
        ),
  ],
);

class TrafficSummary extends StatelessWidget {
  const TrafficSummary({
    super.key,
    required this.sample,
    required this.capturedAt,
    this.scope,
    required this.metric,
  });

  final TrafficTotals sample;
  final DateTime capturedAt;
  final String? scope;
  final TrafficMetric metric;

  @override
  Widget build(BuildContext context) {
    final styles = RecordTextStyles.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        RecordListItem(
          header: RecordHeader(
            trailing: RecordTimestamp(capturedAt.showFull),
            children: [Text(metric.label)],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(
                metric.format(sample),
                style: AppTextStyle.title2
                    .of(context, emphasized: true)
                    .toTabular,
              ),
              _Breakdown(sample: sample, metric: metric),
            ],
          ),
        ),
        if (scope case final text?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(text, style: styles.secondary),
          ),
      ],
    );
  }
}

class TrafficRankRow extends StatelessWidget {
  const TrafficRankRow({
    super.key,
    required this.label,
    required this.sample,
    required this.parent,
    required this.metric,
    required this.onTap,
  });

  final String label;
  final TrafficTotals sample;
  final TrafficTotals parent;
  final TrafficMetric metric;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final styles = RecordTextStyles.of(context);
    final share = sample.shareOf(parent, metric);
    final percent = share > 0 && share < 0.001
        ? '<0.1%'
        : '${(share * 100).fixed(decimals: 1)}%';
    return RecordListItem(
      onTap: onTap,
      header: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(
              label,
              style: styles.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(metric.format(sample), style: styles.title.toTabular),
          if (onTap != null)
            GlyphIcon(
              Glyphs.chevronForward,
              size: 16,
              color: styles.secondary.color,
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Builder(
            builder: (context) => LinearProgressIndicator(
              value: share,
              backgroundColor: context.raisedSurfaceLevel.colorOf(
                context.colorScheme,
              ),
            ),
          ),
          _Breakdown(sample: sample, metric: metric, percent: percent),
        ],
      ),
    );
  }
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.sample, required this.metric, this.percent});

  final TrafficTotals sample;
  final TrafficMetric metric;
  final String? percent;

  @override
  Widget build(BuildContext context) {
    return RecordHeader(
      trailing: percent == null ? null : Text(percent!),
      children: [
        for (final other in TrafficMetric.values)
          if (other != metric &&
              (other != TrafficMetric.connections ||
                  sample.connections != null))
            Text('${other.label} ${other.format(sample)}'),
      ],
    );
  }
}
