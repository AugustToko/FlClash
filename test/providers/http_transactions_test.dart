import 'dart:async';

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

final _fixtureTime = DateTime.utc(2026, 12, 4, 8);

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
  int revision = 2,
  int? statusCode,
  DateTime? updatedAt,
}) {
  final now = updatedAt ?? _fixtureTime;
  return HttpTransaction.fromJson({
    'id': id,
    'connectionId': id,
    'sessionId': sessionId,
    'revision': revision,
    'startedAt': now.toIso8601String(),
    'observedAt': now.toIso8601String(),
    'updatedAt': now.toIso8601String(),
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

ProviderContainer _container(
  _MockCore core, {
  DateTime Function()? now,
  bool disposeAfterTest = true,
}) {
  final container = ProviderContainer(
    overrides: [
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      httpTransactionsProvider.overrideWith(
        () => HttpTransactionsNotifier(now: now ?? () => _fixtureTime),
      ),
    ],
  );
  if (disposeAfterTest) {
    addTearDown(container.dispose);
  }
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
          revision: 2,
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
          revision: index + 2,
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
        revision: config.enabled ? 1 : 3,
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
        status: _status(
          enabled: false,
          sessionId: session,
          entryCount: 1,
          revision: 3,
        ),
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
    when(() => core.clearHttpTransactions()).thenAnswer(
      (_) async => _status(enabled: true, sessionId: session, revision: 3),
    );

    await notifier.clear();

    expect(container.read(httpTransactionsProvider).transactions, isEmpty);
    notifier.applyEvent(_transaction(sessionId: session));
    notifier.applyEvent(
      _transaction(id: 'stale', sessionId: session, revision: 3),
    );
    expect(container.read(httpTransactionsProvider).transactions, isEmpty);
    verify(() => core.clearHttpTransactions()).called(1);
  });

  test('clear preserves only events newer than the cleared snapshot', () async {
    final pendingClear = Completer<HttpTransactionCaptureStatus>();
    final clearRequested = Completer<void>();
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(enabled: true, sessionId: 'session-a', revision: 2),
        transactions: [_transaction()],
      ),
    );
    when(() => core.clearHttpTransactions()).thenAnswer((_) {
      clearRequested.complete();
      return pendingClear.future;
    });
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    await notifier.reload();

    final clearing = notifier.clear();
    await clearRequested.future;
    notifier.applyEvent(_transaction(id: 'old', revision: 3));
    notifier.applyEvent(_transaction(id: 'newest', revision: 6));
    pendingClear.complete(
      _status(enabled: true, sessionId: 'session-a', revision: 4),
    );
    await clearing;
    notifier.applyEvent(_transaction(id: 'late-old', revision: 3));
    notifier.applyEvent(_transaction(id: 'out-of-order', revision: 5));
    final state = container.read(httpTransactionsProvider);

    expect(state.transactions.map((item) => item.id), [
      'newest',
      'out-of-order',
    ]);
    expect(state.status.revision, 4);
    expect(state.busy, isFalse);
  });

  test(
    'reload merges newer events without reviving snapshot omissions',
    () async {
      when(() => core.getHttpTransactions()).thenAnswer(
        (_) async => HttpTransactionSnapshot(
          status: _status(enabled: true, sessionId: 'session-a', revision: 2),
          transactions: [_transaction()],
        ),
      );
      final container = _container(core);
      final notifier = container.read(httpTransactionsProvider.notifier);
      await notifier.reload();
      final pendingSnapshot = Completer<HttpTransactionSnapshot>();
      final snapshotRequested = Completer<void>();
      when(() => core.getHttpTransactions()).thenAnswer((_) {
        snapshotRequested.complete();
        return pendingSnapshot.future;
      });

      final reloading = notifier.reload();
      await snapshotRequested.future;
      notifier.applyEvent(_transaction(id: 'omitted', revision: 3));
      notifier.applyEvent(_transaction(revision: 6, statusCode: 204));
      notifier.applyEvent(_transaction(id: 'new', revision: 7));
      pendingSnapshot.complete(
        HttpTransactionSnapshot(
          status: _status(enabled: true, sessionId: 'session-a', revision: 4),
          transactions: [_transaction(revision: 4)],
        ),
      );
      await reloading;
      notifier.applyEvent(_transaction(id: 'late-omitted', revision: 3));
      notifier.applyEvent(_transaction(id: 'out-of-order', revision: 5));
      final state = container.read(httpTransactionsProvider);

      expect(state.transactions.map((item) => item.id), [
        'new',
        'transaction-a',
        'out-of-order',
      ]);
      expect(state.transactions[1].response?.statusCode, 204);
      expect(state.status.revision, 4);
      expect(state.loading, isFalse);
    },
  );

  test('reload does not merge events from a replaced session', () async {
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(enabled: true, sessionId: 'session-a', revision: 2),
        transactions: [_transaction()],
      ),
    );
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);
    await notifier.reload();
    notifier.applyEvent(_transaction(id: 'old-session', revision: 100));
    final replacement = _transaction(sessionId: 'session-b', revision: 4);
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(enabled: true, sessionId: 'session-b', revision: 4),
        transactions: [replacement],
      ),
    );

    await notifier.reload();
    notifier.applyEvent(_transaction(id: 'late-old-session', revision: 101));

    expect(container.read(httpTransactionsProvider).transactions, [
      replacement,
    ]);
  });

  test('snapshots and delayed events exclude expired transactions', () async {
    final expired = _transaction(
      id: 'expired',
      updatedAt: _fixtureTime.subtract(const Duration(seconds: 60)),
    );
    final retained = _transaction(id: 'retained', revision: 3);
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(
          enabled: true,
          sessionId: 'session-a',
          revision: 3,
          retentionSeconds: 60,
        ),
        transactions: [retained, expired],
      ),
    );
    final container = _container(core);
    final notifier = container.read(httpTransactionsProvider.notifier);

    await notifier.reload();
    notifier.applyEvent(
      _transaction(id: 'delayed', revision: 4, updatedAt: expired.updatedAt),
    );

    expect(container.read(httpTransactionsProvider).transactions, [retained]);
  });

  testWidgets('idle records expire even after capture stops', (tester) async {
    final now = tester.binding.clock.now;
    final transaction = _transaction(updatedAt: now());
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(
          enabled: true,
          sessionId: 'session-a',
          revision: 2,
          retentionSeconds: 60,
        ),
        transactions: [transaction],
      ),
    );
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer(
      (_) async => _status(
        enabled: false,
        sessionId: 'session-a',
        revision: 3,
        retentionSeconds: 60,
      ),
    );
    final container = _container(core, now: now, disposeAfterTest: false);
    try {
      final notifier = container.read(httpTransactionsProvider.notifier);
      await notifier.reload();
      await notifier.stop();
      await tester.pump(const Duration(seconds: 59));
      expect(container.read(httpTransactionsProvider).transactions, [
        transaction,
      ]);

      await tester.pump(const Duration(seconds: 1));

      expect(container.read(httpTransactionsProvider).transactions, isEmpty);
      expect(container.read(httpTransactionsProvider).enabled, isFalse);
      verify(() => core.getHttpTransactions()).called(1);
    } finally {
      container.dispose();
    }
  });

  testWidgets('updates extend expiry without extending other records', (
    tester,
  ) async {
    final now = tester.binding.clock.now;
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(
          enabled: true,
          sessionId: 'session-a',
          revision: 3,
          retentionSeconds: 60,
        ),
        transactions: [
          _transaction(id: 'updated', updatedAt: now()),
          _transaction(id: 'idle', revision: 3, updatedAt: now()),
        ],
      ),
    );
    final container = _container(core, now: now, disposeAfterTest: false);
    try {
      final notifier = container.read(httpTransactionsProvider.notifier);
      await notifier.reload();
      await tester.pump(const Duration(seconds: 30));
      final updated = _transaction(
        id: 'updated',
        revision: 4,
        statusCode: 204,
        updatedAt: now(),
      );
      notifier.applyEvent(updated);
      await tester.pump(const Duration(seconds: 30));
      expect(container.read(httpTransactionsProvider).transactions, [updated]);

      await tester.pump(const Duration(seconds: 30));

      expect(container.read(httpTransactionsProvider).transactions, isEmpty);
    } finally {
      container.dispose();
    }
  });

  testWidgets('disposing cancels an outstanding expiry timer', (tester) async {
    final now = tester.binding.clock.now;
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(
          enabled: true,
          sessionId: 'session-a',
          revision: 2,
          retentionSeconds: 60,
        ),
        transactions: [_transaction(updatedAt: now())],
      ),
    );
    final container = _container(core, now: now, disposeAfterTest: false);
    try {
      await container.read(httpTransactionsProvider.notifier).reload();
      expect(
        container.read(httpTransactionsProvider).transactions,
        hasLength(1),
      );
    } finally {
      container.dispose();
    }
    await tester.pump();
  });
}
