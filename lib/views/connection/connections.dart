import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../live_list_filters.dart';
import 'item.dart';

class ConnectionsView extends ConsumerStatefulWidget {
  const ConnectionsView({super.key});

  @override
  ConsumerState<ConnectionsView> createState() => _ConnectionsViewState();
}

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

  Future<void> _handleBlockConnection(String id) async {
    coreController.closeConnection(id);
    await _controller.refresh();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LiveListScaffold<TrackerInfo>(
      title: appLocalizations.connections,
      controller: _controller,
      actions: _buildActions(),
      showScrollBar: false,
      showAutoScrollButton: false,
      enableScrollToEnd: false,
      separatorBuilder: (_) => const Divider(height: 0),
      emptyBuilder: (_) => NullStatus(
        label: appLocalizations.nullTip(appLocalizations.connections),
        illustration: ConnectionEmptyIllustration(),
      ),
      itemBuilder: (context, trackerInfo) {
        return TrackerInfoItem(
          key: Key(trackerInfo.id),
          trackerInfo: trackerInfo,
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
          detailTitle: appLocalizations.details(
            appLocalizations.connection,
          ),
        );
      },
    );
  }
}
