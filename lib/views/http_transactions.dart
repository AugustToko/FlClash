import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class HttpTransactionsView extends ConsumerStatefulWidget {
  const HttpTransactionsView({super.key});

  @override
  ConsumerState<HttpTransactionsView> createState() =>
      _HttpTransactionsViewState();
}

class _HttpTransactionsViewState extends ConsumerState<HttpTransactionsView> {
  final _searchController = TextEditingController();
  String _query = '';
  Object? _actionError;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        unawaited(ref.read(httpTransactionsProvider.notifier).reload());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _errorLabel(String code) {
    final l = context.appLocalizations;
    return switch (code) {
      'core_disconnected' ||
      'transport_disconnected' ||
      'transport_error' => l.httpTransactionErrorCoreDisconnected,
      'capture_not_enabled' => l.httpTransactionErrorCaptureNotEnabled,
      _ => code,
    };
  }

  Future<void> _run(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    setState(() => _actionError = null);
    try {
      await action();
      if (mounted && successMessage != null) {
        dialogs.showBanner(successMessage, level: BannerLevel.success);
      }
    } catch (error, stackTrace) {
      commonPrint.log(
        'HTTP transaction inspector action failed: '
        '${compactError(error)}, $stackTrace',
        logLevel: coreFailureLogLevel(error),
      );
      if (mounted) {
        setState(() => _actionError = error);
      }
    }
  }

  String _actionErrorLabel(Object error) => switch (error) {
    CoreMethodException(:final code, :final message) =>
      _errorLabel(code) == code ? message : _errorLabel(code),
    _ => compactError(error),
  };

  String _retentionLabel(int seconds) {
    final l = context.appLocalizations;
    return switch (seconds) {
      60 => l.httpTransactionOneMinute,
      300 => l.httpTransactionFiveMinutes,
      900 => l.httpTransactionFifteenMinutes,
      1800 => l.httpTransactionThirtyMinutes,
      3600 => l.httpTransactionSixtyMinutes,
      _ => '${seconds ~/ 60} min',
    };
  }

  String _dateLabel(DateTime value) {
    if (value.millisecondsSinceEpoch == 0) {
      return '—';
    }
    final local = value.toLocal();
    final text = local.toIso8601String().replaceFirst('T', ' ');
    return text.replaceFirst(RegExp(r'\.\d+$'), '');
  }

