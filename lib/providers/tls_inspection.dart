import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract interface class TlsInspectionPolicyStore {
  Future<TlsInspectionPolicy> load();

  Future<void> save(TlsInspectionPolicy value);
}

class PreferencesTlsInspectionPolicyStore implements TlsInspectionPolicyStore {
  const PreferencesTlsInspectionPolicyStore();

  @override
  Future<TlsInspectionPolicy> load() async {
    final raw = await preferences.getTlsInspectionPolicyMap();
    return raw == null
        ? const TlsInspectionPolicy()
        : TlsInspectionPolicy.fromJson(raw);
  }

  @override
  Future<void> save(TlsInspectionPolicy value) {
    return preferences.saveTlsInspectionPolicyMap(value.toJson());
  }
}

final tlsInspectionPolicyStoreProvider = Provider<TlsInspectionPolicyStore>(
  (ref) => const PreferencesTlsInspectionPolicyStore(),
);

class TlsInspectionPolicyException implements Exception {
  final String code;
  final String message;

  const TlsInspectionPolicyException(this.code, this.message);

  @override
  String toString() => 'TlsInspectionPolicyException($code, $message)';
}

class TlsInspectionState {
  final bool loading;
  final bool busy;
  final bool rulesValidated;
  final TlsInspectionPolicy policy;
  final TlsInspectionAuthorityStatus authority;
  final String errorCode;
  final int revision;

  const TlsInspectionState({
    this.loading = false,
    this.busy = false,
    this.rulesValidated = false,
    this.policy = const TlsInspectionPolicy(),
    this.authority = const TlsInspectionAuthorityStatus(),
    this.errorCode = '',
    this.revision = 0,
  });

  TlsInspectionState copyWith({
    bool? loading,
    bool? busy,
    bool? rulesValidated,
    TlsInspectionPolicy? policy,
    TlsInspectionAuthorityStatus? authority,
    String? errorCode,
    int? revision,
  }) {
    return TlsInspectionState(
      loading: loading ?? this.loading,
      busy: busy ?? this.busy,
      rulesValidated: rulesValidated ?? this.rulesValidated,
      policy: policy ?? this.policy,
      authority: authority ?? this.authority,
      errorCode: errorCode ?? this.errorCode,
      revision: revision ?? this.revision,
    );
  }

  bool get manualTrustConfirmed => policy.manuallyTrusts(authority);

  bool get prepared =>
      policy.prepared && rulesValidated && policy.canPrepareWith(authority);
}

class TlsInspectionNotifier extends Notifier<TlsInspectionState> {
  Future<void>? _loadOperation;
  Future<void> _operationTail = Future<void>.value();

  @override
  TlsInspectionState build() {
    ref.listen(coreStatusProvider, (previous, next) {
      if (next == CoreStatus.connected) {
        unawaited(reload());
        return;
      }
      state = state.copyWith(
        loading: false,
        busy: false,
        rulesValidated: false,
        authority: const TlsInspectionAuthorityStatus(
          state: 'unavailable',
          issue: 'core-disconnected',
        ),
        revision: state.revision + 1,
      );
    });
    return const TlsInspectionState();
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _operationTail.catchError((_) {});
    _operationTail = previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<TlsInspectionAuthorityStatus> _readAuthority() async {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return const TlsInspectionAuthorityStatus(
        state: 'unavailable',
        issue: 'core-disconnected',
      );
    }
    return ref.read(coreHandlerProvider).getTlsInspectionAuthorityStatus();
  }

