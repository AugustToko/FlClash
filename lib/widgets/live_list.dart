import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/scroll.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/widgets/fade_box.dart';
import 'package:fl_clash/widgets/scaffold.dart';
import 'package:fl_clash/widgets/scroll.dart';
import 'package:flutter/material.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

typedef LiveListMatches<T> =
    bool Function(T item, List<String> keywords, String lowerQuery);

typedef LiveListItemBuilder<T> = Widget Function(BuildContext context, T item);
typedef LiveListSeparatorBuilder = Widget Function(BuildContext context);
typedef LiveListWrapperBuilder =
    Widget Function(BuildContext context, Widget child);
typedef LiveListFabBuilder<T> =
    Widget Function(
      BuildContext context,
      LiveListState<T> state,
      VoidCallback toggleAutoScroll,
    );
typedef LiveListRefresh<T> = Future<List<T>> Function();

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
    this.onRefresh,
    this.pollInterval,
    this.throttleDuration = const Duration(milliseconds: 300),
    double initialScrollOffset = 0,
  }) : state = ValueNotifier(LiveListState<T>()),
       scrollController = ScrollController(
         initialScrollOffset: initialScrollOffset,
       );

  final LiveListMatches<T> matches;
  final LiveListRefresh<T>? onRefresh;
  final Duration? pollInterval;
  final Duration throttleDuration;
  final ValueNotifier<LiveListState<T>> state;
  final ScrollController scrollController;

  Timer? _throttleTimer;
  Timer? _pollTimer;
  bool _isDisposed = false;
  bool _isRefreshing = false;
  bool _refreshQueued = false;
  Completer<void>? _refreshCompleter;
  final ListEquality<T> _equals = ListEquality<T>();

  List<T> get visibleItems {
    final current = state.value;
    final lowerQuery = current.query.toLowerCase().trim();
    return current.items.where((item) {
      return matches(item, current.keywords, lowerQuery);
    }).toList();
  }

  void setItems(List<T> items, {bool throttled = false}) {
    if (_isDisposed) return;
    if (_equals.equals(state.value.items, items)) {
      return;
    }
    if (!throttled) {
      state.value = state.value.copyWith(items: items);
      return;
    }
    _throttleTimer?.cancel();
    _throttleTimer = Timer(throttleDuration, () {
      if (_isDisposed) return;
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

  Future<void> refresh() async {
    if (_isDisposed || onRefresh == null) return;
    if (_isRefreshing) {
      _refreshQueued = true;
      return _refreshCompleter?.future ?? Future.value();
    }
    _isRefreshing = true;
    final completer = Completer<void>();
    // Polling refreshes may not be awaited; attach a no-op handler so
    // completeError does not surface as an unhandled async exception.
    completer.future.catchError((_) {
      return;
    });
    _refreshCompleter = completer;
    try {
      do {
        _refreshQueued = false;
        final items = await onRefresh!();
        if (!_isDisposed) {
          setItems(items);
        }
      } while (_refreshQueued && !_isDisposed);
      if (!completer.isCompleted) {
        completer.complete();
      }
      return completer.future;
    } catch (error, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
      rethrow;
    } finally {
      _isRefreshing = false;
      if (identical(_refreshCompleter, completer)) {
        _refreshCompleter = null;
      }
    }
  }

  void startPolling() {
    if (pollInterval == null || onRefresh == null || _pollTimer != null) return;
    _refreshForPolling();
    _pollTimer = Timer.periodic(pollInterval!, (_) {
      _refreshForPolling();
    });
  }

  void _refreshForPolling() {
    if (_isDisposed) return;
    refresh().catchError((_) {
      return;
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
    this.showScrollBar = true,
    this.trackVisibility = false,
    this.physics,
    this.separatorBuilder,
    this.listWrapperBuilder,
    this.floatingActionButtonBuilder,
  });

  LiveListScaffold.realtime({
    Key? key,
    required String title,
    required LiveListController<T> controller,
    required WidgetBuilder emptyBuilder,
    required LiveListItemBuilder<T> itemBuilder,
    List<Widget>? actions,
    bool trackVisibility = false,
  }) : this(
         key: key,
         title: title,
         controller: controller,
         emptyBuilder: emptyBuilder,
         itemBuilder: itemBuilder,
         actions: actions,
         reverse: true,
         shrinkWrap: true,
         physics: const NextClampingScrollPhysics(),
         trackVisibility: trackVisibility,
         separatorBuilder: (_) => const Divider(height: 0),
         listWrapperBuilder: (_, child) =>
             Align(alignment: Alignment.topCenter, child: child),
         floatingActionButtonBuilder: (_, state, toggleAutoScroll) {
           final autoScrollToEnd = state.autoScrollToEnd;
           return FadeRotationScaleBox(
             child: FloatingActionButton(
               key: ValueKey(autoScrollToEnd),
               onPressed: toggleAutoScroll,
               child: autoScrollToEnd
                   ? const Icon(Icons.block)
                   : const Icon(Icons.vertical_align_top),
             ),
           );
         },
       );

  final String title;
  final LiveListController<T> controller;
  final WidgetBuilder emptyBuilder;
  final LiveListItemBuilder<T> itemBuilder;
  final List<Widget>? actions;
  final bool reverse;
  final bool shrinkWrap;
  final bool enableScrollToEnd;
  final bool showAutoScrollButton;
  final bool showScrollBar;
  final bool trackVisibility;
  final ScrollPhysics? physics;
  final LiveListSeparatorBuilder? separatorBuilder;
  final LiveListWrapperBuilder? listWrapperBuilder;
  final LiveListFabBuilder<T>? floatingActionButtonBuilder;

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
          physics: physics,
          itemCount: separatorBuilder == null
              ? items.length
              : items.isEmpty
              ? 0
              : items.length * 2 - 1,
          itemBuilder: (context, index) {
            if (separatorBuilder == null) {
              return itemBuilder(context, items[index]);
            }
            if (index.isOdd) {
              return separatorBuilder!(context);
            }
            return itemBuilder(context, items[index ~/ 2]);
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
        final floatingActionButton = !showAutoScrollButton || !enableScrollToEnd
            ? null
            : floatingActionButtonBuilder?.call(
                    context,
                    state,
                    controller.toggleAutoScrollToEnd,
                  ) ??
                  FloatingActionButton(
                    onPressed: controller.toggleAutoScrollToEnd,
                    child: Icon(
                      state.autoScrollToEnd
                          ? Icons.block
                          : Icons.vertical_align_top,
                    ),
                  );
        final body = items.isEmpty
            ? emptyBuilder(context)
            : showScrollBar
            ? CommonScrollBar(
                controller: controller.scrollController,
                trackVisibility: trackVisibility,
                child: wrappedContent,
              )
            : wrappedContent;
        return CommonScaffold(
          title: title,
          actions: actions,
          onKeywordsUpdate: controller.setKeywords,
          searchState: AppBarSearchState(onSearch: controller.setQuery),
          floatingActionButton: floatingActionButton,
          body: body,
        );
      },
    );
  }
}
