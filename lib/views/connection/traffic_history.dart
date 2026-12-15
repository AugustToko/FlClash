import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/traffic_history.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connection/traffic_export.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/traffic_history.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'traffic_widgets.dart';

class TrafficHistoryView extends ConsumerStatefulWidget {
  const TrafficHistoryView({super.key, this.history});

  final TrafficHistory? history;

  @override
  ConsumerState<TrafficHistoryView> createState() => _TrafficHistoryViewState();
}

class _TrafficHistoryViewState extends ConsumerState<TrafficHistoryView>
    with ArrivalCacheExtentMixin<TrafficHistoryView>, WidgetsBindingObserver {
  late final _history = widget.history ?? trafficHistory;
  late final ScrollController _scroll;
  final _filters = <TrafficDimension, String>{};
  var _period = TrafficPeriod.today;
  var _by = TrafficDimension.host;
  var _order = TrafficMetric.total;
  var _busy = false;
  var _loading = true;
  var _revision = 0;
  TrafficReport? _report;
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _scroll = sheetScrollController(context);
    _history.addListener(_statusChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_read());
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _history.removeListener(_statusChanged);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) unawaited(_read());
  }

  void _statusChanged() {
    if (!_history.failed && !_busy && !_loading && _report == null) {
      unawaited(_read());
    } else {
      setState(() {});
    }
  }

  Future<void> _read() async {
    final revision = ++_revision;
    _midnight?.cancel();
    _midnight = Timer(_history.untilTomorrow, () => unawaited(_read()));
    if (!_loading) setState(() => _loading = true);
    final report = await _history.read(
      period: _period,
      dimension: _by,
      order: _order,
      filters: Map.unmodifiable(_filters),
    );
    if (!mounted || revision != _revision) return;
    setState(() {
      _report = report;
      _loading = false;
    });
  }

  void _change(VoidCallback update) {
    if (_busy) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      update();
      _loading = true;
      _report = null;
    });
    unawaited(_read());
  }

  Future<void> _toggle(bool value) => _update(
    () => _history.setEnabled(
      value,
      baseline: value ? ref.read(requestsProvider).list : const [],
    ),
  );

  Future<void> _clear() async {
    if (_busy) return;
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: l.trafficHistory,
      message: TextSpan(text: l.trafficHistoryClearPrompt),
      confirmText: l.clearAll,
      destructive: true,
    );
    if (!mounted || _busy || confirmed != true) return;
    _revision++;
    _loading = false;
    await _update(() async {
      await _history.clear();
      if (!mounted || _history.failed) return;
      _filters.clear();
      _report = null;
    });
  }

  Future<void> _update(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && !_history.failed) await _read();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<TrafficDimension> get _remaining => [
    for (final by in TrafficDimension.values)
      if (!_filters.containsKey(by)) by,
  ];

  String _label(AppLocalizations l, String? value) => switch (value) {
    null => l.other,
    '' => l.unknown,
    _ => value,
  };

  Widget _header(AppLocalizations l) {
    final available = _remaining;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.listInsets.margin,
        vertical: 4,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          ConnectedButtonBar<TrafficPeriod>(
            value: _period,
            segments: [
              for (final period in TrafficPeriod.values) (period, period.label),
            ],
            onChanged: (period) => _change(() => _period = period),
          ),
          if (_filters.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final MapEntry(:key, :value) in _filters.entries)
                  Chip(
                    label: '${key.label} ${_label(l, value)}',
                    onDeleted: () => _change(() {
                      _filters.remove(key);
                      _by = key;
                    }),
                  ),
              ],
            ),
          if (available.length > 1)
            ConnectedButtonBar<TrafficDimension>(
              value: _by,
              segments: [for (final by in available) (by, by.label)],
              onChanged: (by) => _change(() => _by = by),
            )
          else
            Text(_by.label, style: RecordTextStyles.of(context).title),
        ],
      ),
    );
  }

  Widget _settings(BuildContext context) {
    final l = context.appLocalizations;
    final styles = RecordTextStyles.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        generateSection(
          items: [
            ListItem.toggle(
              title: Text(l.trafficHistoryRecord),
              value: _history.enabled,
              onChanged: _busy || _loading ? null : _toggle,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              if (_history.failed)
                Text(
                  l.trafficHistoryFailed,
                  style: styles.primary.copyWith(
                    color: context.colorScheme.error,
                  ),
                ),
              if (!_history.failed && !_history.enabled)
                Text(l.trafficHistoryOff, style: styles.primary),
              Text(l.trafficHistoryScope, style: styles.secondary),
              Text(
                l.trafficHistoryRetention(historyGroupLimit),
                style: styles.secondary,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, int index) {
    if (index == 0) return _settings(context);
    final l = context.appLocalizations;
    final report = _report;
    if (report == null || report.groups.isEmpty) {
      if (_history.failed) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: _loading || _busy
              ? const RepaintBoundary(child: ActivityIndicator())
              : Text(l.trafficHistoryEmpty),
        ),
      );
    }
    if (index == 1) {
      final period = _period;
      final by = _by;
      final order = _order;
      final filters = Map<TrafficDimension, String>.unmodifiable(_filters);
      return TrafficSummary(
        sample: report.totals,
        capturedAt: report.time,
        metric: order,
        scope: by == TrafficDimension.sourceIP ? l.trafficSourceScope : null,
        exportReport: _loading || _busy || _history.failed
            ? null
            : () => TrafficExport(
                capturedAt: report.time,
                period: period,
                dimension: by,
                order: order,
                filters: filters,
                totals: report.totals,
                groups: report.groups,
              ),
      );
    }
    final group = report.groups[index - 2];
    final value = group.key;
    return TrafficRankRow(
      key: ValueKey((_by, value)),
      label: _label(l, value),
      sample: group.totals,
      parent: report.totals,
      metric: _order,
      onTap: value == null || _remaining.length == 1
          ? null
          : () => _change(() {
              _filters[_by] = value;
              _by = _remaining.first;
            }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return Scaffold(
      title: l.trafficHistory,
      header: _header(l),
      iconActions: [
        trafficOrderAction(
          l,
          order: _order,
          includeConnections: false,
          onChanged: (order) => _change(() => _order = order),
        ),
        IconButtonData(
          glyph: AppGlyphs.refresh,
          tooltip: _history.failed ? l.retry : l.trafficRankingRefresh,
          onPressed: _busy || _loading ? null : () => unawaited(_read()),
        ),
        IconButtonData(
          glyph: AppGlyphs.clearAll,
          tooltip: l.clearAll,
          onPressed: _busy ? null : () => unawaited(_clear()),
        ),
      ],
      body: Builder(
        builder: (context) => NullStatusSwitcher(
          isLoading: _loading,
          child: PrismListView(
            controller: _scroll,
            scrollCacheExtent: arrivalCacheExtent,
            gap: recordListGap,
            estimatedItemExtent: recordListEstimatedExtent,
            padding: context.listInsets.page(
              top: context.contentTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            itemCount: 2 + (_report?.groups.length ?? 0),
            itemBuilder: _row,
          ),
        ),
      ),
    );
  }
}
