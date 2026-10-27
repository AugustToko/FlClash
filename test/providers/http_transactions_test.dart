import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/http_transaction.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/http_transactions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

HttpTransactionCaptureStatus _status({
  bool enabled = false,
  String sessionId = '',
  int entryCount = 0,
  int revision = 1,
  int maxEntries = 500,
  int retentionSeconds = 900,
}) {
  return HttpTransactionCaptureStatus(
    enabled: enabled,
    sessionId: sessionId,
    maxEntries: maxEntries,
    retentionSeconds: retentionSeconds,
    entryCount: entryCount,
    revision: revision,
  );
}

HttpTransaction _transaction({
  String id = 'transaction-a',
  String sessionId = 'session-a',
  int revision = 1,
  int? statusCode,
}) {
  final now = DateTime.utc(2026, 10, 27, 8);
  return HttpTransaction.fromJson({
    'id': id,
    'connectionId': id,
    'sessionId': sessionId,
    'revision': revision,
    'startedAt': now.toIso8601String(),
    'observedAt': now.toIso8601String(),
    'updatedAt': now.add(Duration(milliseconds: revision)).toIso8601String(),
    'kind': 'http1',
    'transport': 'tcp',
    'inboundType': 'Tun',
    'scheme': 'http',
    'authority': 'api.example.com',
    'host': 'api.example.com',
    'destinationIP': '203.0.113.10',
    'destinationPort': 80,
    'sourceIP': '10.0.0.2',
    'sourcePort': 43120,
    'process': 'sample',
    'rule': 'DomainSuffix',
    'rulePayload': 'example.com',
    'chains': ['DIRECT'],
    'upload': 10,
    'download': 20,
    'observedBytes': 100,
    'complete': statusCode != null,
    'request': {
      'method': 'GET',
      'path': '/v1/items',
      'version': 'HTTP/1.1',
      'headerNames': ['host'],
      'headersComplete': true,
    },
    if (statusCode != null)
      'response': {
        'version': 'HTTP/1.1',
        'statusCode': statusCode,
        'headerNames': ['date'],
        'headersComplete': true,
        'observedBytes': 64,
      },
    'timings': {
      'requestHeadersMilliseconds': 2,
      'responseHeadersMilliseconds': statusCode == null ? 0 : 8,
      'totalMilliseconds': statusCode == null ? 0 : 8,
    },
    'privacy': {
      'queryCaptured': false,
      'headerValuesCaptured': false,
      'cookieValuesCaptured': false,
      'requestBodyCaptured': false,
      'responseBodyCaptured': false,
      'certificateCaptured': false,
      'decryptedTlsCaptured': false,
    },
  });
}

