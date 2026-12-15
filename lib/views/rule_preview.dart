import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/features/connection/rule_preview_text.dart';
import 'package:fl_clash/features/connection/tracker_texts.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

String? rulePreviewSourceAddress(String value) {
  final ip = value.trim();
  return ip.length <= 45 && !ip.contains('[') && isCidr('$ip/0') ? ip : null;
}

final _controlCharacters = RegExp(r'[\x00-\x1f\x7f-\x9f]');

class RulePreviewView extends ConsumerStatefulWidget {
  final String initialHost;
  final int initialPort;
  final String initialNetwork;
  final String initialDestinationIP;
  final String initialProcess;
  final String initialSourceIP;
  final int? initialSourcePort;
  final String initialProcessPath;
  final ConnectionRuleMatch? originalMatch;

  const RulePreviewView({
    super.key,
    this.initialHost = '',
    this.initialPort = 443,
    this.initialNetwork = 'tcp',
    this.initialDestinationIP = '',
    this.initialProcess = '',
    this.initialSourceIP = '',
    this.initialSourcePort,
    this.initialProcessPath = '',
    this.originalMatch,
  });

  @override
  ConsumerState<RulePreviewView> createState() => _RulePreviewViewState();
}

class _RulePreviewViewState extends ConsumerState<RulePreviewView> {
  late final _host = TextEditingController(text: widget.initialHost);
  late final _port = TextEditingController(text: widget.initialPort.toString());
  late final _ip = TextEditingController(text: widget.initialDestinationIP);
  late final _process = TextEditingController(text: widget.initialProcess);
  late final _sourceIP = TextEditingController(text: widget.initialSourceIP);
  late final _sourcePort = TextEditingController(
    text: widget.initialSourcePort?.toString() ?? '',
  );
  late final _processPath = TextEditingController(
    text: widget.initialProcessPath,
  );
  late bool _showAdvanced =
      widget.initialSourceIP.isNotEmpty ||
      widget.initialSourcePort != null ||
      widget.initialProcessPath.isNotEmpty;
  late String _network = widget.initialNetwork.toLowerCase() == 'udp'
      ? 'udp'
      : 'tcp';
  late bool _capturedIP = widget.initialDestinationIP.isNotEmpty;
  int _revision = 0;
  bool _busy = false;
  CoreRulePreview? _result;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _ip.dispose();
    _process.dispose();
    _sourceIP.dispose();
    _sourcePort.dispose();
    _processPath.dispose();
    super.dispose();
  }

  bool get _originalInput =>
      _host.text.trim() == widget.initialHost.trim() &&
      _port.text.trim() == widget.initialPort.toString() &&
      _network == widget.initialNetwork.toLowerCase() &&
      _ip.text.trim() == widget.initialDestinationIP.trim() &&
      _process.text.trim() == widget.initialProcess.trim() &&
      _sourceIP.text.trim() == widget.initialSourceIP.trim() &&
      _sourcePort.text.trim() == (widget.initialSourcePort?.toString() ?? '') &&
      _processPath.text == widget.initialProcessPath;

  void _invalidate() {
    _revision++;
    _result = null;
    _error = null;
    _busy = false;
  }

  void _routeChanged() {
    if (_result != null || _error != null || _busy) {
      setState(_invalidate);
    }
  }

  Future<void> _run() async {
    final l = context.appLocalizations;
    final host = _host.text.trim();
    if (host.isEmpty || _busy) return;
    final port = int.tryParse(_port.text.trim(), radix: 10);
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = l.rulePreviewInvalidPort);
      return;
    }
    final ip = InternetAddress.tryParse(host) == null ? _ip.text.trim() : '';
    final process = _process.text.trim();
    final sourceIP = rulePreviewSourceAddress(_sourceIP.text);
    final sourcePortText = _sourcePort.text.trim();
    final sourcePort = int.tryParse(sourcePortText, radix: 10);
    final path = _processPath.text;
    final processPath = path.trim().isEmpty ? null : path;
    String? inputError;
    if (_sourceIP.text.trim().isNotEmpty && sourceIP == null) {
      inputError = l.rulePreviewInvalidSourceIp;
    } else if (sourcePortText.isNotEmpty &&
        (sourcePort == null || sourcePort < 1 || sourcePort > 65535)) {
      inputError = l.rulePreviewInvalidSourcePort;
    } else if (path.length > 4096 ||
        _controlCharacters.hasMatch(path) ||
        utf8.encode(path).length > 4096) {
      inputError = l.rulePreviewInvalidProcessPath;
    }
    if (inputError != null) {
      setState(() {
        _showAdvanced = true;
        _error = inputError;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await ref
          .read(coreHandlerProvider)
          .previewRule(
            host: host,
            port: port,
            network: _network,
            destinationIP: ip.isEmpty ? null : ip,
            process: process.isEmpty ? null : process,
            sourceIP: sourceIP,
            sourcePort: sourcePort,
            processPath: processPath,
          );
      if (!mounted || revision != _revision) return;
      setState(() {
        _result = result;
        _busy = false;
        if (result.status == RulePreviewStatus.incomplete &&
            (result.reason == RulePreviewReason.sourceIP ||
                result.reason == RulePreviewReason.sourcePort ||
                result.reason == RulePreviewReason.processPath)) {
          _showAdvanced = true;
        }
      });
    } catch (error) {
      if (!mounted || revision != _revision) return;
      setState(() {
        if (error case CoreMethodException(
          code: 'unsupported_preview_inputs',
        )) {
          _showAdvanced = true;
        }
        _error = switch (error) {
          CoreMethodException(code: 'not_implemented') =>
            l.rulePreviewUnsupportedCore,
          CoreMethodException(code: 'unsupported_preview_inputs') =>
            l.rulePreviewUnsupportedInputs,
          _ => userFacingErrorMessage(error, l),
        };
        _busy = false;
      });
    }
  }

  Widget _form(BuildContext context) {
    final l = context.appLocalizations;
    void edited(String _) => setState(_invalidate);
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.rulePreviewInputHint,
              style: AppTextStyle.footnote.of(context),
            ),
            Text(l.dnsQueryName, style: context.listSubtitleStyle),
            TextField(
              key: const ValueKey('rule-preview-host'),
              controller: _host,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(hintText: 'example.com'),
              onChanged: (value) {
                if (_capturedIP && value.trim() != widget.initialHost.trim()) {
                  _ip.clear();
                  _capturedIP = false;
                }
                edited(value);
              },
            ),
            if (InternetAddress.tryParse(_host.text.trim()) == null) ...[
              Text(
                l.rulePreviewDestinationIp,
                style: context.listSubtitleStyle,
              ),
              TextField(
                key: const ValueKey('rule-preview-ip'),
                controller: _ip,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(hintText: '192.0.2.1'),
                onChanged: (value) {
                  _capturedIP = false;
                  edited(value);
                },
              ),
            ],
            Text(l.rulePreviewProcess, style: context.listSubtitleStyle),
            TextField(
              key: const ValueKey('rule-preview-process'),
              controller: _process,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              onChanged: edited,
            ),
            Text(l.port, style: context.listSubtitleStyle),
            TextField(
              key: const ValueKey('rule-preview-port'),
              controller: _port,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textInputAction: TextInputAction.done,
              onChanged: edited,
              onSubmitted: (_) => unawaited(_run()),
            ),
            Text(l.protocol, style: context.listSubtitleStyle),
            SegmentedControl<String>(
              size: TonalButtonSize.compact,
              segments: const [('tcp', 'TCP'), ('udp', 'UDP')],
              value: _network,
              onChanged: (value) => setState(() {
                _invalidate();
                _network = value;
              }),
            ),
            Semantics(
              expanded: _showAdvanced,
              child: TextButton.icon(
                key: const ValueKey('rule-preview-advanced'),
                onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
                icon: GlyphIcon(
                  _showAdvanced ? AppGlyphs.chevronUp : AppGlyphs.chevronDown,
                  size: 18,
                ),
                label: Text(l.rulePreviewAdvancedInputs),
              ),
            ),
            if (_showAdvanced) ...[
              Text(l.rulePreviewSourceIp, style: context.listSubtitleStyle),
              TextField(
                key: const ValueKey('rule-preview-source-ip'),
                controller: _sourceIP,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                onChanged: edited,
              ),
              Text(l.rulePreviewSourcePort, style: context.listSubtitleStyle),
              TextField(
                key: const ValueKey('rule-preview-source-port'),
                controller: _sourcePort,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                onChanged: edited,
              ),
              Text(l.rulePreviewProcessPath, style: context.listSubtitleStyle),
              TextField(
                key: const ValueKey('rule-preview-process-path'),
                controller: _processPath,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onChanged: edited,
                onSubmitted: (_) => unawaited(_run()),
              ),
            ],
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                key: const ValueKey('rule-preview-run'),
                onPressed: _busy || _host.text.trim().isEmpty
                    ? null
                    : () => unawaited(_run()),
                icon: _busy
                    ? const ActivityIndicator(size: 18)
                    : const GlyphIcon(AppGlyphs.rules, size: 18, fill: 1),
                label: Text(l.preview),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(coreStatusProvider, (_, _) => _routeChanged());
    ref.listen(
      routeTrackerProvider.select((s) => (s.coreEpoch, s.routeVersion)),
      (_, _) => _routeChanged(),
      weak: true,
    );
    ref.listen(activeRulesProvider, (previous, next) {
      if (previous != null && !previous.isLoading && next.isLoading) {
        _routeChanged();
      }
    }, weak: true);
    final l = context.appLocalizations;
    return Scaffold(
      title: l.rulePreview,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: context.listInsets.page(
              top: context.contentTopPadding,
              bottom: 24 + context.bottomInset,
            ),
            children: [
              _form(context),
              if (_error case final error?)
                generateSection(
                  title: l.error,
                  items: [
                    DetailRow.stacked(title: l.rulePreview, value: error),
                  ],
                ),
              if (_result case final result?) _PreviewResult(result),
              if (widget.originalMatch case final original? when _originalInput)
                generateSection(
                  title: l.rulePreviewOriginalRequest,
                  items: [
                    DetailRow.stacked(
                      title: l.ruleTarget,
                      value: original.target,
                      copyable: true,
                    ),
                    ..._ruleEvidence(l, original),
                  ],
                ),
              if (_result case final result?
                  when result.trace.isNotEmpty || result.traceTruncated)
                _RuleTraceSection(result),
            ],
          ),
        ),
      ),
    );
  }
}

