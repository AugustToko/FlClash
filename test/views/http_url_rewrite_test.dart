import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/http_url_rewrite.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  const redirect = HttpUrlRewriteRule(
    pattern: 'http://a.test/files/*',
    action: HttpUrlRewriteAction.redirect307,
    destination: r'https://b.test/target/$1',
  );
  const reject = HttpUrlRewriteRule(
    pattern: 'http://a.test/files/private',
    action: HttpUrlRewriteAction.reject,
  );

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  List<HttpUrlRewriteRule> saved() =>
      container.read(networkSettingProvider).httpUrlRewriteRules;

  List<HttpUrlRewriteRule> active() =>
      container.read(coreOptionsProvider).httpUrlRewrite;

  void replace(List<HttpUrlRewriteRule> rules) {
    container
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(httpUrlRewriteRules: rules));
  }

  Future<void> open(
    WidgetTester tester, {
    List<HttpUrlRewriteRule> rules = const [],
    Locale locale = const Locale('en'),
    Size size = const Size(600, 980),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container.read(viewSizeProvider.notifier).update((_) => size);
    replace(rules);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(locale: locale, child: const HttpUrlRewriteView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
  }

  Finder field(String name) => find.descendant(
    of: find.byKey(ValueKey('http-url-rewrite-$name')),
    matching: find.byType(TextField),
  );

  Future<void> fill(WidgetTester tester, String name, String value) async {
    final target = field(name);
    await tester.ensureVisible(target);
    await tester.enterText(target, value);
    await tester.pump();
  }

  testWidgets('a redirect needs an HTTP source and a safe destination', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('HTTP URL Rewrite'), findsOneWidget);
    expect(find.text('No Rules yet'), findsOneWidget);
    await tap(tester, find.byTooltip('Add'));
    await fill(tester, 'pattern', 'https://a.test/files/*');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Enter an HTTP URL without'), findsOneWidget);
    await fill(tester, 'pattern', redirect.pattern);
    await fill(tester, 'destination', r'https://$1/path');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Enter an HTTP or HTTPS URL'), findsOneWidget);
    await fill(tester, 'destination', r'http://A.test:80/files/$1');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('avoid a redirect loop'), findsOneWidget);
    expect(saved(), isEmpty);
    await fill(tester, 'destination', redirect.destination);
    await tap(tester, find.text('Action'));
    await tap(tester, find.text('Redirect (307)'));
    await tap(tester, find.byTooltip('Save'));
    expect(saved(), [redirect]);
    expect(active(), isEmpty);
    await tap(tester, find.text('Enabled'));
    expect(active(), [redirect]);
    await tap(tester, find.text('Enabled'));
    expect(active(), isEmpty);
    expect(saved(), [redirect]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing to block clears the destination and updates live', (
    tester,
  ) async {
    await open(tester, rules: [redirect]);
    await tap(tester, find.text('Enabled'));
    await tap(tester, find.text(redirect.pattern));
    await tap(tester, find.text('Action'));
    await tap(tester, find.text('Block (403)'));
    expect(field('destination'), findsNothing);
    await fill(tester, 'pattern', reject.pattern);
    await tap(tester, find.byTooltip('Save'));
    expect(active(), [reject]);
    expect(saved(), [reject]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reordering updates first-match priority without losing either rule',
    (tester) async {
      await open(tester, rules: [redirect, reject]);
      await tap(tester, find.text('Enabled'));
      await tap(tester, find.byTooltip('Sort'));
      expect(find.byType(SortHandle), findsNWidgets(2));
      final first = tester.getCenter(find.byType(SortHandle).first);
      final last = tester.getCenter(find.byType(SortHandle).last);
      final gesture = await tester.startGesture(first);
      await tester.pump(const Duration(milliseconds: 600));
      for (var step = 0; step < 4; step++) {
        await gesture.moveBy(Offset(0, (last.dy - first.dy) / 4 + 6));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(active(), [reject, redirect]);
      expect(saved(), [reject, redirect]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a disabled backup can be repaired one rule at a time', (
    tester,
  ) async {
    final broken = redirect.copyWith(destination: 'http://invalid.test:0/');
    final damaged = reject.copyWith(pattern: 'https://a.test/private');
    await open(tester, rules: [broken, damaged]);
    await tap(tester, find.text(redirect.pattern));
    await fill(tester, 'destination', redirect.destination);
    await tap(tester, find.byTooltip('Save'));
    expect(saved(), [redirect, damaged]);
    await tap(tester, find.text('Enabled'));
    expect(active(), isEmpty);
    expect(
      container.read(networkSettingProvider).httpUrlRewriteEnabled,
      isFalse,
    );
    await tap(tester, find.text(damaged.pattern));
    await fill(tester, 'pattern', 'http://A.test:80/files/*');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Another rule already matches'), findsOneWidget);
    await fill(tester, 'pattern', reject.pattern);
    await tap(tester, find.byTooltip('Save'));
    await tap(tester, find.text('Enabled'));
    expect(active(), [redirect, reject]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting one identical rule preserves the other occurrence', (
    tester,
  ) async {
    await open(tester, rules: [reject, redirect, reject]);
    await tester.longPress(find.text(reject.pattern).last);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(saved(), [reject, redirect]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stale editor cannot overwrite a newer rule order', (
    tester,
  ) async {
    await open(tester, rules: [reject, redirect]);
    await tap(tester, find.text(reject.pattern));
    replace([redirect, reject]);
    await fill(tester, 'pattern', 'http://c.test/');
    await tap(tester, find.byTooltip('Save'));
    expect(saved(), [redirect, reject]);
    expect(find.textContaining('The rules changed while'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the complete list is lazy and scrolls to the last rule', (
    tester,
  ) async {
    final rules = [
      for (var i = 0; i < maxHttpUrlRewriteRules; i++)
        reject.copyWith(pattern: 'http://a.test/$i'),
    ];
    await open(tester, rules: rules, size: const Size(360, 800));
    expect(find.text(rules.first.pattern), findsOneWidget);
    expect(find.text(rules.last.pattern, skipOffstage: false), findsNothing);
    await tester.scrollUntilVisible(
      find.text(rules.last.pattern),
      450,
      scrollable: find
          .descendant(
            of: find.byType(PrismReorderableListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text(rules.last.pattern));
    await fill(tester, 'pattern', reject.pattern);
    await tap(tester, find.byTooltip('Save'));
    expect(saved().last, reject);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chinese settings and form fit a narrow screen', (tester) async {
    await open(tester, locale: const Locale('zh'), size: const Size(360, 800));
    expect(find.text('HTTP URL 重写'), findsOneWidget);
    await tap(tester, find.byTooltip('添加'));
    await fill(tester, 'pattern', redirect.pattern);
    await fill(tester, 'destination', redirect.destination);
    await tap(tester, find.byTooltip('保存'));
    expect(saved(), [
      redirect.copyWith(action: HttpUrlRewriteAction.redirect302),
    ]);
    expect(tester.takeException(), isNull);
  });
}
