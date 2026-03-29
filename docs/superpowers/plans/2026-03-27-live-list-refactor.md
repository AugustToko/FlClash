# Live List Refactor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extract the duplicated real-time list page infrastructure from `LogsView`, `RequestsView`, and `ConnectionsView` into a shared local controller + scaffold while preserving behavior.

**Architecture:** Add one focused shared live-list widget/controller module under `lib/widgets/`, keep page-specific filter logic in a small pure helper under `lib/views/`, and migrate the three pages onto that shared shell one page at a time. Keep existing providers and `coreController` entry points intact, and leave the old Freezed local state types in place for now to avoid unrelated generated-code churn.

**Tech Stack:** Flutter, Riverpod, existing `CommonScaffold`/`CommonScrollBar`/`ScrollToEndBox`, widget tests with `flutter_test`

---

## Preconditions

- This plan assumes the checkout has local path dependencies available, especially `plugins/tray_manager/packages/tray_manager`.
- If package resolution fails before test compilation, initialize submodules first:

```bash
git submodule update --init --recursive
```

- The current workspace may contain unrelated changes. Only stage the files listed in each task.

## File Structure

- Create: `lib/widgets/live_list.dart`
  - Shared `LiveListState<T>`, `LiveListController<T>`, and `LiveListScaffold<T>`
- Modify: `lib/widgets/widgets.dart`
  - Export the new shared live-list module
- Create: `lib/views/live_list_filters.dart`
  - Pure reusable predicate functions for `Log` and `TrackerInfo`
- Modify: `lib/views/logs.dart`
  - Replace page-owned notifier/scroll shell with shared live-list infrastructure
- Modify: `lib/views/connection/requests.dart`
  - Replace page-owned notifier/scroll shell with shared live-list infrastructure
- Modify: `lib/views/connection/connections.dart`
  - Replace page-owned notifier/timer/scroll shell with shared live-list infrastructure and shared polling hook
- Create: `test/widgets/live_list_test.dart`
  - Widget and controller coverage for shared state transitions, scaffold rendering, filtering helpers, and polling lifecycle

## Task 1: Build The Shared Live List Controller

**Files:**
- Create: `lib/widgets/live_list.dart`
- Modify: `lib/widgets/widgets.dart`
- Test: `test/widgets/live_list_test.dart`

- [ ] **Step 1: Write the failing controller tests**

```dart
import 'package:collection/collection.dart';
import 'package:fl_clash/widgets/live_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveListController push updates', () {
    test('applies throttled items, query, keywords, and auto-scroll state', () async {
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
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "LiveListController push updates"
```

Expected: FAIL with missing `LiveListController` / `LiveListState` symbols.

- [ ] **Step 3: Implement the minimal shared controller**

```dart
typedef LiveListMatches<T> = bool Function(
  T item,
  List<String> keywords,
  String lowerQuery,
);

typedef LiveListEquals<T> = bool Function(List<T> previous, List<T> next);

class LiveListState<T> {
  final List<T> items;
  final List<String> keywords;
  final String query;
  final bool autoScrollToEnd;

  const LiveListState({
    this.items = const [],
    this.keywords = const [],
    this.query = '',
    this.autoScrollToEnd = true,
  });

  LiveListState<T> copyWith({
    List<T>? items,
    List<String>? keywords,
    String? query,
    bool? autoScrollToEnd,
  }) {
    return LiveListState<T>(
      items: items ?? this.items,
      keywords: keywords ?? this.keywords,
      query: query ?? this.query,
      autoScrollToEnd: autoScrollToEnd ?? this.autoScrollToEnd,
    );
  }
}

class LiveListController<T> {
  LiveListController({
    required this.matches,
    this.equals,
    this.throttleDuration = const Duration(milliseconds: 300),
    double initialScrollOffset = 0,
  }) : state = ValueNotifier(const LiveListState<T>()),
       scrollController = ScrollController(
         initialScrollOffset: initialScrollOffset,
       );

  final LiveListMatches<T> matches;
  final LiveListEquals<T>? equals;
  final Duration throttleDuration;
  final ValueNotifier<LiveListState<T>> state;
  final ScrollController scrollController;

  Timer? _throttleTimer;
  bool _isDisposed = false;

  List<T> get visibleItems {
    final current = state.value;
    final lowerQuery = current.query.toLowerCase().trim();
    return current.items.where((item) {
      return matches(item, current.keywords, lowerQuery);
    }).toList();
  }

  void setItems(List<T> items, {bool throttled = false}) {
    if (_isDisposed) return;
    if (equals != null && equals!(state.value.items, items)) {
      return;
    }
    if (!throttled) {
      state.value = state.value.copyWith(items: items);
      return;
    }
    _throttleTimer?.cancel();
    _throttleTimer = Timer(throttleDuration, () {
      state.value = state.value.copyWith(items: items);
    });
  }

  void setQuery(String query) {
    if (_isDisposed) return;
    state.value = state.value.copyWith(query: query);
  }

  void setKeywords(List<String> keywords) {
    if (_isDisposed) return;
    state.value = state.value.copyWith(keywords: keywords);
  }

  void toggleAutoScrollToEnd() {
    if (_isDisposed) return;
    state.value = state.value.copyWith(
      autoScrollToEnd: !state.value.autoScrollToEnd,
    );
  }

  void dispose() {
    _isDisposed = true;
    _throttleTimer?.cancel();
    scrollController.dispose();
    state.dispose();
  }
}
```

