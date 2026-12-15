import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/http_map_local.dart';
import 'package:fl_clash/models/http_url_rewrite.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/color.dart';

import 'app_localizations.dart';

extension HttpMapLocalIssueLabel on HttpMapLocalIssue {
  String get label => switch (this) {
    HttpMapLocalIssue.invalidUrl =>
      currentAppLocalizations.httpMapLocalInvalidUrl,
    HttpMapLocalIssue.invalidStatus =>
      currentAppLocalizations.httpMapLocalInvalidStatus,
    HttpMapLocalIssue.invalidContentType =>
      currentAppLocalizations.httpMapLocalInvalidContentType,
    HttpMapLocalIssue.bodyTooLarge =>
      currentAppLocalizations.httpMapLocalBodyTooLarge,
    HttpMapLocalIssue.duplicateUrl =>
      currentAppLocalizations.httpMapLocalDuplicateUrl,
    HttpMapLocalIssue.tooManyRules =>
      currentAppLocalizations.httpMapLocalTooManyRules,
    HttpMapLocalIssue.totalTooLarge =>
      currentAppLocalizations.httpMapLocalTotalTooLarge,
  };
}

extension HttpUrlRewriteActionLabel on HttpUrlRewriteAction {
  String get label => switch (this) {
    HttpUrlRewriteAction.redirect302 || HttpUrlRewriteAction.redirect307 =>
      currentAppLocalizations.httpUrlRewriteRedirect(wire),
    HttpUrlRewriteAction.reject => currentAppLocalizations.httpUrlRewriteReject,
  };
}

extension HttpUrlRewriteIssueLabel on HttpUrlRewriteIssue {
  String get label => switch (this) {
    HttpUrlRewriteIssue.invalidPattern =>
      currentAppLocalizations.httpUrlRewriteInvalidPattern,
    HttpUrlRewriteIssue.invalidDestination =>
      currentAppLocalizations.httpUrlRewriteInvalidDestination,
    HttpUrlRewriteIssue.redirectLoop =>
      currentAppLocalizations.httpUrlRewriteLoop,
    HttpUrlRewriteIssue.duplicatePattern =>
      currentAppLocalizations.httpMapLocalDuplicateUrl,
    HttpUrlRewriteIssue.tooManyRules =>
      currentAppLocalizations.httpUrlRewriteTooManyRules,
  };
}

extension PageLabelL10n on PageLabel {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      PageLabel.dashboard => appLocalizations.dashboard,
      PageLabel.proxies => appLocalizations.proxies,
      PageLabel.profiles => appLocalizations.profiles,
      PageLabel.tools => appLocalizations.tools,
      PageLabel.logs => appLocalizations.logs,
      PageLabel.requests => appLocalizations.requests,
      PageLabel.resources => appLocalizations.resources,
      PageLabel.dns => appLocalizations.dnsQueries,
    };
  }
}

extension UpdateChannelL10n on UpdateChannel {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      UpdateChannel.stable => appLocalizations.updateChannelStable,
      UpdateChannel.pre => appLocalizations.updateChannelPre,
    };
  }
}

extension DnsQueryInitiatorL10n on DnsQueryInitiator {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      DnsQueryInitiator.app => appLocalizations.app,
      DnsQueryInitiator.rule => appLocalizations.rule,
      DnsQueryInitiator.direct => appLocalizations.direct,
      DnsQueryInitiator.proxy => appLocalizations.proxies,
      DnsQueryInitiator.other => appLocalizations.other,
    };
  }
}

extension ModeL10n on Mode {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      Mode.rule => appLocalizations.rule,
      Mode.global => appLocalizations.global,
      Mode.direct => appLocalizations.direct,
    };
  }
}

extension ProxiesTypeL10n on ProxiesType {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ProxiesType.tab => appLocalizations.tab,
      ProxiesType.list => appLocalizations.list,
    };
  }
}

extension ProxyCardTypeL10n on ProxyCardType {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ProxyCardType.loose => appLocalizations.loose,
      ProxyCardType.standard => appLocalizations.standard,
      ProxyCardType.compact => appLocalizations.compact,
    };
  }
}

extension HotActionL10n on HotAction {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      HotAction.start => appLocalizations.actionStart,
      HotAction.view => appLocalizations.actionView,
      HotAction.mode => appLocalizations.actionMode,
      HotAction.proxy => appLocalizations.actionProxy,
      HotAction.tun => appLocalizations.actionTun,
      HotAction.ruleMode => appLocalizations.actionRuleMode,
      HotAction.globalMode => appLocalizations.actionGlobalMode,
      HotAction.directMode => appLocalizations.actionDirectMode,
      HotAction.delayTest => appLocalizations.actionDelayTest,
      HotAction.updateProfiles => appLocalizations.actionUpdateProfiles,
      HotAction.copyEnv => appLocalizations.copyEnvVar,
      HotAction.exit => appLocalizations.exit,
    };
  }
}

