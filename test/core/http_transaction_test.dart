import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/http_transaction.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _transactionJson({
  String id = 'transaction-a',
  String sessionId = 'session-a',
  int revision = 4,
  bool headerValuesCaptured = false,
  int? statusCode = 204,
}) {
  final started = DateTime.utc(2026, 10, 27, 8);
  return {
    'id': id,
    'connectionId': id,
    'sessionId': sessionId,
    'revision': revision,
    'startedAt': started.toIso8601String(),
    'observedAt': started
        .add(const Duration(milliseconds: 8))
        .toIso8601String(),
    'updatedAt': started
        .add(const Duration(milliseconds: 37))
        .toIso8601String(),
    'kind': 'http1',
    'transport': 'tcp',
    'inboundType': 'Tun',
    'scheme': 'http',
    'authority': 'api.example.com:8080',
    'host': 'api.example.com',
    'destinationIP': '203.0.113.10',
    'destinationPort': 8080,
    'sourceIP': '10.0.0.2',
    'sourcePort': 43120,
    'process': 'sample',
    'processPath': '/usr/bin/sample',
    'uid': 1000,
    'rule': 'DomainSuffix',
    'rulePayload': 'example.com',
    'chains': ['Proxy A', 'DIRECT'],
    'providerChains': ['Provider A'],
    'upload': 123,
    'download': 456,
    'remoteDestination': '203.0.113.10:8080',
    'observedBytes': 184,
    'truncated': false,
    'complete': statusCode != null,
    'request': {
      'method': 'get',
      'path': '/v1/items?token=secret#fragment',
      'version': 'HTTP/1.1',
      'headerNames': ['Host', 'Accept', 'host'],
      'headersComplete': true,
      'pathTruncated': false,
      'authorityTruncated': false,
      'headerNamesTruncated': false,
    },
    if (statusCode != null)
      'response': {
        'version': 'HTTP/1.1',
        'statusCode': statusCode,
        'informationalStatusCodes': [100],
        'headerNames': ['Date', 'Cache-Control'],
        'headersComplete': true,
        'observedBytes': 96,
        'truncated': false,
        'headerNamesTruncated': false,
        'informationalStatusCodesTruncated': false,
      },
    'timings': {
      'requestHeadersMilliseconds': 8,
      'responseHeadersMilliseconds': statusCode == null ? 0 : 37,
      'totalMilliseconds': statusCode == null ? 0 : 37,
    },
    'privacy': {
      'queryCaptured': false,
      'headerValuesCaptured': headerValuesCaptured,
      'cookieValuesCaptured': false,
      'requestBodyCaptured': false,
      'responseBodyCaptured': false,
      'certificateCaptured': false,
      'decryptedTlsCaptured': false,
    },
  };
}

Map<String, Object?> _statusJson({
  bool enabled = true,
  String sessionId = 'session-a',
  int entryCount = 1,
}) => {
  'enabled': enabled,
  'sessionId': enabled ? sessionId : '',
  'mode': 'metadata-only',
  'maxEntries': 500,
  'retentionSeconds': 900,
  'entryCount': entryCount,
  'revision': 4,
  'evicted': 2,
};

class _HttpTransactionCoreHandler extends CoreHandlerInterface {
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
      CoreMethod.configureHttpTransactionCapture => _statusJson(),
      CoreMethod.getHttpTransactions => {
        'status': _statusJson(),
        'transactions': [_transactionJson()],
      },
      CoreMethod.clearHttpTransactions => _statusJson(entryCount: 0),
      _ => throw StateError('unexpected method: $method'),
    };
    return value;
  }
}

