import 'package:fl_clash/models/models.dart';

bool matchesLog(Log log, List<String> keywords, String lowerQuery) {
  final logLevelName = log.logLevel.name.toLowerCase();
  return keywords.every((keyword) => logLevelName == keyword) &&
      (log.payload.toLowerCase().contains(lowerQuery) ||
          logLevelName.contains(lowerQuery));
}
