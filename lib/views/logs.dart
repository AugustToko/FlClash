import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'live_list_filters.dart';

class LogsView extends ConsumerStatefulWidget {
  const LogsView({super.key});

  @override
  ConsumerState<LogsView> createState() => _LogsViewState();
}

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

  List<Widget> _buildActions() {
    return [
      IconButton(
        onPressed: () {
          _handleExport();
        },
        icon: const Icon(Icons.save_as_outlined),
      ),
    ];
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleExport() async {
    final res = await appController.safeRun<bool>(() async {
      return await appController.exportLogs();
    }, title: appLocalizations.exportLogs);
    if (res != true) return;
    globalState.showMessage(
      title: appLocalizations.tip,
      message: TextSpan(text: appLocalizations.exportSuccess),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LiveListScaffold<Log>(
      title: appLocalizations.logs,
      controller: _controller,
      actions: _buildActions(),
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
        illustration: LogEmptyIllustration(),
        label: appLocalizations.nullTip(appLocalizations.logs),
      ),
      itemBuilder: (context, log) {
        return LogItem(
          key: Key(log.dateTime),
          log: log,
          onClick: (value) {
            context.commonScaffoldState?.addKeyword(value);
          },
        );
      },
    );
  }
}

class LogItem extends StatelessWidget {
  final Log log;
  final Function(String)? onClick;

  const LogItem({super.key, required this.log, this.onClick});

  @override
  Widget build(BuildContext context) {
    return ListItem(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      onTap: () {},
      title: SelectableText(
        log.payload,
        style: context.textTheme.bodyLarge?.copyWith(color: log.logLevel.color),
      ),
      subtitle: Column(
        children: [
          SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              CommonChip(
                onPressed: () {
                  if (onClick == null) return;
                  onClick!(log.logLevel.name);
                },
                label: log.logLevel.name,
              ),
              Text(
                log.dateTime,
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colorScheme.onSurface.opacity80,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