List<Widget> _ruleEvidence(AppLocalizations l, ConnectionRuleMatch match) => [
  DetailRow.stacked(
    title: matchedRulePosition(l, match),
    value: ruleConditionText(match.type, match.payload),
    copyable: true,
  ),
  if (matchedProfileLocation(l, match) case final location?)
    DecorationListItem(title: Text(location)),
  if (match.entry case final entry?)
    DetailRow.stacked(
      title: l.connectionMatchedRuleSetEntry,
      value: ruleConditionText(entry.type, entry.payload),
      copyable: true,
    ),
];

class _RuleTraceSection extends StatelessWidget {
  final CoreRulePreview result;

  const _RuleTraceSection(this.result);

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final insets = context.listInsets;
    return generateSection(
      title: rulePreviewTraceTitle(l, result),
      actions: [
        if (result.trace.isNotEmpty)
          IconButtonData(
            glyph: AppGlyphs.copy,
            tooltip: l.copy,
            onPressed: () => dialogs.copy(rulePreviewTraceText(l, result)),
          ),
      ],
      items: [
        for (final step in result.trace)
          DecorationListItem(
            contentPadding: EdgeInsetsDirectional.only(
              start: insets.leading + step.depth.clamp(0, 6) * 8.0,
              end: insets.leading,
            ),
            title: Text(
              ruleConditionText(step.type, step.payload),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(rulePreviewStepCaption(l, step)),
          ),
        if (result.traceTruncated)
          DecorationListItem(title: Text(l.rulePreviewTraceLimited)),
      ],
    );
  }
}