  Widget _introCard() {
    final l = context.appLocalizations;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlyphIcon(
              AppGlyphs.requests,
              size: 28,
              color: context.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.httpTransactionInspector,
                    style: AppTextStyle.headline.of(context, emphasized: true),
                  ),
                  const SizedBox(height: 6),
                  Text(l.httpTransactionInspectorDesc),
                  const SizedBox(height: 10),
                  Text(
                    l.httpTransactionPrivacyNotice,
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: context.colorScheme.warning),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l.httpTransactionSessionNotice,
                    style: AppTextStyle.footnote.of(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Container(
      constraints: const BoxConstraints(minWidth: 104),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: ShapeDecoration(
        color: context.colorScheme.surfaceContainerHighest,
        shape: AppShape.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.listCaptionStyle),
          const SizedBox(height: 2),
          Text(value, style: AppTextStyle.body.of(context, emphasized: true)),
        ],
      ),
    );
  }

  Widget _captureOption({
    required Key key,
    required String title,
    required int value,
    required List<int> options,
    required bool enabled,
    required String Function(int) label,
    required ValueChanged<int> onSelected,
  }) {
    return ListRow(
      key: key,
      title: Text(title),
      trailing: PopupAnchor(
        targetBuilder: (open) => TextButton(
          onPressed: enabled ? open : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Text(label(value)),
              const GlyphIcon(AppGlyphs.chevronDown),
            ],
          ),
        ),
        popupBuilder: (_) => PopupMenu(
          items: [
            for (final option in options)
              PopupMenuItem(
                label: label(option),
                checked: value == option,
                onPressed: () {
                  if (enabled) {
                    onSelected(option);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _captureCard(HttpTransactionsState state) {
    final l = context.appLocalizations;
    final disabled = state.loading || state.busy;
    final canConfigure = !disabled && !state.enabled;
    final capacityMenu = _captureOption(
      key: const ValueKey('http-transactions-capacity'),
      title: l.httpTransactionCapacity,
      value: state.configuredMaxEntries,
      options: const [100, 250, 500, 1000, 2000],
      enabled: canConfigure,
      label: (value) => '$value',
      onSelected: (value) =>
          ref.read(httpTransactionsProvider.notifier).setMaxEntries(value),
    );
    final retentionMenu = _captureOption(
      key: const ValueKey('http-transactions-retention'),
      title: l.httpTransactionRetention,
      value: state.configuredRetentionSeconds,
      options: const [60, 300, 900, 1800, 3600],
      enabled: canConfigure,
      label: _retentionLabel,
      onSelected: (value) => ref
          .read(httpTransactionsProvider.notifier)
          .setRetentionSeconds(value),
    );

    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    state.enabled
                        ? l.httpTransactionStatusActive
                        : l.httpTransactionStatusStopped,
                    style: AppTextStyle.title3.of(context, emphasized: true),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: ShapeDecoration(
                    color: state.enabled
                        ? context.colorScheme.successContainer
                        : context.colorScheme.surfaceContainerHighest,
                    shape: AppShape.full,
                  ),
                  child: Text(
                    l.httpTransactionMetadataOnly,
                    style: TextStyle(
                      color: state.enabled
                          ? context.colorScheme.onSuccessContainer
                          : context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            WidthBuilder(
              builder: (context, width) {
                if (width < 640) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      capacityMenu,
                      const SizedBox(height: 12),
                      retentionMenu,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: capacityMenu),
                    const SizedBox(width: 12),
                    Expanded(child: retentionMenu),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!state.enabled)
                  FilledButton.icon(
                    key: const ValueKey('http-transactions-start'),
                    onPressed: disabled
                        ? null
                        : () => unawaited(
                            _run(
                              ref.read(httpTransactionsProvider.notifier).start,
                            ),
                          ),
                    icon: const GlyphIcon(
                      AppGlyphs.requests,
                      size: 18,
                      fill: 1,
                    ),
                    label: Text(l.httpTransactionCapture),
                  )
                else
                  OutlinedButton.icon(
                    key: const ValueKey('http-transactions-stop'),
                    onPressed: disabled
                        ? null
                        : () => unawaited(
                            _run(
                              ref.read(httpTransactionsProvider.notifier).stop,
                            ),
                          ),
                    icon: const GlyphIcon(AppGlyphs.block, size: 18),
                    label: Text(l.httpTransactionStopCapture),
                  ),
                TextButton.icon(
                  key: const ValueKey('http-transactions-clear'),
                  onPressed: disabled || state.transactions.isEmpty
                      ? null
                      : () => unawaited(
                          _run(
                            ref.read(httpTransactionsProvider.notifier).clear,
                          ),
                        ),
                  icon: const GlyphIcon(AppGlyphs.clearAll, size: 18),
                  label: Text(l.httpTransactionClear),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _stat(l.httpTransactionEntries, '${state.transactions.length}'),
                _stat(l.httpTransactionCompleted, '${state.completedCount}'),
                _stat(l.httpTransactionTlsHellos, '${state.tlsHelloCount}'),
                _stat(l.httpTransactionEvicted, '${state.status.evicted}'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchCard() {
    final l = context.appLocalizations;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: TextField(
          key: const ValueKey('http-transactions-search'),
          controller: _searchController,
          decoration: InputDecoration(
            hintText: l.httpTransactionSearchHint,
            prefixIcon: const GlyphIcon(AppGlyphs.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: l.clearSearch,
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: const GlyphIcon(AppGlyphs.clearField),
                  ),
            border: const NoInputBorder(),
          ),
          onChanged: (value) => setState(() => _query = value.trim()),
        ),
      ),
    );
  }

  Widget _errorCard(String label) {
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlyphIcon(AppGlyphs.warning, color: context.colorScheme.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: context.colorScheme.error),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyCard(bool searched) {
    final l = context.appLocalizations;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
        child: Center(
          child: Column(
            children: [
              GlyphIcon(
                searched ? AppGlyphs.search : AppGlyphs.requests,
                size: 30,
                color: context.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                searched
                    ? l.httpTransactionNoMatches
                    : l.httpTransactionNoEntries,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _transactionCard(HttpTransaction transaction) {
    final l = context.appLocalizations;
    final process = transaction.process.isEmpty ? '—' : transaction.process;
    final subtitle = [
      transaction.methodLabel,
      transaction.response == null
          ? (transaction.isTlsClientHello
                ? l.httpTransactionClientHello
                : l.httpTransactionPending)
          : transaction.statusLabel,
      process,
      _dateLabel(transaction.updatedAt),
    ].join(' · ');
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: ListItem.open(
        leading: GlyphIcon(
          transaction.isTlsClientHello ? AppGlyphs.lock : AppGlyphs.requests,
        ),
        title: Text(
          transaction.requestUrl,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        builder: (_) => HttpTransactionDetailView(transaction: transaction),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(httpTransactionsProvider);
    final normalizedQuery = _query.toLowerCase();
    final transactions = normalizedQuery.isEmpty
        ? state.transactions
        : state.transactions
              .where(
                (transaction) =>
                    transaction.searchText.contains(normalizedQuery),
              )
              .toList(growable: false);
    final error = _actionError;
    final errorCode = state.errorCode;
    final header = <Widget>[
      _introCard(),
      const SizedBox(height: 12),
      _captureCard(state),
      if (error != null) ...[
        const SizedBox(height: 12),
        _errorCard(_actionErrorLabel(error)),
      ] else if (errorCode.isNotEmpty && errorCode != 'core_disconnected') ...[
        const SizedBox(height: 12),
        _errorCard(_errorLabel(errorCode)),
      ],
      const SizedBox(height: 12),
      _searchCard(),
      const SizedBox(height: 12),
    ];
    return Scaffold(
      title: context.appLocalizations.httpTransactionInspector,
      body: PrismListView(
        key: const PageStorageKey('http-transactions-list'),
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        itemCount:
            header.length + (transactions.isEmpty ? 1 : transactions.length),
        itemBuilder: (context, index) {
          if (index < header.length) {
            return header[index];
          }
          final transactionIndex = index - header.length;
          if (transactions.isEmpty) {
            return _emptyCard(normalizedQuery.isNotEmpty);
          }
          return Padding(
            padding: EdgeInsets.only(
              bottom: transactionIndex == transactions.length - 1 ? 0 : 8,
            ),
            child: _transactionCard(transactions[transactionIndex]),
          );
        },
      ),
    );
  }
}

class HttpTransactionDetailView extends ConsumerStatefulWidget {
  final HttpTransaction transaction;

  const HttpTransactionDetailView({super.key, required this.transaction});

  @override
  ConsumerState<HttpTransactionDetailView> createState() =>
      _HttpTransactionDetailViewState();
}

class _HttpTransactionDetailViewState
    extends ConsumerState<HttpTransactionDetailView> {
  late HttpTransaction _transaction;
  ProviderSubscription<HttpTransaction?>? _subscription;

  @override
  void initState() {
    super.initState();
    _transaction = widget.transaction;
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant HttpTransactionDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.transaction;
    if (oldWidget.transaction.sessionId != next.sessionId ||
        oldWidget.transaction.id != next.id) {
      _transaction = next;
      _subscribe();
    } else if (next.revision > _transaction.revision) {
      _transaction = next;
    }
  }

  void _subscribe() {
    _subscription?.close();
    final sessionId = widget.transaction.sessionId;
    final id = widget.transaction.id;
    _subscription = ref.listenManual(
      httpTransactionsProvider.select(
        (state) => state.transactions
            .where((item) => item.sessionId == sessionId && item.id == id)
            .firstOrNull,
      ),
      (_, next) {
        if (next != null && next.revision >= _transaction.revision) {
          setState(() => _transaction = next);
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _subscription?.close();
    super.dispose();
  }

  String _dateLabel(DateTime value) {
    if (value.millisecondsSinceEpoch == 0) {
      return '—';
    }
    final text = value.toLocal().toIso8601String().replaceFirst('T', ' ');
    return text.replaceFirst(RegExp(r'\.\d+$'), '');
  }

  String _endpoint(String ip, int port) {
    if (ip.isEmpty) {
      return '—';
    }
    final host = ip.contains(':') ? '[$ip]' : ip;
    return port == 0 ? host : '$host:$port';
  }

  Widget _row(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 148,
            child: Text(label, style: context.listCaptionStyle),
          ),
          const SizedBox(width: 12),
          Expanded(child: SelectableText(value.isEmpty ? '—' : value)),
        ],
      ),
    );
  }

  Widget _card(
    BuildContext context, {
    required String title,
    required List<Widget> children,
    Glyph? icon,
  }) {
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  GlyphIcon(icon, size: 20),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: AppTextStyle.title3.of(context, emphasized: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _headerNames(BuildContext context, String title, List<String> names) {
    final l = context.appLocalizations;
    return _card(
      context,
      title: title,
      children: [
        if (names.isEmpty)
          Text(l.httpTransactionNoHeaders)
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: names
                .map(
                  (name) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: ShapeDecoration(
                      color: context.colorScheme.surfaceContainerHighest,
                      shape: AppShape.full,
                    ),
                    child: Text(name),
                  ),
                )
                .toList(growable: false),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final transaction = _transaction;
    final request = transaction.request;
    final response = transaction.response;
    final tls = transaction.tls;
    final cards = <Widget>[
      _card(
        context,
        title: l.httpTransactionDetails,
        icon: transaction.isTlsClientHello
            ? AppGlyphs.lock
            : AppGlyphs.requests,
        children: [
          _row(context, l.status, transaction.statusLabel),
          _row(context, l.url, transaction.requestUrl),
          _row(
            context,
            l.httpTransactionStarted,
            _dateLabel(transaction.startedAt),
          ),
          _row(
            context,
            l.httpTransactionUpdated,
            _dateLabel(transaction.updatedAt),
          ),
          _row(context, l.httpTransactionTransport, transaction.transport),
          _row(context, l.httpTransactionInbound, transaction.inboundType),
          if (transaction.truncated)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l.httpTransactionTruncated,
                style: TextStyle(color: context.colorScheme.warning),
              ),
            ),
        ],
      ),
      if (request != null)
        _card(
          context,
          title: l.httpTransactionRequest,
          children: [
            _row(context, l.httpTransactionMethod, request.method),
            _row(context, l.httpTransactionPath, request.path),
            _row(context, l.httpTransactionVersion, request.version),
            _row(
              context,
              l.httpTransactionHeaderNames,
              '${request.headerNames.length}',
            ),
          ],
        ),
      if (request != null)
        _headerNames(
          context,
          '${l.httpTransactionRequest} · ${l.httpTransactionHeaderNames}',
          request.headerNames,
        ),
      if (response != null)
        _card(
          context,
          title: l.httpTransactionResponse,
          children: [
            _row(context, l.status, '${response.statusCode}'),
            _row(context, l.httpTransactionVersion, response.version),
            _row(
              context,
              l.httpTransactionHeaderNames,
              '${response.headerNames.length}',
            ),
            _row(
              context,
              l.httpTransactionComplete,
              response.headersComplete ? l.enabled : l.disabled,
            ),
          ],
        ),
      if (response != null)
        _headerNames(
          context,
          '${l.httpTransactionResponse} · ${l.httpTransactionHeaderNames}',
          response.headerNames,
        ),
      if (tls != null)
        _card(
          context,
          title: l.httpTransactionTlsHelloOnly,
          icon: AppGlyphs.lock,
          children: [
            _row(context, l.domain, tls.serverName),
            _row(context, 'ALPN', tls.alpn.join(', ')),
            _row(
              context,
              l.httpTransactionVersion,
              tls.supportedVersions.join(', '),
            ),
            _row(
              context,
              'ECH',
              tls.encryptedClientHello ? l.enabled : l.disabled,
            ),
          ],
        ),
      _card(
        context,
        title: l.httpTransactionTimings,
        icon: AppGlyphs.clock,
        children: [
          _row(
            context,
            l.httpTransactionRequestHeadersTime,
            '${transaction.timings.requestHeadersMilliseconds} ms',
          ),
          _row(
            context,
            l.httpTransactionResponseHeadersTime,
            transaction.timings.responseHeadersMilliseconds == 0
                ? '—'
                : '${transaction.timings.responseHeadersMilliseconds} ms',
          ),
          _row(
            context,
            l.httpTransactionTotalTime,
            transaction.timings.totalMilliseconds == 0
                ? '—'
                : '${transaction.timings.totalMilliseconds} ms',
          ),
        ],
      ),
      _card(
        context,
        title: l.httpTransactionRoute,
        children: [
          _row(
            context,
            l.httpTransactionSource,
            _endpoint(transaction.sourceIP, transaction.sourcePort),
          ),
          _row(
            context,
            l.httpTransactionDestination,
            _endpoint(transaction.destinationIP, transaction.destinationPort),
          ),
          _row(context, l.httpTransactionProcess, transaction.process),
          _row(context, l.httpTransactionPath, transaction.processPath),
          _row(context, l.rules, transaction.ruleText),
          _row(context, l.proxies, transaction.chains.join(' → ')),
          _row(
            context,
            l.httpTransactionTraffic,
            '↑ ${transaction.upload} B · ↓ ${transaction.download} B',
          ),
        ],
      ),
      _card(
        context,
        title: l.httpTransactionPrivacy,
        icon: AppGlyphs.lock,
        children: [
          Text('• ${l.httpTransactionQueryOmitted}'),
          const SizedBox(height: 5),
          Text('• ${l.httpTransactionHeaderValuesOmitted}'),
          const SizedBox(height: 5),
          Text('• ${l.httpTransactionBodiesOmitted}'),
          const SizedBox(height: 5),
          Text('• ${l.httpTransactionTlsNotDecrypted}'),
        ],
      ),
    ];
    return Scaffold(
      title: l.httpTransactionDetails,
      body: PrismListView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        itemCount: cards.length,
        gap: 12,
        itemBuilder: (_, index) => cards[index],
      ),
    );
  }
}
