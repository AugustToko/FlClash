import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/http_map_local.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  Future<void> open(
    WidgetTester tester, {
    List<HttpMapLocalRule> rules = const [],
    Locale locale = const Locale('en'),
    Size size = const Size(600, 980),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container.read(viewSizeProvider.notifier).update((_) => size);
    container
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(httpMapLocalRules: rules));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(locale: locale, child: const HttpMapLocalView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String field, String value) async {
    final wrapper = find.byKey(ValueKey('http-map-local-$field'));
    final target = field == 'body'
        ? wrapper
        : find.descendant(of: wrapper, matching: find.byType(TextField));
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        field == 'body' ? 200 : -200,
        scrollable: find
            .descendant(
              of: find.byType(FormPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    await tester.ensureVisible(target);
    await tester.enterText(target, value);
    await tester.pump();
  }

  testWidgets('rules stay saved while the live option is switched off', (
    tester,
  ) async {
    const rule = HttpMapLocalRule(url: 'http://example.test/api', body: 'ok');
    await open(tester, rules: [rule]);
    expect(find.text('HTTP Map Local'), findsOneWidget);
    expect(container.read(coreOptionsProvider).httpMapLocal, isEmpty);
    await tap(tester, find.text('Enabled'));
    expect(container.read(coreOptionsProvider).httpMapLocal, [rule]);
    await tap(tester, find.text('Enabled'));
    expect(container.read(coreOptionsProvider).httpMapLocal, isEmpty);
    expect(container.read(networkSettingProvider).httpMapLocalRules, [rule]);
  });

  testWidgets('form rejects HTTPS then saves a custom response', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, find.byTooltip('Add'));
    await fill(tester, 'url', 'https://example.test/api');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Enter an HTTP URL without'), findsOneWidget);
    expect(container.read(networkSettingProvider).httpMapLocalRules, isEmpty);
    await fill(tester, 'url', 'http://example.test/api');
    await fill(tester, 'status', '404');
    await fill(tester, 'content-type', 'application/json');
    await fill(tester, 'body', '{"message":"missing"}');
    await tap(tester, find.byTooltip('Save'));
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      const HttpMapLocalRule(
        url: 'http://example.test/api',
        status: 404,
        contentType: 'application/json',
        body: '{"message":"missing"}',
      ),
    ]);
    expect(find.text('http://example.test/api'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid input is rejected without silently truncating it', (
    tester,
  ) async {
    await open(tester, size: const Size(360, 800));
    await tap(tester, find.byTooltip('Add'));
    await fill(tester, 'url', 'http://example.test/api');
    for (final status in ['4040', '4.04', '0x194', '0404', '+404']) {
      await fill(tester, 'status', status);
      await tap(tester, find.byTooltip('Save'));
      expect(find.textContaining('Use a status from'), findsOneWidget);
      expect(container.read(networkSettingProvider).httpMapLocalRules, isEmpty);
    }
    await fill(tester, 'status', '200');
    final body = 'a' * (maxHttpMapLocalBodyBytes + 1);
    await fill(tester, 'body', body);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('http-map-local-body')))
          .controller!
          .text,
      body,
    );
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('exceeds 64 KiB'), findsOneWidget);
    expect(container.read(networkSettingProvider).httpMapLocalRules, isEmpty);
    await fill(tester, 'body', 'ok');
    await fill(tester, 'url', 'http://example.test/${'a' * 4096}');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Enter an HTTP URL without'), findsOneWidget);
    await fill(tester, 'url', 'http://example.test/api');
    await fill(tester, 'content-type', 'text/plain; value="${'a' * 256}"');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Enter a valid content type'), findsOneWidget);
    expect(container.read(networkSettingProvider).httpMapLocalRules, isEmpty);
    await fill(tester, 'content-type', 'text/plain');
    await tap(tester, find.byTooltip('Save'));
    expect(
      container.read(networkSettingProvider).httpMapLocalRules.single.body,
      'ok',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing refuses normalized duplicates', (tester) async {
    const first = HttpMapLocalRule(url: 'http://example.test/a');
    const second = HttpMapLocalRule(url: 'http://example.test/b');
    await open(tester, rules: [first, second]);
    await tap(tester, find.text(second.url));
    await fill(tester, 'url', 'http://EXAMPLE.test:80/a');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Another rule already matches'), findsOneWidget);
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      first,
      second,
    ]);
  });

  testWidgets(
    'an open editor does not overwrite a concurrently replaced rule',
    (tester) async {
      const rule = HttpMapLocalRule(
        url: 'http://example.test/api',
        body: 'old',
      );
      await open(tester, rules: [rule]);
      await tap(tester, find.text(rule.url));
      final replaced = rule.copyWith(body: 'replaced externally');
      container
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith(httpMapLocalRules: [replaced]));
      await fill(tester, 'body', 'stale editor');
      await tap(tester, find.byTooltip('Save'));
      expect(container.read(networkSettingProvider).httpMapLocalRules, [
        replaced,
      ]);
      expect(find.textContaining('The rules changed while'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('repairs a disabled backup one row at a time before enabling', (
    tester,
  ) async {
    const invalidUrl = HttpMapLocalRule(url: 'https://example.test/a');
    const invalidStatus = HttpMapLocalRule(
      url: 'http://example.test/b',
      status: 304,
    );
    final first = invalidUrl.copyWith(url: 'http://example.test/a');
    final second = invalidStatus.copyWith(status: 404);
    await open(tester, rules: [invalidUrl, invalidStatus]);

    await tap(tester, find.text(invalidUrl.url));
    await fill(tester, 'url', 'http://EXAMPLE.test:80/b');
    await tap(tester, find.byTooltip('Save'));
    expect(find.textContaining('Another rule already matches'), findsOneWidget);
    await fill(tester, 'url', first.url);
    await tap(tester, find.byTooltip('Save'));
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      first,
      invalidStatus,
    ]);
    await tap(tester, find.text('Enabled'));
    expect(container.read(networkSettingProvider).httpMapLocalEnabled, isFalse);
    expect(container.read(coreOptionsProvider).httpMapLocal, isEmpty);

    await tap(tester, find.text(invalidStatus.url));
    await fill(tester, 'status', '404');
    await tap(tester, find.byTooltip('Save'));
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      first,
      second,
    ]);
    expect(container.read(coreOptionsProvider).httpMapLocal, isEmpty);
    await tap(tester, find.text('Enabled'));
    expect(container.read(coreOptionsProvider).httpMapLocal, [first, second]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing an identical duplicate replaces only the selected row', (
    tester,
  ) async {
    const duplicate = HttpMapLocalRule(url: 'http://example.test/a');
    const middle = HttpMapLocalRule(url: 'http://example.test/b');
    final changed = duplicate.copyWith(url: 'http://example.test/c');
    await open(tester, rules: [duplicate, middle, duplicate]);
    await tap(tester, find.text(duplicate.url).last);
    await fill(tester, 'url', changed.url);
    await tap(tester, find.byTooltip('Save'));
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      duplicate,
      middle,
      changed,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting an identical duplicate keeps the other occurrence', (
    tester,
  ) async {
    const duplicate = HttpMapLocalRule(url: 'http://example.test/a');
    const middle = HttpMapLocalRule(url: 'http://example.test/b');
    await open(tester, rules: [duplicate, middle, duplicate]);
    await tester.longPress(find.text(duplicate.url).last);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      duplicate,
      middle,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirming a stale deletion leaves a reordered list intact', (
    tester,
  ) async {
    const first = HttpMapLocalRule(url: 'http://example.test/a');
    const second = HttpMapLocalRule(url: 'http://example.test/b');
    await open(tester, rules: [first, second]);
    await tester.longPress(find.text(second.url));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Delete'));
    container
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(httpMapLocalRules: [second, first]));
    await tester.pump();
    await tap(tester, find.text('Delete').last);
    expect(container.read(networkSettingProvider).httpMapLocalRules, [
      second,
      first,
    ]);
    expect(find.textContaining('The rules changed while'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a full list builds visible rows and scrolls to the last one', (
    tester,
  ) async {
    final rules = [
      for (var index = 0; index < maxHttpMapLocalRules; index++)
        HttpMapLocalRule(url: 'http://example.test/$index'),
    ];
    await open(tester, rules: rules, size: const Size(360, 800));
    expect(find.text(rules.first.url), findsOneWidget);
    expect(find.text(rules.last.url, skipOffstage: false), findsNothing);
    await tester.scrollUntilVisible(
      find.text(rules.last.url),
      450,
      scrollable: find
          .descendant(
            of: find.byType(PrismListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text(rules.last.url));
    await fill(tester, 'status', '500');
    await tap(tester, find.byTooltip('Save'));
    final saved = container.read(networkSettingProvider).httpMapLocalRules;
    expect(saved.take(rules.length - 1), rules.take(rules.length - 1));
    expect(saved.last, rules.last.copyWith(status: 500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chinese settings and form fit a narrow phone', (tester) async {
    await open(tester, locale: const Locale('zh'), size: const Size(360, 800));
    expect(find.text('HTTP 本地映射'), findsOneWidget);
    await tap(tester, find.byTooltip('添加'));
    await fill(tester, 'url', 'http://example.test/');
    await fill(tester, 'body', '本地响应');
    await tap(tester, find.byTooltip('保存'));
    expect(
      container.read(networkSettingProvider).httpMapLocalRules.single.body,
      '本地响应',
    );
    expect(tester.takeException(), isNull);
  });
}