And export it:

```dart
export 'live_list.dart';
```

- [ ] **Step 4: Run the test to verify it passes**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "LiveListController push updates"
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add test/widgets/live_list_test.dart lib/widgets/live_list.dart lib/widgets/widgets.dart
git commit -m "feat: add shared live list controller"
```

## Task 2: Build The Shared Live List Scaffold

**Files:**
- Modify: `lib/widgets/live_list.dart`
- Test: `test/widgets/live_list_test.dart`

- [ ] **Step 1: Write the failing scaffold test**

```dart
testWidgets('LiveListScaffold renders empty and populated states', (tester) async {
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
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "LiveListScaffold renders empty and populated states"
```

Expected: FAIL with missing `LiveListScaffold`.

- [ ] **Step 3: Implement the shared scaffold**

```dart
typedef LiveListItemBuilder<T> = Widget Function(BuildContext context, T item);

class LiveListScaffold<T> extends StatelessWidget {
  const LiveListScaffold({
    super.key,
    required this.title,
    required this.controller,
    required this.emptyBuilder,
    required this.itemBuilder,
    this.actions,
    this.reverse = false,
    this.shrinkWrap = false,
    this.enableScrollToEnd = true,
    this.showAutoScrollButton = true,
    this.trackVisibility = false,
    this.listWrapperBuilder,
  });

  final String title;
  final LiveListController<T> controller;
  final WidgetBuilder emptyBuilder;
  final LiveListItemBuilder<T> itemBuilder;
  final List<Widget>? actions;
  final bool reverse;
  final bool shrinkWrap;
  final bool enableScrollToEnd;
  final bool showAutoScrollButton;
  final bool trackVisibility;
  final Widget Function(BuildContext context, Widget child)? listWrapperBuilder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<LiveListState<T>>(
      valueListenable: controller.state,
      builder: (context, state, _) {
        final items = controller.visibleItems;
        final listView = SuperListView.builder(
          controller: controller.scrollController,
          reverse: reverse,
          shrinkWrap: shrinkWrap,
          itemCount: items.length,
          itemBuilder: (context, index) {
            return itemBuilder(context, items[index]);
          },
        );
        final content = enableScrollToEnd
            ? ScrollToEndBox<T>(
                controller: controller.scrollController,
                dataSource: items,
                enable: state.autoScrollToEnd,
                onCancelToEnd: () {
                  if (state.autoScrollToEnd) {
                    controller.toggleAutoScrollToEnd();
                  }
                },
                child: listView,
              )
            : listView;
        final wrappedContent = listWrapperBuilder == null
            ? content
            : listWrapperBuilder!(context, content);
        return CommonScaffold(
          title: title,
          actions: actions,
          onKeywordsUpdate: controller.setKeywords,
          searchState: AppBarSearchState(onSearch: controller.setQuery),
          floatingActionButton: !showAutoScrollButton || !enableScrollToEnd
              ? null
              : FloatingActionButton(
                  onPressed: controller.toggleAutoScrollToEnd,
                  child: Icon(
                    state.autoScrollToEnd
                        ? Icons.block
                        : Icons.vertical_align_top,
                  ),
                ),
          body: items.isEmpty
              ? emptyBuilder(context)
              : CommonScrollBar(
                  controller: controller.scrollController,
                  trackVisibility: trackVisibility,
                  child: wrappedContent,
                ),
        );
      },
    );
  }
}
```

- [ ] **Step 4: Run the scaffold tests**

Run:

```bash
flutter test test/widgets/live_list_test.dart
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add test/widgets/live_list_test.dart lib/widgets/live_list.dart
git commit -m "feat: add shared live list scaffold"
```

## Task 3: Refactor LogsView Onto The Shared Live List

**Files:**
- Create: `lib/views/live_list_filters.dart`
- Modify: `lib/views/logs.dart`
- Test: `test/widgets/live_list_test.dart`

- [ ] **Step 1: Write the failing log filter test**

```dart
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/live_list_filters.dart';

test('matchesLog preserves payload and level filtering', () {
  final log = Log(
    logLevel: LogLevel.warning,
    payload: 'dns timeout',
    dateTime: '2026-03-27 12:00:00',
  );

  expect(matchesLog(log, const [], 'dns'), isTrue);
  expect(matchesLog(log, const ['warning'], 'dns'), isTrue);
  expect(matchesLog(log, const ['error'], 'dns'), isFalse);
  expect(matchesLog(log, const [], 'proxy'), isFalse);
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "matchesLog preserves payload and level filtering"
```

Expected: FAIL with missing `matchesLog`.

- [ ] **Step 3: Implement the log filter helper and migrate `LogsView`**

```dart
bool matchesLog(Log log, List<String> keywords, String lowerQuery) {
  final logLevelName = log.logLevel.name.toLowerCase();
  return keywords.every((keyword) => logLevelName == keyword) &&
      (log.payload.toLowerCase().contains(lowerQuery) ||
          logLevelName.contains(lowerQuery));
}
```

Refactor the page to use the shared controller:

```dart
class _LogsViewState extends ConsumerState<LogsView> {
  late final LiveListController<Log> _controller;

  @override
  void initState() {
    super.initState();
    _controller = LiveListController<Log>(
      matches: matchesLog,
      equals: logListEquality.equals,
      initialScrollOffset: double.maxFinite,
    );
    _controller.setItems(ref.read(logsProvider).list);
    ref.listenManual(logsProvider.select((state) => state.list), (prev, next) {
      _controller.setItems(next, throttled: true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LiveListScaffold<Log>(
      title: appLocalizations.logs,
      controller: _controller,
      reverse: true,
      shrinkWrap: true,
      enableScrollToEnd: true,
      listWrapperBuilder: (_, child) => Align(
        alignment: Alignment.topCenter,
        child: child,
      ),
      emptyBuilder: (_) => NullStatus(
        illustration: LogEmptyIllustration(),
        label: appLocalizations.nullTip(appLocalizations.logs),
      ),
      actions: _buildActions(),
      itemBuilder: (_, log) => LogItem(
        key: Key(log.dateTime),
        log: log,
        onClick: (value) {
          context.commonScaffoldState?.addKeyword(value);
        },
      ),
    );
  }
}
```

- [ ] **Step 4: Run the log filter test**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "matchesLog preserves payload and level filtering"
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/views/live_list_filters.dart lib/views/logs.dart test/widgets/live_list_test.dart
git commit -m "refactor: move logs view to shared live list"
```

## Task 4: Refactor RequestsView Onto The Shared Live List

**Files:**
- Modify: `lib/views/connection/requests.dart`
- Modify: `lib/views/live_list_filters.dart`
- Test: `test/widgets/live_list_test.dart`

- [ ] **Step 1: Write the failing tracker filter test**

```dart
test('matchesTrackerInfo preserves query and keyword behavior', () {
  final tracker = TrackerInfo(
    id: '1',
    start: DateTime.parse('2026-03-27T12:00:00Z'),
    metadata: Metadata(
      host: 'example.com',
      destinationIP: '1.1.1.1',
      destinationPort: '443',
      process: 'chrome',
      network: 'tcp',
    ),
    chains: const ['ProxyA'],
    rule: 'DOMAIN',
    rulePayload: 'example.com',
  );

  expect(matchesTrackerInfo(tracker, const [], 'example'), isTrue);
  expect(matchesTrackerInfo(tracker, const ['ProxyA'], 'chrome'), isTrue);
  expect(matchesTrackerInfo(tracker, const ['DIRECT'], 'chrome'), isFalse);
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "matchesTrackerInfo preserves query and keyword behavior"
```

Expected: FAIL with missing `matchesTrackerInfo`.

- [ ] **Step 3: Implement the tracker filter helper and migrate `RequestsView`**

```dart
bool matchesTrackerInfo(
  TrackerInfo trackerInfo,
  List<String> keywords,
  String lowerQuery,
) {
  final chains = trackerInfo.chains;
  final process = trackerInfo.metadata.process;
  final networkText = trackerInfo.metadata.network.toLowerCase();
  final hostText = trackerInfo.metadata.host.toLowerCase();
  final destinationIPText = trackerInfo.metadata.destinationIP.toLowerCase();
  final processText = process.toLowerCase();
  final chainsText = chains.join('').toLowerCase();

  return {...chains, process}.containsAll(keywords) &&
      (networkText.contains(lowerQuery) ||
          hostText.contains(lowerQuery) ||
          destinationIPText.contains(lowerQuery) ||
          processText.contains(lowerQuery) ||
          chainsText.contains(lowerQuery));
}
```

Then migrate the page:

```dart
class _RequestsViewState extends ConsumerState<RequestsView> {
  late final LiveListController<TrackerInfo> _controller;

  @override
  void initState() {
    super.initState();
    _controller = LiveListController<TrackerInfo>(
      matches: matchesTrackerInfo,
      equals: trackerInfoListEquality.equals,
      initialScrollOffset: double.maxFinite,
    );
    _controller.setItems(ref.read(requestsProvider).list);
    ref.listenManual(requestsProvider.select((state) => state.list), (
      prev,
      next,
    ) {
      _controller.setItems(next, throttled: true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LiveListScaffold<TrackerInfo>(
      title: appLocalizations.requests,
      controller: _controller,
      reverse: true,
      shrinkWrap: true,
      enableScrollToEnd: true,
      trackVisibility: false,
      listWrapperBuilder: (_, child) => Align(
        alignment: Alignment.topCenter,
        child: child,
      ),
      emptyBuilder: (_) => NullStatus(
        label: appLocalizations.nullTip(appLocalizations.requests),
      ),
      itemBuilder: (_, trackerInfo) => TrackerInfoItem(
        key: Key(trackerInfo.id),
        trackerInfo: trackerInfo,
        detailTitle: appLocalizations.details(appLocalizations.request),
        onClickKeyword: (value) {
          context.commonScaffoldState?.addKeyword(value);
        },
      ),
    );
  }
}
```

- [ ] **Step 4: Run the tracker filter test**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "matchesTrackerInfo preserves query and keyword behavior"
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/views/live_list_filters.dart lib/views/connection/requests.dart test/widgets/live_list_test.dart
git commit -m "refactor: move requests view to shared live list"
```

## Task 5: Refactor ConnectionsView Onto The Shared Live List Polling Path

**Files:**
- Modify: `lib/widgets/live_list.dart`
- Modify: `lib/views/connection/connections.dart`
- Test: `test/widgets/live_list_test.dart`

- [ ] **Step 1: Write the failing polling lifecycle test**

```dart
testWidgets('LiveListController polling stops after dispose', (tester) async {
  var refreshCalls = 0;

  final controller = LiveListController<String>(
    matches: (item, keywords, lowerQuery) => true,
    pollInterval: const Duration(milliseconds: 20),
    onRefresh: () async {
      refreshCalls += 1;
      return ['item-$refreshCalls'];
    },
  )..startPolling();

  await tester.pump();
  expect(controller.state.value.items, const ['item-1']);

  controller.dispose();
  await tester.pump(const Duration(milliseconds: 40));
  expect(refreshCalls, 1);
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run:

```bash
flutter test test/widgets/live_list_test.dart --plain-name "LiveListController polling stops after dispose"
```

Expected: FAIL with missing polling API on `LiveListController`.

- [ ] **Step 3: Add polling support and migrate `ConnectionsView`**

Extend the controller:

```dart
typedef LiveListRefresh<T> = Future<List<T>> Function();

class LiveListController<T> {
  LiveListController({
    required this.matches,
    this.equals,
    this.onRefresh,
    this.pollInterval,
    this.throttleDuration = const Duration(milliseconds: 300),
    double initialScrollOffset = 0,
  }) : state = ValueNotifier(const LiveListState<T>()),
       scrollController = ScrollController(
         initialScrollOffset: initialScrollOffset,
       );

  final LiveListRefresh<T>? onRefresh;
  final Duration? pollInterval;
  Timer? _pollTimer;

  Future<void> refresh() async {
    if (_isDisposed || onRefresh == null) return;
    final items = await onRefresh!();
    if (_isDisposed) return;
    state.value = state.value.copyWith(items: items);
  }

  void startPolling() {
    if (pollInterval == null || onRefresh == null || _pollTimer != null) return;
    refresh();
    _pollTimer = Timer.periodic(pollInterval!, (_) {
      refresh();
    });
  }

  void dispose() {
    _isDisposed = true;
    _pollTimer?.cancel();
    _throttleTimer?.cancel();
    scrollController.dispose();
    state.dispose();
  }
}
```

Then migrate the page:

```dart
class _ConnectionsViewState extends ConsumerState<ConnectionsView> {
  late final LiveListController<TrackerInfo> _controller;

  @override
  void initState() {
    super.initState();
    _controller = LiveListController<TrackerInfo>(
      matches: matchesTrackerInfo,
      onRefresh: coreController.getConnections,
      pollInterval: const Duration(seconds: 1),
    )..startPolling();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleBlockConnection(String id) async {
    coreController.closeConnection(id);
    await _controller.refresh();
  }

  List<Widget> _buildActions() {
    return [
      IconButton(
        onPressed: () async {
          coreController.closeConnections();
          await _controller.refresh();
        },
        icon: const Icon(Icons.delete_sweep_outlined),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return LiveListScaffold<TrackerInfo>(
      title: appLocalizations.connections,
      controller: _controller,
      enableScrollToEnd: false,
      showAutoScrollButton: false,
      actions: _buildActions(),
      emptyBuilder: (_) => NullStatus(
        label: appLocalizations.nullTip(appLocalizations.connections),
        illustration: ConnectionEmptyIllustration(),
      ),
      itemBuilder: (_, trackerInfo) => TrackerInfoItem(
        key: Key(trackerInfo.id),
        trackerInfo: trackerInfo,
        detailTitle: appLocalizations.details(appLocalizations.connection),
        onClickKeyword: (value) {
          context.commonScaffoldState?.addKeyword(value);
        },
        trailing: IconButton(
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(minimumSize: Size.zero),
          icon: const Icon(Icons.block),
          onPressed: () {
            _handleBlockConnection(trackerInfo.id);
          },
        ),
      ),
    );
  }
}
```

- [ ] **Step 4: Run the polling test and full shared test file**

Run:

```bash
flutter test test/widgets/live_list_test.dart
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/live_list.dart lib/views/connection/connections.dart test/widgets/live_list_test.dart
git commit -m "refactor: move connections view to shared live list"
```

## Task 6: Format And Verify The Refactor

**Files:**
- Modify: `lib/widgets/live_list.dart`
- Modify: `lib/widgets/widgets.dart`
- Modify: `lib/views/live_list_filters.dart`
- Modify: `lib/views/logs.dart`
- Modify: `lib/views/connection/requests.dart`
- Modify: `lib/views/connection/connections.dart`
- Test: `test/widgets/live_list_test.dart`

- [ ] **Step 1: Format the touched files**

Run:

```bash
dart format \
  lib/widgets/live_list.dart \
  lib/widgets/widgets.dart \
  lib/views/live_list_filters.dart \
  lib/views/logs.dart \
  lib/views/connection/requests.dart \
  lib/views/connection/connections.dart \
  test/widgets/live_list_test.dart
```

Expected: formatter reports the listed files were updated or already formatted.

- [ ] **Step 2: Run the shared widget test suite**

Run:

```bash
flutter test test/widgets/live_list_test.dart
```

Expected: PASS

- [ ] **Step 3: Run targeted static analysis**

Run:

```bash
dart analyze \
  lib/widgets/live_list.dart \
  lib/widgets/widgets.dart \
  lib/views/live_list_filters.dart \
  lib/views/logs.dart \
  lib/views/connection/requests.dart \
  lib/views/connection/connections.dart \
  test/widgets/live_list_test.dart
```

Expected: PASS with no errors. If package resolution fails before analysis because `plugins/tray_manager` is missing, record the blocker and do not claim analysis passed.

- [ ] **Step 4: Inspect the final diff before commit**

Run:

```bash
git diff -- \
  lib/widgets/live_list.dart \
  lib/widgets/widgets.dart \
  lib/views/live_list_filters.dart \
  lib/views/logs.dart \
  lib/views/connection/requests.dart \
  lib/views/connection/connections.dart \
  test/widgets/live_list_test.dart
```

Expected: only the planned shared live-list and target page changes are present.

- [ ] **Step 5: Commit the verification pass**

```bash
git add \
  lib/widgets/live_list.dart \
  lib/widgets/widgets.dart \
  lib/views/live_list_filters.dart \
  lib/views/logs.dart \
  lib/views/connection/requests.dart \
  lib/views/connection/connections.dart \
  test/widgets/live_list_test.dart
git commit -m "refactor: unify live list page infrastructure"
```
