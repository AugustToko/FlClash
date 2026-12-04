import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/http_transaction.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/http_transactions.dart';
import 'package:fl_clash/views/http_transactions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter/widgets.dart';

import '../helpers/test_app.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

HttpTransactionCaptureStatus _status({
  bool enabled = false,
  String sessionId = '',
  int entryCount = 0,
  int maxEntries = 500,
}) {
  return HttpTransactionCaptureStatus(
    enabled: enabled,
    sessionId: sessionId,
    entryCount: entryCount,
    maxEntries: maxEntries,
    retentionSeconds: 900,
  );
}

HttpTransaction _transaction({
  String id = 'transaction-a',
  String sessionId = 'session-a',
  int revision = 2,
  String host = 'api.example.com',
  String path = '/v1/items',
  int? statusCode = 204,
}) {
  final now = DateTime.utc(2026, 10, 27, 8);
  return HttpTransaction.fromJson({
    'id': id,
    'connectionId': id,
    'sessionId': sessionId,
    'revision': revision,
    'startedAt': now.toIso8601String(),
    'observedAt': now.toIso8601String(),
    'updatedAt': now.add(const Duration(milliseconds: 20)).toIso8601String(),
    'kind': 'http1',
    'transport': 'tcp',
    'inboundType': 'Tun',
    'scheme': 'http',
    'authority': host,
    'host': host,
    'destinationIP': '203.0.113.10',
    'destinationPort': 80,
    'sourceIP': '10.0.0.2',
    'sourcePort': 43120,
    'process': 'sample-app',
    'processPath': '/usr/bin/sample-app',
    'rule': 'DomainSuffix',
    'rulePayload': 'example.com',
    'chains': ['Proxy A', 'DIRECT'],
    'upload': 123,
    'download': 456,
    'observedBytes': 160,
    'complete': statusCode != null,
    'request': {
      'method': 'GET',
      'path': '$path?secret=never-shown',
      'version': 'HTTP/1.1',
      'headerNames': ['host', 'accept'],
      'headersComplete': true,
    },
    if (statusCode != null)
      'response': {
        'version': 'HTTP/1.1',
        'statusCode': statusCode,
        'headerNames': ['date', 'cache-control'],
        'headersComplete': true,
        'observedBytes': 72,
      },
    'timings': {
      'requestHeadersMilliseconds': 3,
      'responseHeadersMilliseconds': statusCode == null ? 0 : 20,
      'totalMilliseconds': statusCode == null ? 0 : 20,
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

Future<void> _pump(
  WidgetTester tester, {
  required _MockCore core,
  Widget child = const HttpTransactionsView(),
  Size size = const Size(430, 1800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('zh'),
      overrides: [
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        httpTransactionsProvider.overrideWith(
          () => HttpTransactionsNotifier(
            now: () => DateTime.utc(2026, 10, 27, 8, 0, 1),
          ),
        ),
      ],
      child: child,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    registerFallbackValue(const HttpTransactionCaptureConfig(enabled: false));
  });

  testWidgets('states the metadata-only privacy boundary', (tester) async {
    final core = _MockCore();
    when(
      () => core.getHttpTransactions(),
    ).thenAnswer((_) async => const HttpTransactionSnapshot());
    await _pump(tester, core: core);

    expect(find.text('HTTP 事务检查器'), findsWidgets);
    expect(
      find.text('仅记录元数据：不会采集查询参数、Header 值、Cookie、请求体、响应体或证书。'),
      findsOneWidget,
    );
    expect(
      find.textContaining('TLS 仅显示 ClientHello 元数据，不进行解密'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('http-transactions-start')),
      findsOneWidget,
    );
    expect(find.text('当前会话尚未捕获事务'), findsOneWidget);
  });

  testWidgets('starts a fresh bounded capture session', (tester) async {
    final core = _MockCore();
    when(
      () => core.getHttpTransactions(),
    ).thenAnswer((_) async => const HttpTransactionSnapshot());
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      return _status(enabled: true, sessionId: config.sessionId);
    });
    await _pump(tester, core: core);

    await tester.tap(find.byKey(const ValueKey('http-transactions-start')));
    await tester.pumpAndSettle();

    final config =
        verify(
              () => core.configureHttpTransactionCapture(captureAny()),
            ).captured.single
            as HttpTransactionCaptureConfig;
    expect(config.enabled, isTrue);
    expect(config.sessionId, isNotEmpty);
    expect(config.maxEntries, 500);
    expect(config.retentionSeconds, 900);
    expect(find.text('正在捕获'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('http-transactions-stop')),
      findsOneWidget,
    );
  });

  testWidgets('lists and filters transactions without query data', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(enabled: true, sessionId: 'session-a', entryCount: 2),
        transactions: [
          _transaction(),
          _transaction(
            id: 'transaction-b',
            host: 'cdn.example.net',
            path: '/assets/app.js',
            statusCode: 200,
          ),
        ],
      ),
    );
    await _pump(tester, core: core, size: const Size(430, 2400));

    expect(find.text('http://api.example.com/v1/items'), findsOneWidget);
    expect(find.text('http://cdn.example.net/assets/app.js'), findsOneWidget);
    expect(find.textContaining('secret=never-shown'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('http-transactions-search')),
      'cdn.example.net',
    );
    await tester.pumpAndSettle();

    expect(find.text('http://api.example.com/v1/items'), findsNothing);
    expect(find.text('http://cdn.example.net/assets/app.js'), findsOneWidget);
  });

  testWidgets('details expose names and explicit omissions, not values', (
    tester,
  ) async {
    final core = _MockCore();
    await _pump(
      tester,
      core: core,
      child: HttpTransactionDetailView(transaction: _transaction()),
      size: const Size(430, 5000),
    );

    expect(find.text('请求元数据'), findsOneWidget);
    expect(find.text('响应元数据'), findsOneWidget);
    expect(find.text('host'), findsOneWidget);
    expect(find.text('cache-control'), findsOneWidget);
    expect(find.textContaining('已移除查询参数'), findsOneWidget);
    expect(find.textContaining('未保存 Header 与 Cookie 值'), findsOneWidget);
    expect(find.textContaining('未保存请求体和响应体'), findsOneWidget);
    expect(find.textContaining('不解密 TLS 应用数据'), findsOneWidget);
    expect(find.textContaining('secret=never-shown'), findsNothing);
  });

  testWidgets(
    'pending details follow responses and retain them after eviction',
    (tester) async {
      final core = _MockCore();
      final pending = _transaction(revision: 1, statusCode: null);
      when(() => core.getHttpTransactions()).thenAnswer(
        (_) async => HttpTransactionSnapshot(
          status: _status(
            enabled: true,
            sessionId: pending.sessionId,
            entryCount: 1,
            maxEntries: 100,
          ),
          transactions: [pending],
        ),
      );
      await _pump(tester, core: core, size: const Size(430, 5000));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HttpTransactionsView)),
      );
      final notifier = container.read(httpTransactionsProvider.notifier);

      await tester.tap(find.text(pending.requestUrl));
      await tester.pumpAndSettle();

      expect(find.byType(HttpTransactionDetailView), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('响应元数据'), findsNothing);

      notifier.applyEvent(_transaction());
      await tester.pumpAndSettle();

      expect(find.text('Pending'), findsNothing);
      expect(find.text('204'), findsWidgets);
      expect(find.text('响应元数据'), findsOneWidget);
      expect(find.text('cache-control'), findsOneWidget);

      for (var index = 0; index < 100; index++) {
        notifier.applyEvent(_transaction(id: 'new-$index'));
      }
      expect(
        container
            .read(httpTransactionsProvider)
            .transactions
            .where((item) => item.id == pending.id),
        isEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.text('Pending'), findsNothing);
      expect(find.text('204'), findsWidgets);
      expect(find.text('响应元数据'), findsOneWidget);
      expect(find.text('cache-control'), findsOneWidget);
    },
  );

  testWidgets('details do not follow the same id in another capture session', (
    tester,
  ) async {
    final core = _MockCore();
    final transaction = _transaction();
    when(() => core.getHttpTransactions()).thenAnswer(
      (_) async => HttpTransactionSnapshot(
        status: _status(
          enabled: true,
          sessionId: transaction.sessionId,
          entryCount: 1,
        ),
        transactions: [transaction],
      ),
    );
    when(() => core.configureHttpTransactionCapture(any())).thenAnswer((
      invocation,
    ) async {
      final config =
          invocation.positionalArguments.single as HttpTransactionCaptureConfig;
      return _status(enabled: true, sessionId: config.sessionId);
    });
    await _pump(tester, core: core, size: const Size(430, 5000));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HttpTransactionsView)),
    );
    final notifier = container.read(httpTransactionsProvider.notifier);

    await tester.tap(find.text(transaction.requestUrl));
    await tester.pumpAndSettle();
    await notifier.start();
    final sessionId = container.read(httpTransactionsProvider).status.sessionId;
    expect(sessionId, isNot(transaction.sessionId));
    notifier.applyEvent(
      _transaction(
        sessionId: sessionId,
        revision: 3,
        host: 'another.example.net',
        statusCode: 503,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(transaction.requestUrl), findsOneWidget);
    expect(find.text('204'), findsWidgets);
    expect(find.text('503'), findsNothing);
    expect(find.textContaining('another.example.net'), findsNothing);
  });
}
