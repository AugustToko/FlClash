import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/traffic_history.dart';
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

import 'traffic_history.dart';
import 'traffic_widgets.dart';

class TrafficRankingView extends ConsumerStatefulWidget {
  const TrafficRankingView({
    super.key,
    this.matches,
    this.history,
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
      history = null,
      emptyStatus = null;

  final bool Function(TrackerInfo)? matches;
  final TrafficHistory? history;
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
        if (group == null)
          IconButtonData(
            glyph: AppGlyphs.clock,
            tooltip: l.trafficHistory,
            onPressed: () => pushNestedPage<void>(
              context,
              TrafficHistoryView(history: widget.history),
            ),
          ),
        if (_by != null)
          trafficOrderAction(
            l,
            order: _order,
            includeConnections: true,
            onChanged: (order) => setState(() {
              _order = order;
              _rank();
            }),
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
      return TrafficSummary(
        sample: _sample,
        capturedAt: _capturedAt,
        scope: widget._group == null
            ? l.trafficRankingScope(TrafficSnapshot.limit)
            : null,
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
    return TrafficRankRow(
      key: ValueKey((_by, group.key)),
      label: group.key.isEmpty ? l.unknown : group.key,
      sample: group.sample,
      parent: _sample,
      metric: _order,
      onTap: () => _open(group),
    );
  }
}
