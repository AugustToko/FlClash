import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_logbook.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

extension _EventLabel on NetworkLogEvent {
  bool get needsAttention => switch (this) {
    NetworkLogEvent.configApplyFailed ||
    NetworkLogEvent.configApplyUnconfirmed ||
    NetworkLogEvent.coreDisconnected ||
    NetworkLogEvent.profileUpdateFailed ||
    NetworkLogEvent.startupSkippedAutoSetup ||
    NetworkLogEvent.startupDeselectedProfile => true,
    NetworkLogEvent.configApplied ||
    NetworkLogEvent.coreReconnected ||
    NetworkLogEvent.networkChanged ||
    NetworkLogEvent.profileUpdated => false,
  };

  String label(AppLocalizations l) => switch (this) {
    NetworkLogEvent.configApplied => l.networkLogbookConfigApplied,
    NetworkLogEvent.configApplyFailed => l.networkLogbookConfigApplyFailed,
    NetworkLogEvent.configApplyUnconfirmed =>
      l.networkLogbookConfigApplyUnconfirmed,
    NetworkLogEvent.coreDisconnected => l.networkLogbookCoreDisconnected,
    NetworkLogEvent.coreReconnected => l.networkLogbookCoreReconnected,
    NetworkLogEvent.networkChanged => l.networkLogbookNetworkChanged,
    NetworkLogEvent.profileUpdated => l.networkLogbookProfileUpdated,
    NetworkLogEvent.profileUpdateFailed => l.networkLogbookProfileUpdateFailed,
    NetworkLogEvent.startupSkippedAutoSetup =>
      l.networkLogbookStartupSkippedAutoSetup,
    NetworkLogEvent.startupDeselectedProfile =>
      l.networkLogbookStartupDeselectedProfile,
  };
}

class NetworkLogbookView extends StatefulWidget {
  const NetworkLogbookView({super.key});

  @override
  State<NetworkLogbookView> createState() => _NetworkLogbookViewState();
}

class _NetworkLogbookViewState extends State<NetworkLogbookView> {
  late final StreamSubscription<void> _changes;
  List<NetworkLogEntry>? _entries;
  bool _reading = false;
  bool _readAgain = false;
  bool _readFailed = false;
  bool _clearing = false;
  bool _attentionOnly = false;

  @override
  void initState() {
    super.initState();
    _changes = networkLogbook.changes.listen((_) => unawaited(_refresh()));
    unawaited(_refresh());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_reading) {
      _readAgain = true;
      return;
    }
    _reading = true;
    try {
      do {
        _readAgain = false;
        try {
          final entries = await networkLogbook.read();
          if (!mounted) return;
          if (!_readAgain) {
            setState(() {
              _entries = entries;
              _readFailed = false;
            });
          }
        } catch (_) {
          if (!mounted) return;
          if (!_readAgain) setState(() => _readFailed = true);
        }
      } while (_readAgain);
    } finally {
      _reading = false;
    }
  }

  Future<void> _clear() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      final l = context.appLocalizations;
      final confirmed = await dialogs.showMessage(
        context: context,
        title: l.timeline,
        message: TextSpan(text: l.networkLogbookClearPrompt),
        confirmText: l.clearAll,
        destructive: true,
      );
      if (!mounted || confirmed != true) return;
      await networkLogbook.clear();
      if (mounted) await _refresh();
    } catch (_) {
      if (mounted) {
        dialogs.showBanner(
          context.appLocalizations.networkLogbookClearFailed,
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Widget _record(BuildContext context, NetworkLogEntry entry) {
    final l = context.appLocalizations;
    final styles = RecordTextStyles.of(context);
    final networkFlags = <String>[
      if (entry.kind == NetworkLogEvent.networkChanged) ...[
        if (entry.wifi case final wifi?)
          'Wi-Fi · ${wifi ? l.enabled : l.disabled}',
        if (entry.vpn case final vpn?) 'VPN · ${vpn ? l.enabled : l.disabled}',
      ],
    ];
    return RecordListItem(
      header: RecordHeader(
        trailing: entry.profileId == null
            ? null
            : Text('${l.profile} #${entry.profileId}'),
        children: [
          if (entry.kind.needsAttention)
            GlyphIcon(
              AppGlyphs.warning,
              size: 16,
              color: context.colorScheme.warning,
            ),
          RecordTimestamp(entry.time.showFull),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(entry.kind.label(l), style: styles.title),
          if (networkFlags.isNotEmpty)
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final flag in networkFlags)
                  Text(flag, style: styles.secondary),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final entries = _entries;
    final visible = _attentionOnly
        ? entries
              ?.where((entry) => entry.kind.needsAttention)
              .toList(growable: false)
        : entries;
    return Scaffold(
      title: l.timeline,
      iconActions: [
        if (_readFailed || entries?.isNotEmpty == true)
          IconButtonData(
            glyph: AppGlyphs.clearAll,
            tooltip: l.clearAll,
            onPressed: _clearing ? null : () => unawaited(_clear()),
          ),
      ],
      body: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: context.listInsets.page(
                top: context.contentTopPadding,
                bottom: 12,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: SegmentedControl<bool>(
                  value: _attentionOnly,
                  segments: [
                    (false, l.connectionsAll),
                    (true, l.networkLogbookNeedsAttention),
                  ],
                  onChanged: (value) => setState(() => _attentionOnly = value),
                ),
              ),
            ),
            Expanded(
              child: NullStatusSwitcher(
                isLoading: entries == null && !_readFailed,
                isEmpty: _readFailed || visible?.isEmpty == true,
                nullStatus: _readFailed
                    ? NullStatus(
                        illustration: NullStatusIllustration.error,
                        label: l.networkLogbookReadFailed,
                        action: TonalButton(
                          size: TonalButtonSize.bar,
                          label: l.retry,
                          onPressed: () => unawaited(_refresh()),
                        ),
                      )
                    : NullStatus(
                        illustration: NullStatusIllustration.logs,
                        label: _attentionOnly
                            ? l.networkLogbookNoIssues
                            : l.networkLogbookEmpty,
                      ),
                child: PrismListView(
                  padding: context.listInsets.page(
                    bottom: 16 + context.bottomInset,
                  ),
                  itemCount: visible?.length ?? 0,
                  gap: recordListGap,
                  itemBuilder: (context, index) =>
                      _record(context, visible![index]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
