import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'item.dart';
import '../live_list_filters.dart';

class RequestsView extends ConsumerStatefulWidget {
  const RequestsView({super.key});

  @override
  ConsumerState<RequestsView> createState() => _RequestsViewState();
}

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
      physics: NextClampingScrollPhysics(),
      separatorBuilder: (_) => const Divider(height: 0),
      listWrapperBuilder: (_, child) => Align(
        alignment: Alignment.topCenter,
        child: child,
      ),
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
      emptyBuilder: (_) => NullStatus(
        label: appLocalizations.nullTip(appLocalizations.requests),
      ),
      itemBuilder: (context, trackerInfo) {
        return TrackerInfoItem(
          key: Key(trackerInfo.id),
          trackerInfo: trackerInfo,
          onClickKeyword: (value) {
            context.commonScaffoldState?.addKeyword(value);
          },
          detailTitle: appLocalizations.details(
            appLocalizations.request,
          ),
        );
      },
    );
  }
}
