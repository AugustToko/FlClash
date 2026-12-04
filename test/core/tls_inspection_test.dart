import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:fl_clash/core/tls_inspection.dart';
import 'package:flutter_test/flutter_test.dart';

String get _fingerprint => List.filled(32, 'AA').join(':');

Map<String, Object?> _authorityJson({
  String generation = '0123456789abcdef0123456789abcdef',
  String? fingerprint,
}) {
  final now = DateTime.now().toUtc();
  return {
    'state': 'ready',
    'ready': true,
    'generation': generation,
    'fingerprintSha256': fingerprint ?? _fingerprint,
    'subject': 'CN=FlClash Local Inspection CA,O=FlClash',
    'serialNumber': '01',
    'notBefore': now.subtract(const Duration(minutes: 5)).toIso8601String(),
    'notAfter': now.add(const Duration(days: 365)).toIso8601String(),
    'createdAt': now.toIso8601String(),
    'algorithm': 'ECDSA P-256 / SHA-256',
    'keyStorage': 'app-data-file',
    'keyPermissionsRestricted': true,
    'trustState': 'unknown',
    'trustCapability': 'manual-only',
    'certificateFileName': 'flclash-local-inspection-ca.crt',
    'issue': '',
  };
}

class _TlsInspectionCoreHandler extends CoreHandlerInterface {
  final calls = <({CoreMethod method, Object? arguments, Duration? timeout})>[];

  @override
  Future<CoreLifecycleResult> start() async => const CoreLifecycleResult(
    revision: 1,
    outcome: CoreLifecycleOutcome.applied,
  );

  @override
  Future<CoreLifecycleResult> restart() => start();

  @override
  Future<CoreLifecycleResult> stop() => start();

  @override
  Future<CoreLifecycleResult> close() => start();

  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async {
    calls.add((method: method, arguments: arguments, timeout: timeout));
    final Object value = switch (method) {
      CoreMethod.getTlsInspectionAuthorityStatus ||
      CoreMethod.ensureTlsInspectionAuthority ||
      CoreMethod.rotateTlsInspectionAuthority => _authorityJson(),
      CoreMethod.deleteTlsInspectionAuthority => true,
      CoreMethod.exportTlsInspectionCertificate => {
        'fileName': 'flclash-local-inspection-ca.crt',
        'pem': '-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----',
        'fingerprintSha256': _fingerprint,
      },
      _ => throw StateError('unexpected method: $method'),
    };
    return value;
  }
}

void main() {
  test('accepts only a complete, current authority status', () {
    final valid = TlsInspectionAuthorityStatus.fromJson(_authorityJson());
    expect(valid.validNow, isTrue);
    expect(valid.exists, isTrue);
    expect(valid.expiresSoon, isFalse);

    final unsafe = TlsInspectionAuthorityStatus.fromJson({
      ..._authorityJson(),
      'keyPermissionsRestricted': false,
    });
    expect(unsafe.validNow, isFalse);

    final malformed = TlsInspectionAuthorityStatus.fromJson({
      ..._authorityJson(),
      'generation': '../outside',
    });
    expect(malformed.validNow, isFalse);
  });

  test('certificate export rejects private keys and unsafe filenames', () {
    final valid = TlsInspectionAuthorityExport.fromJson({
      'fileName': '../inspection.crt',
      'pem': '-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----',
      'fingerprintSha256': _fingerprint,
    });
    expect(valid.fileName, 'flclash-local-inspection-ca.crt');
    expect(valid.valid, isTrue);

    final privateKey = TlsInspectionAuthorityExport.fromJson({
      'fileName': 'inspection.crt',
      'pem': '-----BEGIN PRIVATE KEY-----\nQUJD\n-----END PRIVATE KEY-----',
      'fingerprintSha256': _fingerprint,
    });
    expect(privateKey.valid, isFalse);
  });

  test('policy parsing is bounded, deduplicated, and fails closed', () {
    final policy = TlsInspectionPolicy.fromJson({
      'formatVersion': tlsInspectionPolicyFormatVersion,
      'prepared': true,
      'acknowledgedRiskVersion': 999,
      'allowlist': [
        {'host': 'Example.COM.', 'scope': 'subdomains'},
        {'host': 'example.com', 'scope': 'subdomains'},
        {'host': '../bad', 'scope': 'exact'},
      ],
      'manuallyTrustedFingerprint': _fingerprint,
    });
    expect(policy.prepared, isTrue);
    expect(policy.riskAcknowledged, isTrue);
    expect(policy.allowlist, const [
      TlsInspectionDomainRule(
        host: 'example.com',
        scope: TlsInspectionRuleScope.subdomains,
      ),
    ]);

    final unsupported = TlsInspectionPolicy.fromJson({
      'formatVersion': tlsInspectionPolicyFormatVersion + 1,
      'prepared': true,
      'acknowledgedRiskVersion': tlsInspectionRiskVersion,
      'manuallyTrustedFingerprint': _fingerprint,
    });
    expect(unsupported.prepared, isFalse);
    expect(unsupported.riskAcknowledged, isFalse);
    expect(unsupported.manuallyTrustedFingerprint, isEmpty);
  });

  test('exclusions override broader allowlist rules', () {
    const policy = TlsInspectionPolicy(
      allowlist: [
        TlsInspectionDomainRule(
          host: 'example.com',
          scope: TlsInspectionRuleScope.subdomains,
        ),
      ],
      exclusions: [
        TlsInspectionDomainRule(
          host: 'private.example.com',
          scope: TlsInspectionRuleScope.subdomains,
        ),
      ],
    );
    expect(policy.matchesAllowlist('api.example.com'), isTrue);
    expect(policy.matchesAllowlist('private.example.com'), isFalse);
    expect(policy.matchesAllowlist('a.private.example.com'), isFalse);
  });

  test(
    'controller sends explicit confirmation for destructive mutations',
    () async {
      final handler = _TlsInspectionCoreHandler();
      final controller = CoreController.scoped(handler);

      final status = await controller.getTlsInspectionAuthorityStatus();
      await controller.ensureTlsInspectionAuthority();
      await controller.rotateTlsInspectionAuthority();
      expect(await controller.deleteTlsInspectionAuthority(), isTrue);
      final exported = await controller.exportTlsInspectionCertificate();

      expect(status.validNow, isTrue);
      expect(exported.valid, isTrue);
      expect(handler.calls.map((call) => call.method), [
        CoreMethod.getTlsInspectionAuthorityStatus,
        CoreMethod.ensureTlsInspectionAuthority,
        CoreMethod.rotateTlsInspectionAuthority,
        CoreMethod.deleteTlsInspectionAuthority,
        CoreMethod.exportTlsInspectionCertificate,
      ]);
      expect(handler.calls[1].arguments, isNull);
      expect(handler.calls[2].arguments, const {'confirm': true});
      expect(handler.calls[3].arguments, const {'confirm': true});
      expect(handler.calls[2].timeout, const Duration(seconds: 15));
    },
  );

  test('serializes and parses every inspection method name', () {
    for (final method in const [
      CoreMethod.getTlsInspectionAuthorityStatus,
      CoreMethod.ensureTlsInspectionAuthority,
      CoreMethod.rotateTlsInspectionAuthority,
      CoreMethod.deleteTlsInspectionAuthority,
      CoreMethod.exportTlsInspectionCertificate,
    ]) {
      final call = CoreMethodCall(id: method.name, method: method);
      expect(CoreMethodCall.fromJson(call.toJson()).method, method);
    }
  });
}