class _PreviewResult extends StatelessWidget {
  final CoreRulePreview result;

  const _PreviewResult(this.result);

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final match = result.ruleMatch;
    return generateSection(
      title: l.rulePreviewCurrentConfig,
      items: [
        if (rulePreviewStatusText(l, result) case final status?)
          DecorationListItem(
            title: Text(status),
            leading: result.status == RulePreviewStatus.incomplete
                ? GlyphIcon(
                    AppGlyphs.warning,
                    color: context.colorScheme.warning,
                  )
                : null,
          ),
        if (result.ruleIndex case final index?
            when result.status == RulePreviewStatus.incomplete &&
                result.ruleType != null)
          DecorationListItem(
            title: Text(l.rulePreviewStoppedAt(index + 1, result.ruleType!)),
          ),
        if (result.policy case final policy?)
          DetailRow.stacked(
            title: result.status == RulePreviewStatus.incomplete
                ? l.rulePreviewCandidate
                : l.ruleTarget,
            value: policy,
            copyable: true,
          ),
        if (match != null) ..._ruleEvidence(l, match),
        if (result.hops.isNotEmpty)
          DetailRow.stacked(
            title: l.rulePreviewPolicyPath,
            value: result.hops
                .map((hop) => '${hop.name} (${hop.type})')
                .join(' → '),
            copyable: true,
          ),
      ],
    );
  }
}
