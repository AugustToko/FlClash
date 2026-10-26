import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/domain_analysis.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/tls_inspection.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/tls_inspection.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/tls_inspection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

class _MemoryPolicyStore implements TlsInspectionPolicyStore {
  _MemoryPolicyStore(this.value);

  TlsInspectionPolicy value;

  @override
  Future<TlsInspectionPolicy> load() async => value;

  @override
  Future<void> save(TlsInspectionPolicy next) async {
    value = next;
  }
}

String get _fingerprint => List.filled(32, 'AA').join(':');

TlsInspectionAuthorityStatus _authority() {
  final now = DateTime.now().toUtc();
  return TlsInspectionAuthorityStatus(
    state: 'ready',
    ready: true,
    generation: 'a' * 32,
    fingerprintSha256: _fingerprint,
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

Future<void> _pump(
  WidgetTester tester, {
  required _MockCore core,
  required _MemoryPolicyStore store,
  Size size = const Size(430, 1100),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('zh', 'CN'),
      overrides: [
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tlsInspectionPolicyStoreProvider.overrideWithValue(store),
      ],
      child: const TlsInspectionView(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('states clearly that the foundation does not intercept traffic', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getTlsInspectionAuthorityStatus()).thenAnswer(
      (_) async => const TlsInspectionAuthorityStatus(state: 'missing'),
    );
    await _pump(
      tester,
      core: core,
      store: _MemoryPolicyStore(const TlsInspectionPolicy()),
    );

    expect(find.text('HTTPS 检查安全基础'), findsWidgets);
    expect(find.text('当前基础功能不会解密 HTTPS，也不会拦截流量；运行时检查尚未启用。'), findsOneWidget);
    expect(find.text('尚未创建'), findsOneWidget);
    expect(find.byKey(const ValueKey('tls-create-authority')), findsOneWidget);
  });

  testWidgets('creates a local authority without enabling runtime inspection', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getTlsInspectionAuthorityStatus()).thenAnswer(
      (_) async => const TlsInspectionAuthorityStatus(state: 'missing'),
    );
    when(
      () => core.ensureTlsInspectionAuthority(),
    ).thenAnswer((_) async => _authority());
    await _pump(
      tester,
      core: core,
      store: _MemoryPolicyStore(const TlsInspectionPolicy()),
    );

    await tester.tap(find.byKey(const ValueKey('tls-create-authority')));
    await tester.pumpAndSettle();

    expect(find.text(_fingerprint), findsOneWidget);
    expect(find.text('就绪'), findsOneWidget);
    expect(find.text('安全策略已准备'), findsNothing);
    verify(() => core.ensureTlsInspectionAuthority()).called(1);
  });

  testWidgets('shows a validated prepared policy and its domain boundary', (
    tester,
  ) async {
    final core = _MockCore();
    final authority = _authority();
    when(
      () => core.getTlsInspectionAuthorityStatus(),
    ).thenAnswer((_) async => authority);
    when(() => core.analyzeDomain('example.com')).thenAnswer(
      (_) async => const CoreDomainAnalysis(
        input: 'example.com',
        normalizedHost: 'example.com',
        isIP: false,
        publicSuffix: 'com',
        registrableDomain: 'example.com',
        icannSuffix: true,
      ),
    );
    final policy = TlsInspectionPolicy(
      prepared: true,
      acknowledgedRiskVersion: tlsInspectionRiskVersion,
      allowlist: const [
        TlsInspectionDomainRule(
          host: 'example.com',
          scope: TlsInspectionRuleScope.subdomains,
        ),
      ],
      manuallyTrustedFingerprint: authority.fingerprintSha256,
      manuallyTrustedAt: DateTime.now().toUtc(),
    );
    await _pump(
      tester,
      core: core,
      store: _MemoryPolicyStore(policy),
      size: const Size(430, 3000),
    );

    final toggle = tester.widget<CommonSwitch>(find.byType(CommonSwitch));
    expect(toggle.value, isTrue);
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('域名及所有子域名'), findsOneWidget);
    expect(find.text('准备安全策略仍不会启动流量拦截。'), findsOneWidget);
  });
}
