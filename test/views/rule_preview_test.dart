import 'dart:async';

import 'package:fl_clash/common/context.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/interface.dart';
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

Future<void> _pump(WidgetTester tester, _MockCore core) async {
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
      child: const RulePreviewView(
        initialHost: 'old.test',
        initialDestinationIP: '192.0.2.9',
        initialNetwork: 'udp',
        initialProcess: 'com.example.app',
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
    when(
      () => core.previewRule(
        host: 'old.test',
        port: 443,
        network: 'udp',
        destinationIP: '192.0.2.9',
        process: 'com.example.app',
      ),
    ).thenAnswer((_) => waiting.future);
    await _pump(tester, core);
    expect(find.text('old-policy'), findsOneWidget);
    verifyNever(
      () => core.previewRule(
        host: 'old.test',
        port: 443,
        network: 'udp',
        destinationIP: '192.0.2.9',
        process: 'com.example.app',
      ),
    );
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

  testWidgets('shows an older Core error and permits a new preview', (
    tester,
  ) async {
    final core = _MockCore();
    var calls = 0;
    when(
      () => core.previewRule(
        host: 'old.test',
        port: 443,
        network: 'udp',
        destinationIP: '192.0.2.9',
        process: 'com.example.app',
      ),
    ).thenAnswer((_) async {
      if (++calls == 1) {
        throw const CoreMethodException(
          code: 'not_implemented',
          message: 'unsupported',
        );
      }
      return const CoreRulePreview(
        status: RulePreviewStatus.incomplete,
        reason: RulePreviewReason.metadata,
        ruleIndex: 0,
        ruleType: 'ProcessPath',
      );
    });
    await _pump(tester, core);
    final run = find.byKey(const ValueKey('rule-preview-run'));
    await tester.tap(run);
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(RulePreviewView)).appLocalizations;
    expect(find.text(l.rulePreviewUnsupportedCore), findsOneWidget);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(find.text(l.rulePreviewUnsupportedCore), findsNothing);
    expect(find.text(l.rulePreviewNeedsMetadata), findsOneWidget);
    expect(find.text(l.rulePreviewStoppedAt(1, 'ProcessPath')), findsOneWidget);
  });
}
