import 'package:fl_clash/models/models.dart';

bool matchesLog(Log log, List<String> keywords, String lowerQuery) {
  final logLevelName = log.logLevel.name.toLowerCase();
  return keywords.every((keyword) => logLevelName == keyword) &&
      (log.payload.toLowerCase().contains(lowerQuery) ||
          logLevelName.contains(lowerQuery));
}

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
