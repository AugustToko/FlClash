import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connection/connection_filters.dart';
import 'package:fl_clash/features/connection/traffic_ranking.dart';
import 'package:fl_clash/features/connection/tracker_info_item.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

extension _MetricFormat on TrafficMetric {
  String format(TrafficSnapshot sample) => this == TrafficMetric.connections
      ? sample.requests.length.toString()
      : valueOf(sample).traffic.show;
}

class TrafficRankingView extends ConsumerStatefulWidget {
  const TrafficRankingView({
    super.key,
    this.matches,
    this.emptyStatus = ConnectionStatus.all,
  }) : _group = null,
       _dimensions = TrafficDimension.values,
       _order = TrafficMetric.total,
       _capturedAt = null;

  const TrafficRankingView._detail(
    this._group,
    this._dimensions,
    this._order,
    this._capturedAt,
  ) : matches = null,
      emptyStatus = null;

  final bool Function(TrackerInfo)? matches;
  final ConnectionStatus? emptyStatus;
  final TrafficGroup? _group;
  final List<TrafficDimension> _dimensions;
  final TrafficMetric _order;
  final DateTime? _capturedAt;

  @override
  ConsumerState<TrafficRankingView> createState() => _TrafficRankingViewState();
}

class _TrafficRankingViewState extends ConsumerState<TrafficRankingView>
    with ArrivalCacheExtentMixin<TrafficRankingView> {
  late final ScrollController _scroll;
  late TrafficSnapshot _sample;
  late DateTime _capturedAt;
  late TrafficMetric _order = widget._order;
  late TrafficDimension? _by = widget._group == null
      ? TrafficDimension.host
      : null;
  List<TrafficGroup> _groups = const [];

  @override
  void initState() {
    super.initState();
    _scroll = sheetScrollController(context);
    _read();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _read() {
    _sample =
        widget._group?.sample ??
        TrafficSnapshot.capture(
          ref.read(requestsProvider).list,
          matches: widget.matches,
        );
    _capturedAt = widget._capturedAt ?? DateTime.now();
    _rank();
  }

  void _rank() {
    final dimension = _by;
    _groups = dimension == null ? const [] : _sample.rank(dimension, _order);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _open(TrafficGroup group) {
    pushNestedPage<void>(
      context,
      TrafficRankingView._detail(
        group,
        [
          for (final dimension in widget._dimensions)
            if (dimension != _by) dimension,
        ],
        _order,
        _capturedAt,
      ),
    );
  }

  Widget _switcher(AppLocalizations l) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: context.listInsets.margin,
      vertical: 4,
    ),
    child: ConnectedButtonBar<TrafficDimension?>(
      value: _by,
      segments: [
        if (widget._group != null) (null, l.connections),
        for (final by in widget._dimensions) (by, by.label),
      ],
      onChanged: (by) => setState(() {
        _by = by;
        _rank();
      }),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final group = widget._group;
    return Scaffold(
      title: group == null
          ? l.trafficRanking
          : group.key.isEmpty
          ? l.unknown
          : group.key,
      header: widget._dimensions.isEmpty ? null : _switcher(l),
      iconActions: [
        if (_by != null)
          IconButtonData(
            glyph: AppGlyphs.sort,
            tooltip: l.sort,
            onPressed: null,
            menuItems: () => [
              for (final order in TrafficMetric.values)
                PopupMenuItem(
                  label: order.label,
                  checked: _order == order,
                  onPressed: () => setState(() {
                    _order = order;
                    _rank();
                  }),
                ),
            ],
          ),
        if (group == null)
          IconButtonData(
            glyph: AppGlyphs.refresh,
            tooltip: l.trafficRankingRefresh,
            onPressed: () => setState(_read),
          ),
      ],
      body: Builder(
        builder: (context) => NullStatusSwitcher(
          isEmpty: _sample.requests.isEmpty,
          isSearching: widget.emptyStatus == null,
          nullStatus: NullStatus(
            illustration: NullStatusIllustration.connections,
            label:
                widget.emptyStatus?.emptyLabel(l) ?? l.nullTip(l.connections),
          ),
          child: PrismListView(
            controller: _scroll,
            scrollCacheExtent: arrivalCacheExtent,
            gap: recordListGap,
            estimatedItemExtent: recordListEstimatedExtent,
            padding: context.listInsets.page(
              top: context.contentTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            itemCount:
                1 + (_by == null ? _sample.requests.length : _groups.length),
            itemBuilder: _row,
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int index) {
    final l = context.appLocalizations;
    if (index == 0) {
      return _Summary(
        sample: _sample,
        capturedAt: _capturedAt,
        showsScope: widget._group == null,
        metric: _by == null ? TrafficMetric.total : _order,
      );
    }
    if (_by == null) {
      final request = _sample.requests[index - 1];
      return TrackerInfoItem(
        key: ValueKey(request.id),
        trackerInfo: request,
        detailTitle: l.details(l.connection),
      );
    }
    final group = _groups[index - 1];
    return _RankRow(
      key: ValueKey((_by, group.key)),
      group: group,
      parent: _sample,
      metric: _order,
      onTap: () => _open(group),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({
    required this.sample,
    required this.capturedAt,
    required this.showsScope,
    required this.metric,
  });

  final TrafficSnapshot sample;
  final DateTime capturedAt;
  final bool showsScope;
  final TrafficMetric metric;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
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
        if (showsScope)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              l.trafficRankingScope(TrafficSnapshot.limit),
              style: styles.secondary,
            ),
          ),
      ],
    );
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow({
    super.key,
    required this.group,
    required this.parent,
    required this.metric,
    required this.onTap,
  });

  final TrafficGroup group;
  final TrafficSnapshot parent;
  final TrafficMetric metric;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final styles = RecordTextStyles.of(context);
    final sample = group.sample;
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
              group.key.isEmpty ? context.appLocalizations.unknown : group.key,
              style: styles.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(metric.format(sample), style: styles.title.toTabular),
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

  final TrafficSnapshot sample;
  final TrafficMetric metric;
  final String? percent;

  @override
  Widget build(BuildContext context) {
    return RecordHeader(
      trailing: percent == null ? null : Text(percent!),
      children: [
        for (final other in TrafficMetric.values)
          if (other != metric) Text('${other.label} ${other.format(sample)}'),
      ],
    );
  }
}
