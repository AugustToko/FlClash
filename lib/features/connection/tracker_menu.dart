import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/rule_preview.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tracker_mitm_host.dart';
import 'tracker_texts.dart';

/// What a page lets a connection's menu do to its list.
class TrackerMenuActions {
  final ValueChanged<TrackerInfo>? close;
  final ValueChanged<TrackerInfo>? onlyApp;
  final ValueChanged<TrackerInfo>? hideHost;

  const TrackerMenuActions({this.close, this.onlyApp, this.hideHost});
}

class TrackerMenuScope extends InheritedWidget {
  final TrackerMenuActions actions;

  const TrackerMenuScope({
    super.key,
    required this.actions,
    required super.child,
  });

  static TrackerMenuActions? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TrackerMenuScope>()?.actions;

  @override
  bool updateShouldNotify(TrackerMenuScope oldWidget) => false;
}

/// What the ⋯ at the head of a connection's detail offers.
List<PopupMenuItem> trackerDetailMenuItems(
  BuildContext context,
  WidgetRef ref,
  TrackerInfo trackerInfo,
) {
  final appLocalizations = context.appLocalizations;
  final metadata = trackerInfo.metadata;
  final destinationIP = metadata.dnsMode == DnsMode.fakeIp
      ? ''
      : metadata.destinationIP;
  final host = metadata.host.isEmpty ? destinationIP : metadata.host;
  final port = int.tryParse(metadata.destinationPort);
  final sourcePort = int.tryParse(metadata.sourcePort, radix: 10);
  final network = metadata.network.toLowerCase();
  final destination = trackerEndpointText(
    metadata.destinationIP,
    metadata.destinationPort,
  );
  final mitmChange = mitmHostChangeOf(
    appLocalizations,
    metadata,
    ref.read(patchClashConfigProvider).mitm,
  );
  return [
    if (metadata.host.isNotEmpty)
      copyMenuItem(appLocalizations.copyHost, metadata.host),
    if (destination.isNotEmpty)
      copyMenuItem(appLocalizations.copyDestination, destination),
    copyMenuItem(
      appLocalizations.copySummary,
      trackerSummaryText(appLocalizations, trackerInfo),
    ),
    if (host.isNotEmpty &&
        port != null &&
        port > 0 &&
        port <= 65535 &&
        (network == 'tcp' || network == 'udp') &&
        metadata.specialProxy.isEmpty &&
        metadata.specialRules.isEmpty)
      PopupMenuItem(
        glyph: AppGlyphs.split,
        label: appLocalizations.rulePreviewCurrentConfig,
        onPressed: () => BaseNavigator.push(
          context,
          RulePreviewView(
            initialHost: host,
            initialPort: port,
            initialNetwork: network,
            initialDestinationIP: host == destinationIP ? '' : destinationIP,
            initialProcess: metadata.process,
            initialSourceIP: rulePreviewSourceAddress(metadata.sourceIP) ?? '',
            initialSourcePort:
                sourcePort != null && sourcePort >= 1 && sourcePort <= 65535
                ? sourcePort
                : null,
            initialProcessPath: metadata.processPath,
            originalMatch: trackerInfo.ruleMatch,
          ),
        ),
      ),
    if (rsFeature && mitmChange != null)
      PopupMenuItem(
        glyph: AppGlyphs.lock,
        label: mitmChange.title,
        section: const PopupMenuSection(),
        onPressed: () => applyMitmHostChange(ref, mitmChange),
      ),
  ];
}
