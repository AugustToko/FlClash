import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef DnsDiagnosticQueryReader =
    Future<CoreDnsQueryResult> Function({
      required String name,
      required DnsDiagnosticQueryType queryType,
      required DnsDiagnosticResolver resolver,
      required Duration timeout,
    });

class DnsDiagnosticsView extends ConsumerStatefulWidget {
  final String initialName;
  final DnsDiagnosticQueryType initialQueryType;
  final DnsDiagnosticResolver initialResolver;
  final DnsDiagnosticQueryReader? queryReader;

  const DnsDiagnosticsView({
    super.key,
    this.initialName = '',
    this.initialQueryType = DnsDiagnosticQueryType.a,
    this.initialResolver = DnsDiagnosticResolver.defaultResolver,
    @visibleForTesting this.queryReader,
  });

  @override
  ConsumerState<DnsDiagnosticsView> createState() => _DnsDiagnosticsViewState();
}

class _DnsDiagnosticsViewState extends ConsumerState<DnsDiagnosticsView> {
  late final TextEditingController _nameController;
  late DnsDiagnosticQueryType _queryType;
  late DnsDiagnosticResolver _resolver;
  CoreDnsQueryResult? _result;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _queryType = widget.initialQueryType;
    _resolver = widget.initialResolver;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _resolverLabel(BuildContext context, DnsDiagnosticResolver resolver) {
    final l = context.appLocalizations;
    return switch (resolver) {
      DnsDiagnosticResolver.defaultResolver => l.dnsResolverDefault,
      DnsDiagnosticResolver.system => l.dnsResolverSystem,
      DnsDiagnosticResolver.proxy => l.dnsResolverProxy,
      DnsDiagnosticResolver.direct => l.dnsResolverDirect,
    };
  }

  String _warningLabel(BuildContext context, String warning) {
    final l = context.appLocalizations;
    return switch (warning) {
      'default-resolver-unavailable' => l.dnsWarningDefaultResolverUnavailable,
      'no-answer-records' => l.dnsWarningNoAnswer,
      'truncated-response' => l.dnsWarningTruncated,
      _ => warning,
    };
  }

  String _errorText(Object error) {
    if (error is CoreMethodException) {
      return error.message;
    }
    return compactError(error);
  }

  Future<CoreDnsQueryResult> _readQuery(String name) {
    final reader = widget.queryReader;
    if (reader != null) {
      return reader(
        name: name,
        queryType: _queryType,
        resolver: _resolver,
        timeout: const Duration(seconds: 5),
      );
    }
    return ref
        .read(coreHandlerProvider)
        .queryDns(
          name: name,
          queryType: _queryType,
          resolver: _resolver,
          timeout: const Duration(seconds: 5),
        );
  }

