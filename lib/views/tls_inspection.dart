import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TlsInspectionView extends ConsumerStatefulWidget {
  const TlsInspectionView({super.key});

  @override
  ConsumerState<TlsInspectionView> createState() => _TlsInspectionViewState();
}

class _TlsInspectionViewState extends ConsumerState<TlsInspectionView> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        unawaited(ref.read(tlsInspectionProvider.notifier).reload());
      }
    });
  }

  String _authorityStateLabel(String state) {
    final l = context.appLocalizations;
    return switch (state) {
      'ready' => l.tlsInspectionStateReady,
      'missing' => l.tlsInspectionStateMissing,
      'unavailable' => l.tlsInspectionStateUnavailable,
      _ => l.tlsInspectionStateAttention,
    };
  }

  String _errorCodeLabel(String code) {
    final l = context.appLocalizations;
    return switch (code) {
      'core_disconnected' ||
      'transport_disconnected' ||
      'transport_error' => l.tlsInspectionErrorCoreDisconnected,
      'authority_not_ready' ||
      'authority_export_invalid' => l.tlsInspectionErrorAuthorityNotReady,
      'domain_too_broad' ||
      'policy_rule_invalid' => l.tlsInspectionErrorDomainTooBroad,
      'ip_not_supported' => l.tlsInspectionErrorIpUnsupported,
      'rule_limit_reached' => l.tlsInspectionErrorRuleLimit,
      'safety_requirements_incomplete' => l.tlsInspectionErrorRequirements,
      'policy_invalid' => l.tlsInspectionErrorInvalidPolicy,
      _ => code,
    };
  }

  String _errorLabel(Object error) {
    return switch (error) {
      TlsInspectionPolicyException(:final code) => _errorCodeLabel(code),
      CoreMethodException(:final code, :final message) =>
        _errorCodeLabel(code) == code ? message : _errorCodeLabel(code),
      _ => compactError(error),
    };
  }

  Future<T?> _run<T>(
    Future<T> Function() action, {
    String? successMessage,
  }) async {
    setState(() => _error = null);
    try {
      final result = await action();
      if (mounted && successMessage != null) {
        dialogs.showBanner(successMessage, level: BannerLevel.success);
      }
      return result;
    } catch (error, stackTrace) {
      commonPrint.log(
        'TLS inspection foundation action failed: '
        '${compactError(error)}, $stackTrace',
        logLevel: coreFailureLogLevel(error),
      );
      if (mounted) {
        setState(() => _error = error);
      }
      return null;
    }
  }

  Future<void> _createAuthority() async {
    await _run(ref.read(tlsInspectionProvider.notifier).ensureAuthority);
  }

  Future<void> _rotateAuthority() async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l.tlsInspectionRotateAuthority,
      message: TextSpan(text: l.tlsInspectionRotateConfirm),
      destructive: true,
      confirmText: l.tlsInspectionRotateAuthority,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _run(ref.read(tlsInspectionProvider.notifier).rotateAuthority);
  }

  Future<void> _deleteAuthority() async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l.tlsInspectionDeleteAuthority,
      message: TextSpan(text: l.tlsInspectionDeleteConfirm),
      destructive: true,
      confirmText: l.delete,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _run(ref.read(tlsInspectionProvider.notifier).deleteAuthority);
  }

  Future<void> _exportCertificate() async {
    final l = context.appLocalizations;
    final value = await _run(
      ref.read(tlsInspectionProvider.notifier).exportCertificate,
    );
    if (value == null || !mounted) {
      return;
    }
    final uri = await picker.saveFile(
      value.fileName,
      Uint8List.fromList(utf8.encode(value.pem)),
    );
    if (uri != null && mounted) {
      dialogs.showBanner(
        l.tlsInspectionCertificateExported,
        level: BannerLevel.success,
      );
    }
  }

  Future<void> _copyFingerprint(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      dialogs.showBanner(
        context.appLocalizations.copySuccess,
        level: BannerLevel.success,
      );
    }
  }

  Future<void> _acknowledgeRisk() async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l.tlsInspectionRisk,
      message: TextSpan(text: l.tlsInspectionRiskDesc),
      confirmText: l.tlsInspectionAcknowledgeRisk,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _run(ref.read(tlsInspectionProvider.notifier).acknowledgeRisk);
  }

  Future<void> _confirmTrust() async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l.tlsInspectionTrust,
      message: TextSpan(text: l.tlsInspectionTrustDesc),
      confirmText: l.tlsInspectionConfirmTrust,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _run(ref.read(tlsInspectionProvider.notifier).confirmManualTrust);
  }

  Future<void> _addRule({
    required bool exclusion,
    required TlsInspectionRuleScope scope,
  }) async {
    final l = context.appLocalizations;
    final input = await dialogs.showCommonDialog<String>(
      child: InputDialog(
        title: scope == TlsInspectionRuleScope.exact
            ? l.tlsInspectionAddExact
            : l.tlsInspectionAddSubdomains,
        value: '',
        hintText: l.tlsInspectionDomainPrompt,
        maxLength: 2048,
        validator: (value) =>
            value?.trim().isEmpty == true ? l.emptyTip(l.domain) : null,
      ),
    );
    if (input == null || !mounted) {
      return;
    }
    await _run(
      () => ref
          .read(tlsInspectionProvider.notifier)
          .addRule(exclusion: exclusion, input: input, scope: scope),
    );
  }

  Widget _foundationCard() {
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
              AppGlyphs.lock,
              color: context.colorScheme.primary,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.tlsInspectionFoundation,
                    style: AppTextStyle.headline.of(context, emphasized: true),
                  ),
                  const SizedBox(height: 6),
                  Text(l.tlsInspectionFoundationDesc),
                  const SizedBox(height: 10),
                  Text(
                    l.tlsInspectionInactiveNotice,
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: context.colorScheme.warning),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(label, style: context.listCaptionStyle),
          ),
          const SizedBox(width: 12),
          Expanded(child: SelectableText(value)),
          ?trailing,
        ],
      ),
    );
  }

  Widget _authorityCard(TlsInspectionState state) {
    final l = context.appLocalizations;
    final authority = state.authority;
    final disabled = state.loading || state.busy;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l.tlsInspectionAuthority,
                    style: AppTextStyle.headline.of(context, emphasized: true),
                  ),
                ),
                TonalChip(
                  label: _authorityStateLabel(authority.state),
                  color: authority.validNow
                      ? context.colorScheme.successContainer
                      : context.colorScheme.surfaceContainerHighest,
                  foregroundColor: authority.validNow
                      ? context.colorScheme.onSuccessContainer
                      : context.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
            if (state.loading) ...[
              const SizedBox(height: 20),
              const Center(child: ActivityIndicator(size: 28)),
            ] else ...[
              if (authority.exists) ...[
                const SizedBox(height: 12),
                _detailRow(
                  l.tlsInspectionFingerprint,
                  authority.fingerprintSha256,
                  trailing: authority.fingerprintSha256.isEmpty
                      ? null
                      : IconButton(
                          tooltip: l.copy,
                          onPressed: () => unawaited(
                            _copyFingerprint(authority.fingerprintSha256),
                          ),
                          icon: const GlyphIcon(AppGlyphs.copy),
                        ),
                ),
                _detailRow(l.tlsInspectionAlgorithm, authority.algorithm),
                _detailRow(
                  l.tlsInspectionValidUntil,
                  authority.notAfter?.showFull ?? '-',
                ),
                _detailRow(
                  l.tlsInspectionPrivateKeyProtected,
                  authority.keyPermissionsRestricted ? l.enabled : l.disabled,
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (authority.state == 'missing')
                    FilledButton.icon(
                      key: const ValueKey('tls-create-authority'),
                      onPressed: disabled
                          ? null
                          : () => unawaited(_createAuthority()),
                      icon: const GlyphIcon(AppGlyphs.key, size: 18, fill: 1),
                      label: Text(l.tlsInspectionCreateAuthority),
                    )
                  else ...[
                    OutlinedButton.icon(
                      key: const ValueKey('tls-export-authority'),
                      onPressed: disabled || !authority.validNow
                          ? null
                          : () => unawaited(_exportCertificate()),
                      icon: const GlyphIcon(AppGlyphs.export, size: 18),
                      label: Text(l.tlsInspectionExportCertificate),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('tls-rotate-authority'),
                      onPressed: disabled
                          ? null
                          : () => unawaited(_rotateAuthority()),
                      icon: const GlyphIcon(AppGlyphs.sync, size: 18),
                      label: Text(l.tlsInspectionRotateAuthority),
                    ),
                    TextButton.icon(
                      key: const ValueKey('tls-delete-authority'),
                      onPressed: disabled
                          ? null
                          : () => unawaited(_deleteAuthority()),
                      icon: const GlyphIcon(AppGlyphs.delete, size: 18),
                      label: Text(l.tlsInspectionDeleteAuthority),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _safetyCard(TlsInspectionState state) {
    final l = context.appLocalizations;
    final disabled = state.loading || state.busy;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Column(
        children: [
          ListRow(
            leading: GlyphIcon(
              state.policy.riskAcknowledged
                  ? AppGlyphs.checkCircle
                  : AppGlyphs.warning,
              color: state.policy.riskAcknowledged
                  ? context.colorScheme.primary
                  : context.colorScheme.warning,
            ),
            title: Text(l.tlsInspectionRisk),
            subtitle: Text(l.tlsInspectionRiskDesc),
            trailing: state.policy.riskAcknowledged
                ? null
                : TextButton(
                    onPressed: disabled
                        ? null
                        : () => unawaited(_acknowledgeRisk()),
                    child: Text(l.tlsInspectionAcknowledgeRisk),
                  ),
          ),
          const Divider(height: 0),
          ListRow(
            leading: GlyphIcon(
              state.manualTrustConfirmed
                  ? AppGlyphs.checkCircle
                  : AppGlyphs.lock,
              color: state.manualTrustConfirmed
                  ? context.colorScheme.primary
                  : context.colorScheme.onSurfaceVariant,
            ),
            title: Text(l.tlsInspectionTrust),
            subtitle: Text(l.tlsInspectionTrustDesc),
            trailing: state.manualTrustConfirmed
                ? TextButton(
                    onPressed: disabled
                        ? null
                        : () => unawaited(
                            _run(
                              ref
                                  .read(tlsInspectionProvider.notifier)
                                  .clearManualTrust,
                            ),
                          ),
                    child: Text(l.tlsInspectionClearTrust),
                  )
                : TextButton(
                    onPressed: disabled || !state.authority.validNow
                        ? null
                        : () => unawaited(_confirmTrust()),
                    child: Text(l.tlsInspectionConfirmTrust),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _ruleCard({
    required TlsInspectionState state,
    required bool exclusion,
  }) {
    final l = context.appLocalizations;
    final rules = exclusion ? state.policy.exclusions : state.policy.allowlist;
    final disabled = state.loading || state.busy;
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                exclusion
                    ? l.tlsInspectionExclusions
                    : l.tlsInspectionAllowlist,
                style: AppTextStyle.headline.of(context, emphasized: true),
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                exclusion
                    ? l.tlsInspectionExclusionsDesc
                    : l.tlsInspectionAllowlistDesc,
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: disabled
                        ? null
                        : () => unawaited(
                            _addRule(
                              exclusion: exclusion,
                              scope: TlsInspectionRuleScope.exact,
                            ),
                          ),
                    icon: const GlyphIcon(AppGlyphs.addCircle, size: 18),
                    label: Text(l.tlsInspectionAddExact),
                  ),
                  OutlinedButton.icon(
                    onPressed: disabled
                        ? null
                        : () => unawaited(
                            _addRule(
                              exclusion: exclusion,
                              scope: TlsInspectionRuleScope.subdomains,
                            ),
                          ),
                    icon: const GlyphIcon(AppGlyphs.addCircle, size: 18),
                    label: Text(l.tlsInspectionAddSubdomains),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (rules.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  l.tlsInspectionNoRules,
                  textAlign: TextAlign.center,
                  style: context.listCaptionStyle,
                ),
              )
            else
              for (var index = 0; index < rules.length; index++) ...[
                if (index > 0) const Divider(height: 0),
                ListRow(
                  title: SelectableText(rules[index].host),
                  subtitle: Text(
                    rules[index].scope == TlsInspectionRuleScope.exact
                        ? l.tlsInspectionExactScope
                        : l.tlsInspectionSubdomainScope,
                  ),
                  trailing: IconButton(
                    tooltip: l.remove,
                    onPressed: disabled
                        ? null
                        : () => unawaited(
                            _run(
                              () => ref
                                  .read(tlsInspectionProvider.notifier)
                                  .removeRule(
                                    exclusion: exclusion,
                                    rule: rules[index],
                                  ),
                            ),
                          ),
                    icon: const GlyphIcon(AppGlyphs.delete),
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }

  Widget _requirementRow(String label, bool complete) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          GlyphIcon(
            complete ? AppGlyphs.checkCircle : AppGlyphs.info,
            size: 20,
            color: complete
                ? context.colorScheme.primary
                : context.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label)),
        ],
      ),
    );
  }

  Widget _preparedCard(TlsInspectionState state) {
    final l = context.appLocalizations;
    final prerequisites = state.policy.canPrepareWith(state.authority);
    final disabled =
        state.loading || state.busy || (!state.prepared && !prerequisites);
    return Card(
      inert: true,
      radius: AppCorner.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.tlsInspectionPrepared,
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(l.tlsInspectionPreparedDesc),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Switch(
                  value: state.prepared,
                  semanticLabel: l.tlsInspectionPrepared,
                  onChanged: disabled
                      ? null
                      : (value) => unawaited(
                          _run(
                            () => ref
                                .read(tlsInspectionProvider.notifier)
                                .setPrepared(value),
                          ),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _requirementRow(
              l.tlsInspectionRequirementAuthority,
              state.authority.validNow,
            ),
            _requirementRow(
              l.tlsInspectionRequirementRisk,
              state.policy.riskAcknowledged,
            ),
            _requirementRow(
              l.tlsInspectionRequirementTrust,
              state.manualTrustConfirmed,
            ),
            _requirementRow(
              l.tlsInspectionRequirementAllowlist,
              state.policy.allowlist.isNotEmpty,
            ),
            if (state.policy.prepared)
              _requirementRow(
                l.tlsInspectionRequirementRules,
                state.rulesValidated,
              ),
            const SizedBox(height: 10),
            Text(
              l.tlsInspectionPrepareNotRuntime,
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(color: context.colorScheme.warning),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard(TlsInspectionState state) {
    final error = _error;
    final code = state.errorCode;
    if (error == null && code.isEmpty) {
      return const SizedBox.shrink();
    }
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
                    context.appLocalizations.tlsInspectionActionFailed,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    error != null ? _errorLabel(error) : _errorCodeLabel(code),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(tlsInspectionProvider);
    return Scaffold(
      title: context.appLocalizations.tlsInspectionFoundation,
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
                  _foundationCard(),
                  const SizedBox(height: 12),
                  _errorCard(state),
                  if (_error != null || state.errorCode.isNotEmpty)
                    const SizedBox(height: 12),
                  _authorityCard(state),
                  const SizedBox(height: 12),
                  _safetyCard(state),
                  const SizedBox(height: 12),
                  _ruleCard(state: state, exclusion: false),
                  const SizedBox(height: 12),
                  _ruleCard(state: state, exclusion: true),
                  const SizedBox(height: 12),
                  _preparedCard(state),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