extension MitmListL10n on MitmList {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      MitmList.hostname => appLocalizations.hostname,
      MitmList.urlRewrite => appLocalizations.urlRewrite,
      MitmList.headerRewrite => appLocalizations.headerRewrite,
      MitmList.bodyRewrite => appLocalizations.bodyRewrite,
      MitmList.mapLocal => appLocalizations.mapLocal,
      MitmList.requestBodyMock => appLocalizations.requestBodyMock,
      MitmList.clientSourceAddress => appLocalizations.clientSourceAddress,
      MitmList.skipVerifyHostname => appLocalizations.skipVerifyHostname,
      MitmList.script => appLocalizations.script,
    };
  }
}

extension RestoreStrategyL10n on RestoreStrategy {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      RestoreStrategy.compatible => appLocalizations.restoreStrategyCompatible,
      RestoreStrategy.override => appLocalizations.restoreStrategyOverride,
    };
  }
}

extension ColorStyleL10n on ColorStyle {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ColorStyle.vivid => appLocalizations.vividStyle,
      ColorStyle.tinted => appLocalizations.tintedStyle,
      ColorStyle.soft => appLocalizations.softStyle,
      ColorStyle.monochrome => appLocalizations.monochromeScheme,
    };
  }
}

extension LocaleL10n on Locale {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (toString()) {
      'en' => appLocalizations.en,
      'es' => appLocalizations.es,
      'fr' => appLocalizations.fr,
      'ja' => appLocalizations.ja,
      'ko' => appLocalizations.ko,
      'ru' => appLocalizations.ru,
      'zh' => appLocalizations.zhCN,
      final code => code,
    };
  }
}

extension TrafficDimensionL10n on TrafficDimension {
  String get label => switch (this) {
    TrafficDimension.host => currentAppLocalizations.host,
    TrafficDimension.policy => currentAppLocalizations.trafficRankingPolicy,
    TrafficDimension.process => currentAppLocalizations.process,
    TrafficDimension.sourceIP => currentAppLocalizations.sourceIp,
  };
}

extension TrafficPeriodL10n on TrafficPeriod {
  String get label => switch (this) {
    TrafficPeriod.today => currentAppLocalizations.trafficHistoryToday,
    TrafficPeriod.thisMonth => currentAppLocalizations.trafficHistoryThisMonth,
    TrafficPeriod.lastMonth => currentAppLocalizations.trafficHistoryLastMonth,
  };
}

extension TrafficMetricL10n on TrafficMetric {
  String get label => switch (this) {
    TrafficMetric.total => currentAppLocalizations.totalTraffic,
    TrafficMetric.download => currentAppLocalizations.download,
    TrafficMetric.upload => currentAppLocalizations.upload,
    TrafficMetric.connections => currentAppLocalizations.connections,
  };
}

extension ConnectionFailureKindL10n on ConnectionFailureKind {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ConnectionFailureKind.timeout => appLocalizations.timeout,
      ConnectionFailureKind.refused => appLocalizations.failureRefused,
      ConnectionFailureKind.unreachable => appLocalizations.failureUnreachable,
      ConnectionFailureKind.dns => appLocalizations.failureDns,
      ConnectionFailureKind.handshake => appLocalizations.failureHandshake,
      ConnectionFailureKind.other => appLocalizations.failureOther,
    };
  }
}

extension ConnectionEndReasonL10n on ConnectionEndReason {
  /// Null for [ConnectionEndReason.failed], which the failure itself names.
  String? get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ConnectionEndReason.local => appLocalizations.connectionEndLocal,
      ConnectionEndReason.remote => appLocalizations.connectionEndRemote,
      ConnectionEndReason.finished => appLocalizations.connectionEndFinished,
      ConnectionEndReason.timeout => appLocalizations.timeout,
      ConnectionEndReason.reset => appLocalizations.connectionEndReset,
      ConnectionEndReason.core => appLocalizations.connectionEndCore,
      ConnectionEndReason.error => appLocalizations.error,
      ConnectionEndReason.failed => null,
    };
  }
}

extension RecordFacetKindL10n on RecordFacetKind {
  String? get title {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      RecordFacetKind.network => appLocalizations.protocol,
      RecordFacetKind.rule => appLocalizations.rule,
      RecordFacetKind.level => appLocalizations.filter,
      RecordFacetKind.mitm ||
      RecordFacetKind.app ||
      RecordFacetKind.proxy ||
      RecordFacetKind.type ||
      RecordFacetKind.initiator ||
      RecordFacetKind.cache ||
      RecordFacetKind.rcode => null,
    };
  }
}

extension ServiceStartFailureL10n on ServiceStartFailure {
  String get label {
    final appLocalizations = currentAppLocalizations;
    return switch (this) {
      ServiceStartFailure.vpnPermission =>
        appLocalizations.vpnPermissionNotGranted,
      ServiceStartFailure.service => appLocalizations.vpnServiceStartFailed,
    };
  }
}