  Future<void> _runQuery() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _loading) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _readQuery(name);
      if (!mounted) {
        return;
      }
      setState(() {
        _result = result;
        _error = null;
      });
    } catch (error, stackTrace) {
      commonPrint.log(
        'DNS diagnostic query failed: ${compactError(error)}, $stackTrace',
        logLevel: coreFailureLogLevel(error),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _result = null;
        _error = error;
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _copyResult() async {
    final result = _result;
    if (result == null) {
      return;
    }
    final content = const JsonEncoder.withIndent('  ').convert(result.toJson());
    await Clipboard.setData(ClipboardData(text: content));
    if (mounted) {
      dialogs.showBanner(
        context.appLocalizations.copySuccess,
        level: BannerLevel.success,
      );
    }
  }

  Widget _buildQueryCard(BuildContext context) {
    final l = context.appLocalizations;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.dnsDiagnosticsDesc, style: AppTextStyle.body.of(context)),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('dns-diagnostics-name'),
              controller: _nameController,
              textInputAction: TextInputAction.search,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: l.dnsQueryName,
                prefixIcon: const GlyphIcon(AppGlyphs.dns),
              ),
              onSubmitted: (_) => unawaited(_runQuery()),
            ),
            const SizedBox(height: 16),
            WidthBuilder(
              builder: (context, width) {
                final compact = width < 620;
                final typeMenu = ListItem<DnsDiagnosticQueryType>.options(
                  key: const ValueKey('dns-diagnostics-type'),
                  title: Text(l.dnsRecordType),
                  options: DnsDiagnosticQueryType.values,
                  value: _queryType,
                  textBuilder: (type) => type.wireName,
                  onChanged: (value) => setState(() => _queryType = value),
                );
                final resolverMenu = ListItem<DnsDiagnosticResolver>.options(
                  key: const ValueKey('dns-diagnostics-resolver'),
                  title: Text(l.dnsResolver),
                  options: DnsDiagnosticResolver.values,
                  value: _resolver,
                  textBuilder: (resolver) => _resolverLabel(context, resolver),
                  onChanged: (value) => setState(() => _resolver = value),
                );
                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      typeMenu,
                      const SizedBox(height: 12),
                      resolverMenu,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: typeMenu),
                    const SizedBox(width: 12),
                    Expanded(child: resolverMenu),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                key: const ValueKey('dns-diagnostics-run'),
                onPressed: _loading ? null : () => unawaited(_runQuery()),
                icon: _loading
                    ? const ActivityIndicator(size: 18)
                    : const GlyphIcon(AppGlyphs.search, size: 18, fill: 1),
                label: Text(l.dnsRunQuery),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummary(BuildContext context, CoreDnsQueryResult result) {
    final l = context.appLocalizations;
    final flags = <String>[
      if (result.authoritative) 'AA',
      if (result.truncated) 'TC',
      if (result.recursionAvailable) 'RA',
      if (result.authenticatedData) 'AD',
      if (result.checkingDisabled) 'CD',
    ];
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
                    l.dnsQueryResult,
                    style: AppTextStyle.headline.of(context, emphasized: true),
                  ),
                ),
                IconButton(
                  tooltip: l.copy,
                  onPressed: () => unawaited(_copyResult()),
                  icon: const GlyphIcon(AppGlyphs.copy),
                ),
              ],
            ),
            SelectableText(
              '${result.queryType.wireName} · ${result.questionName}',
              style: AppTextStyle.body.of(context, emphasized: true),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TonalChip(
                  label: '${result.status} (${result.rcode})',
                  color: result.status == 'NOERROR'
                      ? context.colorScheme.successContainer
                      : context.colorScheme.errorContainer,
                  foregroundColor: result.status == 'NOERROR'
                      ? context.colorScheme.onSuccessContainer
                      : context.colorScheme.onErrorContainer,
                ),
                Chip(label: _resolverLabel(context, result.resolver)),
                Chip(label: '${result.durationMs} ms'),
                Chip(label: '${result.recordCount}'),
                if (flags.isNotEmpty)
                  Chip(label: '${l.dnsResponseFlags}: ${flags.join(' ')}'),
              ],
            ),
            if (result.requestedResolver != result.resolver) ...[
              const SizedBox(height: 10),
              Text(
                '${l.dnsResolver}: '
                '${_resolverLabel(context, result.requestedResolver)} → '
                '${_resolverLabel(context, result.resolver)}',
                style: AppTextStyle.footnote.of(context),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWarnings(BuildContext context, CoreDnsQueryResult result) {
    if (result.warnings.isEmpty) {
      return const SizedBox.shrink();
    }
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final warning in result.warnings)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GlyphIcon(
                      AppGlyphs.warning,
                      size: 20,
                      color: context.colorScheme.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_warningLabel(context, warning))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecordSection(
    BuildContext context,
    String title,
    List<CoreDnsRecord> records,
  ) {
    if (records.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(
            title,
            style: AppTextStyle.subheadline.of(context, emphasized: true),
          ),
        ),
        Card(
          inert: true,
          radius: AppCorner.lg,
          child: Column(
            children: [
              for (var index = 0; index < records.length; index++) ...[
                ListRow(
                  leading: MetaChip(label: records[index].type),
                  title: SelectableText(records[index].name),
                  subtitle: SelectableText(records[index].data),
                  trailing: Text('TTL ${records[index].ttl}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                ),
                if (index != records.length - 1) const Divider(height: 0),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildError(BuildContext context, Object error) {
    final l = context.appLocalizations;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      isError: true,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlyphIcon(AppGlyphs.error, color: context.colorScheme.error),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.dnsQueryFailed,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SelectableText(_errorText(error)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResult(BuildContext context) {
    final error = _error;
    if (error != null) {
      return _buildError(context, error);
    }
    final result = _result;
    if (result == null) {
      return SizedBox(
        height: 300,
        child: NullStatus(
          label: context.appLocalizations.dnsDiagnostics,
          description: context.appLocalizations.dnsDiagnosticsDesc,
          illustration: NullStatusIllustration.dns,
        ),
      );
    }
    final l = context.appLocalizations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSummary(context, result),
        if (result.warnings.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildWarnings(context, result),
        ],
        if (!result.hasRecords) ...[
          const SizedBox(height: 16),
          Center(child: Text(l.dnsNoRecords)),
        ],
        _buildRecordSection(context, l.dnsAnswerSection, result.answers),
        _buildRecordSection(context, l.dnsAuthoritySection, result.authority),
        _buildRecordSection(context, l.dnsAdditionalSection, result.additional),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: context.appLocalizations.dnsDiagnostics,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth > 960
              ? 960.0
              : constraints.maxWidth;
          return Center(
            child: SizedBox(
              width: width,
              height: constraints.maxHeight,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  context.contentTopPadding,
                  16,
                  24 + context.bottomInset,
                ),
                children: [
                  _buildQueryCard(context),
                  const SizedBox(height: 16),
                  _buildResult(context),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
