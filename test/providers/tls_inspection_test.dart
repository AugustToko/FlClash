import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/domain_analysis.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/tls_inspection.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/tls_inspection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

class _MemoryPolicyStore implements TlsInspectionPolicyStore {
  _MemoryPolicyStore(this.value);

  TlsInspectionPolicy value;
  final writes = <TlsInspectionPolicy>[];

  @override
  Future<TlsInspectionPolicy> load() async => value;

  @override
  Future<void> save(TlsInspectionPolicy next) async {
    value = next;
    writes.add(next);
  }
}

String _fingerprint(String byte) => List.filled(32, byte).join(':');

TlsInspectionAuthorityStatus _authority(String byte) {
  final now = DateTime.now().toUtc();
  return TlsInspectionAuthorityStatus(
    state: 'ready',
    ready: true,
    generation: byte.substring(0, 1).toLowerCase() * 32,
    fingerprintSha256: _fingerprint(byte),
    subject: 'CN=FlClash Local Inspection CA,O=FlClash',
    serialNumber: '01',
    notBefore: now.subtract(const Duration(minutes: 5)),
    notAfter: now.add(const Duration(days: 365)),
    createdAt: now,
    algorithm: 'ECDSA P-256 / SHA-256',
    keyStorage: 'app-data-file',
    keyPermissionsRestricted: true,
    trustState: 'unknown',
    trustCapability: 'manual-only',
    certificateFileName: 'flclash-local-inspection-ca.crt',
  );
}

CoreDomainAnalysis _analysis(String host) {
  if (host == 'com') {
    return const CoreDomainAnalysis(
      input: 'com',
      normalizedHost: 'com',
      isIP: false,
      publicSuffix: 'com',
      registrableDomain: '',
      icannSuffix: true,
    );
  }
  final labels = host.split('.');
  return CoreDomainAnalysis(
    input: host,
    normalizedHost: host,
    isIP: false,
    publicSuffix: labels.last,
    registrableDomain: labels.length >= 2
        ? labels.sublist(labels.length - 2).join('.')
        : '',
    icannSuffix: true,
  );
}

ProviderContainer _container(_MockCore core, _MemoryPolicyStore store) {
  final container = ProviderContainer(
    overrides: [
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      tlsInspectionPolicyStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

TlsInspectionPolicy _preparedPolicy(String fingerprint) {
  return TlsInspectionPolicy(
    prepared: true,
    acknowledgedRiskVersion: tlsInspectionRiskVersion,
    allowlist: const [
      TlsInspectionDomainRule(
        host: 'example.com',
        scope: TlsInspectionRuleScope.subdomains,
      ),
    ],
    manuallyTrustedFingerprint: fingerprint,
    manuallyTrustedAt: DateTime.now().toUtc(),
  );
}

void main() {
  late _MockCore core;

  setUp(() {
    core = _MockCore();
    when(() => core.analyzeDomain(any())).thenAnswer(
      (invocation) async =>
          _analysis(invocation.positionalArguments.single as String),
    );
  });

  test('reload revalidates a fully prepared policy', () async {
    final authority = _authority('AA');
    final store = _MemoryPolicyStore(
      _preparedPolicy(authority.fingerprintSha256),
    );
    when(
      () => core.getTlsInspectionAuthorityStatus(),
    ).thenAnswer((_) async => authority);
    final container = _container(core, store);

    await container.read(tlsInspectionProvider.notifier).reload();
    final state = container.read(tlsInspectionProvider);

    expect(state.authority, same(authority));
    expect(state.rulesValidated, isTrue);
    expect(state.prepared, isTrue);
    expect(state.errorCode, isEmpty);
    expect(store.writes, isEmpty);
  });

  test('authority rotation clears trust and prepared state', () async {
    final original = _authority('AA');
    final rotated = _authority('BB');
    final store = _MemoryPolicyStore(
      _preparedPolicy(original.fingerprintSha256),
    );
    when(
      () => core.getTlsInspectionAuthorityStatus(),
    ).thenAnswer((_) async => original);
    when(
      () => core.rotateTlsInspectionAuthority(),
    ).thenAnswer((_) async => rotated);
    final container = _container(core, store);
    final notifier = container.read(tlsInspectionProvider.notifier);
    await notifier.reload();

    await notifier.rotateAuthority();
    final state = container.read(tlsInspectionProvider);

    expect(state.authority, same(rotated));
    expect(state.policy.prepared, isFalse);
    expect(state.policy.manuallyTrustedFingerprint, isEmpty);
    expect(state.rulesValidated, isFalse);
    expect(store.value.manuallyTrustedFingerprint, isEmpty);
    verify(() => core.rotateTlsInspectionAuthority()).called(1);
  });

  test('editing domain rules fails closed until revalidated', () async {
    final authority = _authority('AA');
    final store = _MemoryPolicyStore(
      _preparedPolicy(authority.fingerprintSha256),
    );
    when(
      () => core.getTlsInspectionAuthorityStatus(),
    ).thenAnswer((_) async => authority);
    final container = _container(core, store);
    final notifier = container.read(tlsInspectionProvider.notifier);
    await notifier.reload();

    await notifier.addRule(
      exclusion: false,
      input: 'api.example.net',
      scope: TlsInspectionRuleScope.exact,
    );
    final state = container.read(tlsInspectionProvider);

    expect(state.policy.prepared, isFalse);
    expect(state.rulesValidated, isFalse);
    expect(
      state.policy.allowlist,
      contains(
        const TlsInspectionDomainRule(
          host: 'api.example.net',
          scope: TlsInspectionRuleScope.exact,
        ),
      ),
    );
    expect(store.writes, isNotEmpty);
  });

  test('public suffixes are rejected before they reach the policy', () async {
    final authority = _authority('AA');
    final store = _MemoryPolicyStore(const TlsInspectionPolicy());
    when(
      () => core.getTlsInspectionAuthorityStatus(),
    ).thenAnswer((_) async => authority);
    final container = _container(core, store);
    final notifier = container.read(tlsInspectionProvider.notifier);
    await notifier.reload();

    await expectLater(
      notifier.addRule(
        exclusion: false,
        input: 'com',
        scope: TlsInspectionRuleScope.subdomains,
      ),
      throwsA(
        isA<TlsInspectionPolicyException>().having(
          (error) => error.code,
          'code',
          'domain_too_broad',
        ),
      ),
    );
    expect(container.read(tlsInspectionProvider).policy.allowlist, isEmpty);
    expect(store.writes, isEmpty);
  });

  test(
    'preparation is blocked until every safety prerequisite is met',
    () async {
      final authority = _authority('AA');
      final store = _MemoryPolicyStore(const TlsInspectionPolicy());
      when(
        () => core.getTlsInspectionAuthorityStatus(),
      ).thenAnswer((_) async => authority);
      final container = _container(core, store);
      final notifier = container.read(tlsInspectionProvider.notifier);
      await notifier.reload();

      await expectLater(
        notifier.setPrepared(true),
        throwsA(
          isA<TlsInspectionPolicyException>().having(
            (error) => error.code,
            'code',
            'safety_requirements_incomplete',
          ),
        ),
      );
      expect(container.read(tlsInspectionProvider).prepared, isFalse);
      expect(store.writes, isEmpty);
    },
  );
}
