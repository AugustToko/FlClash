import 'dart:async';

import 'package:flutter/widgets.dart';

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
  }) : state = ValueNotifier(LiveListState<T>()),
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

  void dispose() {
    _isDisposed = true;
    _throttleTimer?.cancel();
    scrollController.dispose();
    state.dispose();
  }
}