  Future<void> _validatePolicyRules(TlsInspectionPolicy policy) async {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      throw const TlsInspectionPolicyException(
        'core_disconnected',
        'The Core must be connected to validate inspection domains.',
      );
    }
    final rules = <String, TlsInspectionDomainRule>{
      for (final rule in [...policy.allowlist, ...policy.exclusions])
        rule.identity: rule,
    }.values.toList(growable: false);
    const batchSize = 8;
    for (var offset = 0; offset < rules.length; offset += batchSize) {
      final end = (offset + batchSize).clamp(0, rules.length);
      final batch = rules.sublist(offset, end);
      final analyses = await Future.wait(
        batch.map(
          (rule) => ref.read(coreHandlerProvider).analyzeDomain(rule.host),
        ),
      );
      for (var index = 0; index < batch.length; index++) {
        final rule = batch[index];
        final analysis = analyses[index];
        final valid =
            !analysis.isIP &&
            analysis.hasRegistrableDomain &&
            analysis.normalizedHost == rule.host &&
            analysis.normalizedHost != analysis.publicSuffix;
        if (!valid) {
          throw TlsInspectionPolicyException(
            'policy_rule_invalid',
            'The inspection policy contains an unsafe domain rule: '
                '${rule.host}',
          );
        }
      }
    }
  }

  Future<void> reload() {
    final active = _loadOperation;
    if (active != null) {
      return active;
    }
    state = state.copyWith(
      loading: true,
      errorCode: '',
      revision: state.revision + 1,
    );
    final operation = _serialize(() async {
      try {
        var policy = await ref.read(tlsInspectionPolicyStoreProvider).load();
        final authority = await _readAuthority();
        var rulesValidated = false;
        var changed = false;
        var errorCode = '';
        final authorityChecked = authority.issue != 'core-disconnected';
        final staleTrust =
            authorityChecked &&
            policy.manuallyTrustedFingerprint.isNotEmpty &&
            !policy.manuallyTrusts(authority);
        if (staleTrust ||
            (authorityChecked &&
                policy.prepared &&
                !policy.canPrepareWith(authority))) {
          policy = policy.copyWith(
            prepared: false,
            clearManualTrust: staleTrust,
            updatedAt: DateTime.now().toUtc(),
          );
          changed = true;
        }
        if (authorityChecked && policy.prepared) {
          try {
            await _validatePolicyRules(policy);
            rulesValidated = true;
          } catch (error, stackTrace) {
            errorCode = _errorCode(error);
            commonPrint.log(
              'TLS inspection policy validation failed: '
              '${compactError(error)}, $stackTrace',
              logLevel: coreFailureLogLevel(error),
            );
            policy = policy.copyWith(
              prepared: false,
              updatedAt: DateTime.now().toUtc(),
            );
            changed = true;
          }
        }
        if (changed) {
          await ref.read(tlsInspectionPolicyStoreProvider).save(policy);
        }
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          loading: false,
          policy: policy,
          authority: authority,
          rulesValidated: rulesValidated,
          errorCode: errorCode,
          revision: state.revision + 1,
        );
      } catch (error, stackTrace) {
        commonPrint.log(
          'TLS inspection foundation reload failed: '
          '${compactError(error)}, $stackTrace',
          logLevel: coreFailureLogLevel(error),
        );
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          loading: false,
          errorCode: _errorCode(error),
          revision: state.revision + 1,
        );
      } finally {
        _loadOperation = null;
      }
    });
    _loadOperation = operation;
    return operation;
  }

  Future<void> ensureAuthority() {
    return _authorityOperation(
      action: () =>
          ref.read(coreHandlerProvider).ensureTlsInspectionAuthority(),
    );
  }

  Future<void> rotateAuthority() {
    return _authorityOperation(
      clearTrust: true,
      action: () =>
          ref.read(coreHandlerProvider).rotateTlsInspectionAuthority(),
    );
  }

  Future<void> deleteAuthority() {
    return _authorityOperation(
      clearTrust: true,
      action: () async {
        final deleted = await ref
            .read(coreHandlerProvider)
            .deleteTlsInspectionAuthority();
        if (!deleted) {
          throw const CoreMethodException(
            code: 'authority_delete_failed',
            message: 'Core did not confirm authority deletion.',
          );
        }
        return const TlsInspectionAuthorityStatus(state: 'missing');
      },
    );
  }

  Future<void> _authorityOperation({
    required Future<TlsInspectionAuthorityStatus> Function() action,
    bool clearTrust = false,
  }) {
    return _serialize(() async {
      if (ref.read(coreStatusProvider) != CoreStatus.connected) {
        throw const TlsInspectionPolicyException(
          'core_disconnected',
          'The Core must be connected to manage the local authority.',
        );
      }
      state = state.copyWith(
        busy: true,
        errorCode: '',
        revision: state.revision + 1,
      );
      try {
        final authority = await action();
        final staleTrust =
            state.policy.manuallyTrustedFingerprint.isNotEmpty &&
            !state.policy.manuallyTrusts(authority);
        final invalidate = clearTrust || staleTrust;
        final policy = invalidate
            ? state.policy.copyWith(
                prepared: false,
                clearManualTrust: true,
                updatedAt: DateTime.now().toUtc(),
              )
            : state.policy;
        if (invalidate) {
          await ref.read(tlsInspectionPolicyStoreProvider).save(policy);
        }
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          busy: false,
          authority: authority,
          policy: policy,
          rulesValidated: invalidate ? false : state.rulesValidated,
          errorCode: '',
          revision: state.revision + 1,
        );
      } catch (error, stackTrace) {
        commonPrint.log(
          'TLS inspection authority operation failed: '
          '${compactError(error)}, $stackTrace',
          logLevel: coreFailureLogLevel(error),
        );
        if (ref.mounted) {
          state = state.copyWith(
            busy: false,
            errorCode: _errorCode(error),
            revision: state.revision + 1,
          );
        }
        rethrow;
      }
    });
  }

  Future<TlsInspectionAuthorityExport> exportCertificate() {
    return _serialize(() async {
      final value = await ref
          .read(coreHandlerProvider)
          .exportTlsInspectionCertificate();
      if (!value.valid ||
          !state.authority.validNow ||
          value.fingerprintSha256 != state.authority.fingerprintSha256) {
        throw const TlsInspectionPolicyException(
          'authority_export_invalid',
          'Core returned an invalid or stale public certificate export.',
        );
      }
      return value;
    });
  }

  Future<TlsInspectionDomainRule> normalizeRule({
    required String input,
    required TlsInspectionRuleScope scope,
  }) async {
    final analysis = await ref.read(coreHandlerProvider).analyzeDomain(input);
    if (analysis.isIP) {
      throw const TlsInspectionPolicyException(
        'ip_not_supported',
        'Use a domain name instead of an IP address.',
      );
    }
    if (!analysis.hasRegistrableDomain ||
        analysis.normalizedHost == analysis.publicSuffix) {
      throw const TlsInspectionPolicyException(
        'domain_too_broad',
        'A registrable public domain is required.',
      );
    }
    return TlsInspectionDomainRule(host: analysis.normalizedHost, scope: scope);
  }

  Future<void> addRule({
    required bool exclusion,
    required String input,
    required TlsInspectionRuleScope scope,
  }) {
    return _serialize(() async {
      final rule = await normalizeRule(input: input, scope: scope);
      final current = exclusion
          ? state.policy.exclusions
          : state.policy.allowlist;
      if (current.any((item) => item == rule)) {
        return;
      }
      if (current.length >= tlsInspectionMaxRulesPerList) {
        throw const TlsInspectionPolicyException(
          'rule_limit_reached',
          'The inspection policy has reached its rule limit.',
        );
      }
      final next = exclusion
          ? state.policy.copyWith(
              exclusions: [...current, rule],
              prepared: false,
            )
          : state.policy.copyWith(
              allowlist: [...current, rule],
              prepared: false,
            );
      await _savePolicy(next, rulesValidated: false);
    });
  }

  Future<void> removeRule({
    required bool exclusion,
    required TlsInspectionDomainRule rule,
  }) {
    return _serialize(() async {
      final current = exclusion
          ? state.policy.exclusions
          : state.policy.allowlist;
      final nextRules = current.where((item) => item != rule).toList();
      final next = exclusion
          ? state.policy.copyWith(exclusions: nextRules, prepared: false)
          : state.policy.copyWith(allowlist: nextRules, prepared: false);
      await _savePolicy(next, rulesValidated: false);
    });
  }

  Future<void> acknowledgeRisk() {
    return _serialize(() async {
      await _savePolicy(
        state.policy.copyWith(
          acknowledgedRiskVersion: tlsInspectionRiskVersion,
        ),
      );
    });
  }

  Future<void> confirmManualTrust() {
    return _serialize(() async {
      final authority = state.authority;
      if (!authority.validNow || authority.fingerprintSha256.isEmpty) {
        throw const TlsInspectionPolicyException(
          'authority_not_ready',
          'Create a valid local authority before confirming trust.',
        );
      }
      await _savePolicy(
        state.policy.copyWith(
          manuallyTrustedFingerprint: authority.fingerprintSha256,
          manuallyTrustedAt: DateTime.now().toUtc(),
          prepared: false,
        ),
        rulesValidated: false,
      );
    });
  }

  Future<void> clearManualTrust() {
    return _serialize(() async {
      await _savePolicy(
        state.policy.copyWith(prepared: false, clearManualTrust: true),
        rulesValidated: false,
      );
    });
  }

  Future<void> setPrepared(bool value) {
    return _serialize(() async {
      if (!value) {
        await _savePolicy(
          state.policy.copyWith(prepared: false),
          rulesValidated: false,
        );
        return;
      }
      if (!state.policy.canPrepareWith(state.authority)) {
        throw const TlsInspectionPolicyException(
          'safety_requirements_incomplete',
          'Authority, trust confirmation, risk acknowledgement, and an '
              'allowlist are required.',
        );
      }
      await _validatePolicyRules(state.policy);
      await _savePolicy(
        state.policy.copyWith(prepared: true),
        rulesValidated: true,
      );
    });
  }

  Future<void> _savePolicy(
    TlsInspectionPolicy value, {
    bool? rulesValidated,
  }) async {
    final updated = value.copyWith(updatedAt: DateTime.now().toUtc());
    await ref.read(tlsInspectionPolicyStoreProvider).save(updated);
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      policy: updated,
      rulesValidated: rulesValidated ?? state.rulesValidated,
      errorCode: '',
      revision: state.revision + 1,
    );
  }

  String _errorCode(Object error) => switch (error) {
    final CoreMethodException value => value.code,
    final TlsInspectionPolicyException value => value.code,
    final FormatException _ => 'policy_invalid',
    _ => 'unexpected_error',
  };
}

final tlsInspectionProvider =
    NotifierProvider<TlsInspectionNotifier, TlsInspectionState>(
      TlsInspectionNotifier.new,
    );