void main() {
  test('parses bounded metadata without query or header values', () {
    final transaction = HttpTransaction.fromJson(_transactionJson());

    expect(transaction.valid, isTrue);
    expect(transaction.request?.method, 'GET');
    expect(transaction.request?.path, '/v1/items');
    expect(transaction.request?.headerNames, ['host', 'accept']);
    expect(transaction.response?.statusCode, 204);
    expect(transaction.requestUrl, 'http://api.example.com:8080/v1/items');
    expect(transaction.privacy.metadataOnly, isTrue);
    expect(transaction.searchText, contains('domainSuffix'.toLowerCase()));
    expect(transaction.searchText, isNot(contains('secret')));
  });

  test('fails closed when the Core claims to capture sensitive values', () {
    final transaction = HttpTransaction.fromJson(
      _transactionJson(headerValuesCaptured: true),
    );
    expect(transaction.privacy.metadataOnly, isFalse);
    expect(transaction.valid, isFalse);

    final snapshot = HttpTransactionSnapshot.fromJson({
      'status': _statusJson(),
      'transactions': [
        _transactionJson(headerValuesCaptured: true),
        _transactionJson(id: 'stale', sessionId: 'another-session'),
      ],
    });
    expect(snapshot.transactions, isEmpty);
  });

  test('fails closed when privacy declarations or modes are missing', () {
    final missingPrivacy = Map<String, Object?>.from(_transactionJson())
      ..remove('privacy');
    final malformedPrivacy = Map<String, Object?>.from(_transactionJson());
    malformedPrivacy['privacy'] = {
      'queryCaptured': 'false',
      'headerValuesCaptured': false,
      'cookieValuesCaptured': false,
      'requestBodyCaptured': false,
      'responseBodyCaptured': false,
      'certificateCaptured': false,
      'decryptedTlsCaptured': false,
    };

    expect(HttpTransaction.fromJson(missingPrivacy).valid, isFalse);
    expect(HttpTransaction.fromJson(malformedPrivacy).valid, isFalse);

    final unsupported = HttpTransactionSnapshot.fromJson({
      'status': {..._statusJson(), 'mode': 'payload-and-metadata'},
      'transactions': [_transactionJson()],
    });
    expect(unsupported.status.enabled, isFalse);
    expect(unsupported.status.mode, 'unsupported');
    expect(unsupported.transactions, isEmpty);
  });

  test(
    'sanitizes untrusted host, absolute targets, methods and header names',
    () {
      final json = Map<String, Object?>.from(_transactionJson());
      json['authority'] = 'user:private-password@api.example.com:8080';
      final request = Map<String, Object?>.from(json['request']! as Map);
      request
        ..['method'] = 'GET private-secret'
        ..['path'] =
            'http://user:private-password@api.example.com/private/path?token=secret'
        ..['headerNames'] = [
          'Host',
          'Authorization: Bearer private-secret',
          'x-valid',
        ];
      json['request'] = request;

      final transaction = HttpTransaction.fromJson(json);

      expect(transaction.valid, isTrue);
      expect(transaction.authority, isEmpty);
      expect(transaction.request?.method, isEmpty);
      expect(transaction.request?.path, '/private/path');
      expect(transaction.request?.headerNames, ['host', 'x-valid']);
      expect(transaction.requestUrl, 'http://api.example.com/private/path');
      expect(transaction.searchText, isNot(contains('private-secret')));
      expect(transaction.searchText, isNot(contains('private-password')));
      expect(transaction.searchText, isNot(contains('token=secret')));
    },
  );

  test('bounds status and transaction collections', () {
    final snapshot = HttpTransactionSnapshot.fromJson({
      'status': {..._statusJson(), 'maxEntries': 25, 'entryCount': 999999},
      'transactions': [
        for (var index = 0; index < 40; index++)
          _transactionJson(id: 'transaction-$index', revision: index),
      ],
    });

    expect(snapshot.status.maxEntries, 25);
    expect(snapshot.status.entryCount, 2000);
    expect(snapshot.transactions, hasLength(25));
  });

  test('controller sends the metadata capture contract', () async {
    final handler = _HttpTransactionCoreHandler();
    final controller = CoreController.scoped(handler);

    final configured = await controller.configureHttpTransactionCapture(
      const HttpTransactionCaptureConfig(
        enabled: true,
        sessionId: 'session-a',
        maxEntries: 500,
        retentionSeconds: 900,
      ),
    );
    final snapshot = await controller.getHttpTransactions();
    final cleared = await controller.clearHttpTransactions();

    expect(configured.enabled, isTrue);
    expect(snapshot.transactions.single.response?.statusCode, 204);
    expect(cleared.entryCount, 0);
    expect(handler.calls.map((call) => call.method), [
      CoreMethod.configureHttpTransactionCapture,
      CoreMethod.getHttpTransactions,
      CoreMethod.clearHttpTransactions,
    ]);
    expect(handler.calls.first.arguments, {
      'enabled': true,
      'sessionId': 'session-a',
      'maxEntries': 500,
      'retentionSeconds': 900,
    });
    expect(handler.calls.first.timeout, const Duration(seconds: 5));
  });

  test('serializes and parses every transaction method name', () {
    for (final method in const [
      CoreMethod.configureHttpTransactionCapture,
      CoreMethod.getHttpTransactions,
      CoreMethod.clearHttpTransactions,
    ]) {
      final call = CoreMethodCall(id: method.name, method: method);
      expect(CoreMethodCall.fromJson(call.toJson()).method, method);
    }
  });
}
