import 'package:collection/collection.dart';
import 'package:fl_clash/widgets/live_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveListController push updates', () {
    test('applies throttled items, query, keywords, and auto-scroll state',
        () async {
      final controller = LiveListController<String>(
        equals: const ListEquality<String>().equals,
        matches: (item, keywords, lowerQuery) {
          final normalized = item.toLowerCase();
          return keywords.every(normalized.contains) &&
              normalized.contains(lowerQuery);
        },
        throttleDuration: const Duration(milliseconds: 10),
      );

      controller.setItems(const ['alpha', 'beta'], throttled: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.state.value.items, const ['alpha', 'beta']);

      controller.setQuery('al');
      expect(controller.visibleItems, const ['alpha']);

      controller.setKeywords(const ['alpha']);
      expect(controller.state.value.keywords, const ['alpha']);

      controller.toggleAutoScrollToEnd();
      expect(controller.state.value.autoScrollToEnd, isFalse);

      controller.dispose();
    });
  });

  testWidgets('LiveListScaffold renders empty and populated states',
      (tester) async {
    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: LiveListScaffold<String>(
          title: 'Logs',
          controller: controller,
          emptyBuilder: (_) => const Text('EMPTY'),
          itemBuilder: (_, item) => Text('row:$item'),
        ),
      ),
    );

    expect(find.text('EMPTY'), findsOneWidget);

    controller.setItems(const ['alpha']);
    await tester.pump();

    expect(find.text('row:alpha'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    controller.dispose();
  });
}
