import 'dart:async';

import 'package:fl_clash/common/context.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/features/connection/rule_preview_text.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/views/rule_preview.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

const ConnectionRuleMatch _original = (
  index: 2,
  table: '',
  type: 'Domain',
  payload: 'old.test',
  target: 'old-policy',
  profileLine: 14,
  profileId: 42,
  entry: null,
);

Future<CoreRulePreview> _preview(
  _MockCore core, {
  String? sourceIP,
  int? sourcePort,
  String? processPath,
}) => core.previewRule(
  host: 'old.test',
  port: 443,
  network: 'udp',
  destinationIP: '192.0.2.9',
  process: 'com.example.app',
  sourceIP: sourceIP,
  sourcePort: sourcePort,
  processPath: processPath,
);

Future<void> _pump(
  WidgetTester tester,
  _MockCore core, {
  String sourceIP = '',
  int? sourcePort,
  String processPath = '',
}) async {
  tester.view.physicalSize = const Size(700, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('en'),
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
      child: RulePreviewView(
        initialHost: 'old.test',
        initialDestinationIP: '192.0.2.9',
        initialNetwork: 'udp',
        initialProcess: 'com.example.app',
        initialSourceIP: sourceIP,
        initialSourcePort: sourcePort,
        initialProcessPath: processPath,
        originalMatch: _original,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an edit invalidates an in-flight preview and its baseline', (
    tester,
  ) async {
    final core = _MockCore();
    final waiting = Completer<CoreRulePreview>();
    when(() => _preview(core)).thenAnswer((_) => waiting.future);
    await _pump(tester, core);
    expect(find.text('old-policy'), findsOneWidget);
    verifyNever(() => _preview(core));
    await tester.tap(find.byKey(const ValueKey('rule-preview-run')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('rule-preview-host')),
      'new.test',
    );
    waiting.complete(
      const CoreRulePreview(
        status: RulePreviewStatus.matched,
        policy: 'obsolete-policy',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('old-policy'), findsNothing);
    expect(find.text('obsolete-policy'), findsNothing);
    expect(find.text('192.0.2.9'), findsNothing);
  });

  testWidgets(
    'captured inputs expand and every edit invalidates the baseline',
    (tester) async {
      final core = _MockCore();
      const ip = '2001:db8::8';
      const path = '/Applications/Example App/agent ';
      final waiting = Completer<CoreRulePreview>();
      when(
        () =>
            _preview(core, sourceIP: ip, sourcePort: 53123, processPath: path),
      ).thenAnswer((_) => waiting.future);
      await _pump(
        tester,
        core,
        sourceIP: ip,
        sourcePort: 53123,
        processPath: path,
      );
      final run = find.byKey(const ValueKey('rule-preview-run'));
      final source = find.byKey(const ValueKey('rule-preview-source-ip'));
      final port = find.byKey(const ValueKey('rule-preview-source-port'));
      final executable = find.byKey(
        const ValueKey('rule-preview-process-path'),
      );
      expect(source, findsOneWidget);
      await tester.ensureVisible(run);
      await tester.tap(run);
      await tester.pump();
      await tester.enterText(source, '192.0.2.8');
      waiting.complete(
        const CoreRulePreview(
          status: RulePreviewStatus.matched,
          policy: 'stale',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('stale'), findsNothing);
      expect(find.text('old-policy'), findsNothing);
      await tester.enterText(source, ip);
      await tester.pump();
      expect(find.text('old-policy'), findsOneWidget);
      await tester.enterText(port, '53');
      await tester.pump();
      expect(find.text('old-policy'), findsNothing);
      await tester.enterText(port, '53123');
      await tester.enterText(executable, '/other');
      await tester.pump();
      expect(find.text('old-policy'), findsNothing);
      await tester.enterText(executable, path);
      await tester.pump();
      expect(find.text('old-policy'), findsOneWidget);
      verify(
        () =>
            _preview(core, sourceIP: ip, sourcePort: 53123, processPath: path),
      ).called(1);
    },
  );

  testWidgets('optional fields validate before sending and detect old cores', (
    tester,
  ) async {
    final core = _MockCore();
    when(() => _preview(core)).thenAnswer(
      (_) async => const CoreRulePreview(
        status: RulePreviewStatus.incomplete,
        reason: RulePreviewReason.sourceIP,
      ),
    );
    when(() => _preview(core, sourceIP: '192.0.2.2')).thenThrow(
      const CoreMethodException(
        code: 'unsupported_preview_inputs',
        message: 'unsupported',
      ),
    );
    await _pump(tester, core);
    final l = tester.element(find.byType(RulePreviewView)).appLocalizations;
    final source = find.byKey(const ValueKey('rule-preview-source-ip'));
    final port = find.byKey(const ValueKey('rule-preview-source-port'));
    final path = find.byKey(const ValueKey('rule-preview-process-path'));
    final run = find.byKey(const ValueKey('rule-preview-run'));
    Future<void> submit() async {
      await tester.ensureVisible(run);
      await tester.tap(run);
      await tester.pumpAndSettle();
    }

    expect(source, findsNothing);
    await submit();
    expect(source, findsOneWidget);
    for (final invalid in ['fe80::1%en0', '127.1']) {
      await tester.enterText(source, invalid);
      await submit();
      expect(find.text(l.rulePreviewInvalidSourceIp), findsOneWidget);
    }
    await tester.enterText(source, '192.0.2.2');
    await tester.enterText(port, '0');
    await submit();
    expect(find.text(l.rulePreviewInvalidSourcePort), findsOneWidget);
    await tester.enterText(port, '');
    await tester.enterText(path, '界' * 1366);
    await submit();
    expect(find.text(l.rulePreviewInvalidProcessPath), findsOneWidget);
    await tester.enterText(path, '');
    final advanced = find.byKey(const ValueKey('rule-preview-advanced'));
    await tester.ensureVisible(advanced);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    expect(source, findsNothing);
    await submit();
    expect(source, findsOneWidget);
    expect(find.text(l.rulePreviewUnsupportedInputs), findsOneWidget);
  });

  testWidgets('shows an older Core error and permits a new preview', (
    tester,
  ) async {
    final core = _MockCore();
    var calls = 0;
    const nested = CoreRulePreview(
      status: RulePreviewStatus.incomplete,
      reason: RulePreviewReason.metadata,
      ruleIndex: 0,
      ruleType: 'SubRules',
      traceRuleIndex: 0,
      trace: [
        RulePreviewStep(
          depth: 0,
          type: 'SubRules',
          outcome: RulePreviewOutcome.incomplete,
        ),
        RulePreviewStep(
          depth: 1,
          type: 'DomainKeyword',
          payload: 'example',
          outcome: RulePreviewOutcome.missed,
          position: (table: 'Office', index: 1),
        ),
        RulePreviewStep(
          depth: 1,
          type: 'ProcessPath',
          payload: '/example',
          outcome: RulePreviewOutcome.incomplete,
          position: (table: 'Office', index: 2),
          profileId: 42,
          profileLine: 41,
        ),
      ],
      traceTruncated: true,
    );
    when(() => _preview(core)).thenAnswer((_) async {
      if (++calls == 1) {
        throw const CoreMethodException(
          code: 'not_implemented',
          message: 'unsupported',
        );
      }
      return nested;
    });
    await _pump(tester, core);
    final run = find.byKey(const ValueKey('rule-preview-run'));
    await tester.tap(run);
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(RulePreviewView)).appLocalizations;
    expect(find.text(l.rulePreviewUnsupportedCore), findsOneWidget);
    expect(find.text(l.rulePreviewRuleTrace), findsNothing);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(find.text(l.rulePreviewUnsupportedCore), findsNothing);
    expect(find.text(l.rulePreviewNeedsMetadata), findsOneWidget);
    expect(find.text(l.rulePreviewStoppedAt(1, 'SubRules')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(l.rulePreviewTraceMainRule(1)),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(l.rulePreviewTraceMainRule(1)), findsOneWidget);
    expect(find.text('ProcessPath,/example'), findsOneWidget);
    expect(find.text(l.rulePreviewTraceLimited), findsOneWidget);
    final report = rulePreviewTraceText(l, nested);
    expect(report, contains(l.rulePreviewNamedRule('Office', 3)));
    expect(report, contains(l.rulePreviewSourceFileLine('42.yaml', 41)));
    expect(report, contains(l.rulePreviewTraceLimited));
    expect(report, contains('DomainKeyword,example'));
    expect(
      report.indexOf('DomainKeyword,example'),
      lessThan(report.indexOf('ProcessPath,/example')),
    );
  });

  testWidgets(
    'a bypassed policy and disabled sub-rule retain separate outcomes',
    (tester) async {
      final core = _MockCore();
      final result = CoreRulePreview.fromJson({
        'status': 'fallback',
        'policy': 'DIRECT',
        'traceRuleIndex': 4,
        'trace': [
          {'depth': 0, 'type': 'SubRules', 'outcome': 'policySkipped'},
          {'depth': 1, 'type': 'Domain', 'outcome': 'matched'},
          {
            'depth': 1,
            'type': 'Match',
            'outcome': 'disabled',
            'table': 'Office',
            'index': 0,
          },
          {
            'depth': 1,
            'type': 'Match',
            'outcome': 'matched',
            'table': 'Office',
            'index': 1,
          },
        ],
      });
      when(() => _preview(core)).thenAnswer((_) async => result);
      await _pump(tester, core);
      await tester.tap(find.byKey(const ValueKey('rule-preview-run')));
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(RulePreviewView)).appLocalizations;
      await tester.scrollUntilVisible(
        find.text(l.rulePreviewTraceMainRule(5)),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final disabled =
          '${l.rulePreviewPredicateDisabled} · ${l.rulePreviewNamedRule('Office', 1)}';
      expect(find.text(l.rulePreviewPredicatePolicySkipped), findsOneWidget);
      expect(find.text(disabled), findsOneWidget);
      final report = rulePreviewTraceText(l, result);
      expect(report, contains(l.rulePreviewFallback));
      expect(report, contains(l.rulePreviewPredicatePolicySkipped));
      expect(report, contains(disabled));
    },
  );
}