ProviderContainer _container(_MockCore core) {
  final container = ProviderContainer(
    overrides: [
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUpAll(() {
    registerFallbackValue(const HttpTransactionCaptureConfig(enabled: false));
  });

  late _MockCore core;

  setUp(() {
    core = _MockCore();
  });

  test('reload adopts the Core snapshot and bounds', () async {
    final transaction = _transaction(sessionId: 'session-a', statusCode: 204);
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(
          enabled: true,
          sessionId: 'session-a',
          entryCount: 1,
          maxEntries: 250,
          retentionSeconds: 300,
        ),
        transactions: [transaction],
      ),
    );
    final container = _container(core);

    await container.read(httpTransactionsProvider.notifier).reload();
    final state = container.read(httpTransactionsProvider);

    expect(state.enabled, isTrue);
    expect(state.transactions, [transaction]);
    expect(state.configuredMaxEntries, 250);
    expect(state.configuredRetentionSeconds, 300);
    expect(state.completedCount, 1);
    expect(state.errorCode, isEmpty);
  });

  test('starting creates a fresh bounded session', () async {
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      return _status(
        enabled: config.enabled,
        sessionId: config.sessionId,
        maxEntries: config.maxEntries,
        retentionSeconds: config.retentionSeconds,
      );
    });
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    notifier.setMaxEntries(1000);
    notifier.setRetentionSeconds(1800);

    await notifier.start();
    final state = container.read(httpTransactionsProvider);
    final captured =
        verify(
              () => core.configureHttpTransactionCapture(captureAny()),
            ).captured.single
            as HttpTransactionCaptureConfig;

    expect(captured.enabled, isTrue);
    expect(captured.sessionId, isNotEmpty);
    expect(captured.maxEntries, 1000);
    expect(captured.retentionSeconds, 1800);
    expect(state.enabled, isTrue);
    expect(state.status.sessionId, captured.sessionId);
    expect(state.transactions, isEmpty);
  });

  test('events update only the current session and latest revision', () async {
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      return _status(
        enabled: true,
        sessionId: config.sessionId,
        maxEntries: 25,
      );
    });
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    notifier.setMaxEntries(25);
    await notifier.start();
    final session = container.read(httpTransactionsProvider).status.sessionId;

    notifier.applyEvent(_transaction(id: 'a', sessionId: session, revision: 2));
    notifier.applyEvent(
      _transaction(id: 'a', sessionId: session, revision: 3, statusCode: 204),
    );
    notifier.applyEvent(_transaction(id: 'a', sessionId: session, revision: 1));
    notifier.applyEvent(
      _transaction(id: 'stale', sessionId: 'old-session', revision: 10),
    );
    final state = container.read(httpTransactionsProvider);

    expect(state.transactions, hasLength(1));
    expect(state.transactions.single.id, 'a');
    expect(state.transactions.single.revision, 3);
    expect(state.transactions.single.response?.statusCode, 204);
  });

  test('event retention obeys the configured capacity', () async {
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      return _status(
        enabled: true,
        sessionId: config.sessionId,
        maxEntries: 25,
      );
    });
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    notifier.setMaxEntries(25);
    await notifier.start();
    final session = container.read(httpTransactionsProvider).status.sessionId;

    for (var index = 0; index < 30; index++) {
      notifier.applyEvent(
        _transaction(
          id: 'transaction-$index',
          sessionId: session,
          revision: index + 1,
        ),
      );
    }
    final transactions = container.read(httpTransactionsProvider).transactions;

    expect(transactions, hasLength(25));
    expect(transactions.first.id, 'transaction-29');
    expect(transactions.last.id, 'transaction-5');
  });

  test('stopping and reloading preserves the review session', () async {
    var enabled = true;
    var session = '';
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      enabled = config.enabled;
      if (config.enabled) {
        session = config.sessionId;
      }
      return _status(
        enabled: config.enabled,
        sessionId: session,
        entryCount: config.enabled ? 0 : 1,
      );
    });
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    await notifier.start();
    notifier.applyEvent(_transaction(sessionId: session));

    await notifier.stop();
    var state = container.read(httpTransactionsProvider);

    expect(enabled, isFalse);
    expect(state.enabled, isFalse);
    expect(state.status.sessionId, session);
    expect(state.transactions, hasLength(1));

    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(enabled: false, sessionId: session, entryCount: 1),
        transactions: [_transaction(sessionId: session)],
      ),
    );
    await notifier.reload();
    state = container.read(httpTransactionsProvider);

    expect(state.enabled, isFalse);
    expect(state.status.sessionId, session);
    expect(state.transactions, hasLength(1));
  });

  test('clear removes local and Core transactions', () async {
    when(
      () => core.clearHttpTransactions(),
    ).thenAnswer((_) async => _status(entryCount: 0));
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      return _status(enabled: true, sessionId: config.sessionId);
    });
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    await notifier.start();
    final session = container.read(httpTransactionsProvider).status.sessionId;
    notifier.applyEvent(_transaction(sessionId: session));

    await notifier.clear();

    expect(container.read(httpTransactionsProvider).transactions, isEmpty);
    verify(() => core.clearHttpTransactions()).called(1);
  });
}
