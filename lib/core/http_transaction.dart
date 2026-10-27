import 'dart:convert';

const httpTransactionDefaultMaxEntries = 500;
const httpTransactionMinimumMaxEntries = 25;
const httpTransactionMaximumMaxEntries = 2000;
const httpTransactionDefaultRetentionSeconds = 15 * 60;
const httpTransactionMinimumRetentionSeconds = 60;
const httpTransactionMaximumRetentionSeconds = 60 * 60;
const httpTransactionMaximumSessionIdBytes = 128;

final _httpTokenPattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

String _boundedUtf8(
  Object? value,
  int maximumBytes, {
  bool lowerCase = false,
  bool trim = true,
}) {
  var text = value?.toString() ?? '';
  if (trim) {
    text = text.trim();
  }
  if (lowerCase) {
    text = text.toLowerCase();
  }
  if (text.isEmpty || text.runes.any((rune) => rune < 0x20 || rune == 0x7f)) {
    return '';
  }
  if (utf8.encode(text).length <= maximumBytes) {
    return text;
  }
  final result = StringBuffer();
  var length = 0;
  for (final rune in text.runes) {
    final character = String.fromCharCode(rune);
    final bytes = utf8.encode(character).length;
    if (length + bytes > maximumBytes) {
      break;
    }
    result.write(character);
    length += bytes;
  }
  return result.toString();
}

int _integer(Object? value, {int minimum = 0, int maximum = 1 << 31}) {
  final parsed = switch (value) {
    final int number => number,
    final num number => number.toInt(),
    _ => int.tryParse(value?.toString() ?? '') ?? minimum,
  };
  return parsed.clamp(minimum, maximum);
}

bool _boolean(Object? value) => value == true;

DateTime _date(Object? value) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  return (parsed ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
      .toUtc();
}

List<String> _boundedStrings(
  Object? value, {
  int maximumItems = 64,
  int maximumBytes = 128,
  bool lowerCase = false,
}) {
  if (value is! List) {
    return const [];
  }
  final result = <String>[];
  final seen = <String>{};
  for (final item in value) {
    final text = _boundedUtf8(item, maximumBytes, lowerCase: lowerCase);
    if (text.isEmpty || !seen.add(text)) {
      continue;
    }
    result.add(text);
    if (result.length >= maximumItems) {
      break;
    }
  }
  return List.unmodifiable(result);
}

String _safeToken(Object? value, int maximumBytes) {
  final token = _boundedUtf8(value, maximumBytes);
  return _httpTokenPattern.hasMatch(token) ? token : '';
}

List<String> _boundedHeaderNames(Object? value) {
  return List.unmodifiable(
    _boundedStrings(
      value,
      lowerCase: true,
      maximumBytes: 128,
    ).where(_httpTokenPattern.hasMatch),
  );
}

String _safeHost(Object? value, {int maximumBytes = 255}) {
  final host = _boundedUtf8(value, maximumBytes, lowerCase: true);
  if (host.isEmpty || host.contains(RegExp(r'[\s@/?#\\]'))) {
    return '';
  }
  return host;
}

String _safePath(Object? value) {
  var path = _boundedUtf8(value, 1024, trim: false);
  if (path.isEmpty) {
    return '';
  }
  final uri = Uri.tryParse(path);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    if (uri.host.isEmpty) {
      return '';
    }
    path = uri.path.isEmpty ? '/' : uri.path;
  } else {
    if (path.contains('://')) {
      return '';
    }
    final fragment = path.indexOf('#');
    if (fragment >= 0) {
      path = path.substring(0, fragment);
    }
    final query = path.indexOf('?');
    if (query >= 0) {
      path = path.substring(0, query);
    }
  }
  return _boundedUtf8(path, 512, trim: false);
}

class HttpTransactionCaptureConfig {
  final bool enabled;
  final String sessionId;
  final int maxEntries;
  final int retentionSeconds;

  const HttpTransactionCaptureConfig({
    required this.enabled,
    this.sessionId = '',
    this.maxEntries = httpTransactionDefaultMaxEntries,
    this.retentionSeconds = httpTransactionDefaultRetentionSeconds,
  });

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'sessionId': enabled ? sessionId : '',
    'maxEntries': maxEntries.clamp(
      httpTransactionMinimumMaxEntries,
      httpTransactionMaximumMaxEntries,
    ),
    'retentionSeconds': retentionSeconds.clamp(
      httpTransactionMinimumRetentionSeconds,
      httpTransactionMaximumRetentionSeconds,
    ),
  };
}

class HttpTransactionCaptureStatus {
  final bool enabled;
  final String sessionId;
  final String mode;
  final int maxEntries;
  final int retentionSeconds;
  final int entryCount;
  final int revision;
  final int evicted;

  const HttpTransactionCaptureStatus({
    this.enabled = false,
    this.sessionId = '',
    this.mode = 'metadata-only',
    this.maxEntries = httpTransactionDefaultMaxEntries,
    this.retentionSeconds = httpTransactionDefaultRetentionSeconds,
    this.entryCount = 0,
    this.revision = 0,
    this.evicted = 0,
  });

  factory HttpTransactionCaptureStatus.fromJson(Map<String, Object?> json) {
    final sessionId = _boundedUtf8(
      json['sessionId'],
      httpTransactionMaximumSessionIdBytes,
    );
    final mode = _boundedUtf8(json['mode'], 32, lowerCase: true);
    final metadataOnly = mode == 'metadata-only';
    return HttpTransactionCaptureStatus(
      enabled:
          _boolean(json['enabled']) && sessionId.isNotEmpty && metadataOnly,
      sessionId: sessionId,
      mode: metadataOnly ? mode : 'unsupported',
      maxEntries: _integer(
        json['maxEntries'],
        minimum: httpTransactionMinimumMaxEntries,
        maximum: httpTransactionMaximumMaxEntries,
      ),
      retentionSeconds: _integer(
        json['retentionSeconds'],
        minimum: httpTransactionMinimumRetentionSeconds,
        maximum: httpTransactionMaximumRetentionSeconds,
      ),
      entryCount: _integer(
        json['entryCount'],
        maximum: httpTransactionMaximumMaxEntries,
      ),
      revision: _integer(json['revision'], maximum: 1 << 53),
      evicted: _integer(json['evicted'], maximum: 1 << 53),
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'sessionId': sessionId,
    'mode': mode,
    'maxEntries': maxEntries,
    'retentionSeconds': retentionSeconds,
    'entryCount': entryCount,
    'revision': revision,
    'evicted': evicted,
  };
}

class HttpTransactionRequest {
  final String method;
  final String path;
  final String version;
  final List<String> headerNames;
  final bool headersComplete;
  final bool pathTruncated;
  final bool authorityTruncated;
  final bool headerNamesTruncated;

  const HttpTransactionRequest({
    this.method = '',
    this.path = '',
    this.version = '',
    this.headerNames = const [],
    this.headersComplete = false,
    this.pathTruncated = false,
    this.authorityTruncated = false,
    this.headerNamesTruncated = false,
  });

  factory HttpTransactionRequest.fromJson(Map<String, Object?> json) {
    return HttpTransactionRequest(
      method: _safeToken(json['method'], 16).toUpperCase(),
      path: _safePath(json['path']),
      version: _boundedUtf8(json['version'], 16),
      headerNames: _boundedHeaderNames(json['headerNames']),
      headersComplete: _boolean(json['headersComplete']),
      pathTruncated: _boolean(json['pathTruncated']),
      authorityTruncated: _boolean(json['authorityTruncated']),
      headerNamesTruncated: _boolean(json['headerNamesTruncated']),
    );
  }

  Map<String, Object?> toJson() => {
    'method': method,
    'path': path,
    'version': version,
    'headerNames': headerNames,
    'headersComplete': headersComplete,
    'pathTruncated': pathTruncated,
    'authorityTruncated': authorityTruncated,
    'headerNamesTruncated': headerNamesTruncated,
  };
}

class HttpTransactionResponse {
  final String version;
  final int statusCode;
  final List<int> informationalStatusCodes;
  final List<String> headerNames;
  final bool headersComplete;
  final int observedBytes;
  final bool truncated;
  final bool headerNamesTruncated;
  final bool informationalStatusCodesTruncated;

  const HttpTransactionResponse({
    this.version = '',
    this.statusCode = 0,
    this.informationalStatusCodes = const [],
    this.headerNames = const [],
    this.headersComplete = false,
    this.observedBytes = 0,
    this.truncated = false,
    this.headerNamesTruncated = false,
    this.informationalStatusCodesTruncated = false,
  });

  factory HttpTransactionResponse.fromJson(Map<String, Object?> json) {
    final rawInformational = json['informationalStatusCodes'];
    final parsedStatus = _integer(json['statusCode'], maximum: 599);
    return HttpTransactionResponse(
      version: _boundedUtf8(json['version'], 16),
      statusCode: parsedStatus >= 100 ? parsedStatus : 0,
      informationalStatusCodes: List.unmodifiable(
        (rawInformational is List ? rawInformational : const <Object?>[])
            .map((value) => _integer(value, maximum: 199))
            .where((value) => value >= 100)
            .take(8),
      ),
      headerNames: _boundedHeaderNames(json['headerNames']),
      headersComplete: _boolean(json['headersComplete']),
      observedBytes: _integer(json['observedBytes'], maximum: 32 * 1024),
      truncated: _boolean(json['truncated']),
      headerNamesTruncated: _boolean(json['headerNamesTruncated']),
      informationalStatusCodesTruncated: _boolean(
        json['informationalStatusCodesTruncated'],
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'statusCode': statusCode,
    'informationalStatusCodes': informationalStatusCodes,
    'headerNames': headerNames,
    'headersComplete': headersComplete,
    'observedBytes': observedBytes,
    'truncated': truncated,
    'headerNamesTruncated': headerNamesTruncated,
    'informationalStatusCodesTruncated': informationalStatusCodesTruncated,
  };
}

class HttpTransactionTls {
  final String serverName;
  final List<String> alpn;
  final String legacyVersion;
  final List<String> supportedVersions;
  final bool encryptedClientHello;
  final bool clientHelloComplete;
  final bool alpnTruncated;
  final bool supportedVersionsTruncated;

  const HttpTransactionTls({
    this.serverName = '',
    this.alpn = const [],
    this.legacyVersion = '',
    this.supportedVersions = const [],
    this.encryptedClientHello = false,
    this.clientHelloComplete = false,
    this.alpnTruncated = false,
    this.supportedVersionsTruncated = false,
  });

  factory HttpTransactionTls.fromJson(Map<String, Object?> json) {
    return HttpTransactionTls(
      serverName: _safeHost(json['serverName']),
      alpn: _boundedStrings(json['alpn'], maximumItems: 16, maximumBytes: 64),
      legacyVersion: _boundedUtf8(json['legacyVersion'], 16),
      supportedVersions: _boundedStrings(
        json['supportedVersions'],
        maximumItems: 16,
        maximumBytes: 16,
      ),
      encryptedClientHello: _boolean(json['encryptedClientHello']),
      clientHelloComplete: _boolean(json['clientHelloComplete']),
      alpnTruncated: _boolean(json['alpnTruncated']),
      supportedVersionsTruncated: _boolean(json['supportedVersionsTruncated']),
    );
  }

  Map<String, Object?> toJson() => {
    'serverName': serverName,
    'alpn': alpn,
    'legacyVersion': legacyVersion,
    'supportedVersions': supportedVersions,
    'encryptedClientHello': encryptedClientHello,
    'clientHelloComplete': clientHelloComplete,
    'alpnTruncated': alpnTruncated,
    'supportedVersionsTruncated': supportedVersionsTruncated,
  };
}

class HttpTransactionTimings {
  final int requestHeadersMilliseconds;
  final int responseHeadersMilliseconds;
  final int totalMilliseconds;

  const HttpTransactionTimings({
    this.requestHeadersMilliseconds = 0,
    this.responseHeadersMilliseconds = 0,
    this.totalMilliseconds = 0,
  });

  factory HttpTransactionTimings.fromJson(Map<String, Object?> json) {
    return HttpTransactionTimings(
      requestHeadersMilliseconds: _integer(
        json['requestHeadersMilliseconds'],
        maximum: 24 * 60 * 60 * 1000,
      ),
      responseHeadersMilliseconds: _integer(
        json['responseHeadersMilliseconds'],
        maximum: 24 * 60 * 60 * 1000,
      ),
      totalMilliseconds: _integer(
        json['totalMilliseconds'],
        maximum: 24 * 60 * 60 * 1000,
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'requestHeadersMilliseconds': requestHeadersMilliseconds,
    'responseHeadersMilliseconds': responseHeadersMilliseconds,
    'totalMilliseconds': totalMilliseconds,
  };
}

class HttpTransactionPrivacy {
  final bool declared;
  final bool queryCaptured;
  final bool headerValuesCaptured;
  final bool cookieValuesCaptured;
  final bool requestBodyCaptured;
  final bool responseBodyCaptured;
  final bool certificateCaptured;
  final bool decryptedTlsCaptured;

  const HttpTransactionPrivacy({
    this.declared = false,
    this.queryCaptured = false,
    this.headerValuesCaptured = false,
    this.cookieValuesCaptured = false,
    this.requestBodyCaptured = false,
    this.responseBodyCaptured = false,
    this.certificateCaptured = false,
    this.decryptedTlsCaptured = false,
  });

  factory HttpTransactionPrivacy.fromJson(Map<String, Object?> json) {
    const keys = {
      'queryCaptured',
      'headerValuesCaptured',
      'cookieValuesCaptured',
      'requestBodyCaptured',
      'responseBodyCaptured',
      'certificateCaptured',
      'decryptedTlsCaptured',
    };
    return HttpTransactionPrivacy(
      declared: keys.every((key) => json[key] is bool),
      queryCaptured: _boolean(json['queryCaptured']),
      headerValuesCaptured: _boolean(json['headerValuesCaptured']),
      cookieValuesCaptured: _boolean(json['cookieValuesCaptured']),
      requestBodyCaptured: _boolean(json['requestBodyCaptured']),
      responseBodyCaptured: _boolean(json['responseBodyCaptured']),
      certificateCaptured: _boolean(json['certificateCaptured']),
      decryptedTlsCaptured: _boolean(json['decryptedTlsCaptured']),
    );
  }

  bool get metadataOnly =>
      declared &&
      !queryCaptured &&
      !headerValuesCaptured &&
      !cookieValuesCaptured &&
      !requestBodyCaptured &&
      !responseBodyCaptured &&
      !certificateCaptured &&
      !decryptedTlsCaptured;

  Map<String, Object?> toJson() => {
    'queryCaptured': queryCaptured,
    'headerValuesCaptured': headerValuesCaptured,
    'cookieValuesCaptured': cookieValuesCaptured,
    'requestBodyCaptured': requestBodyCaptured,
    'responseBodyCaptured': responseBodyCaptured,
    'certificateCaptured': certificateCaptured,
    'decryptedTlsCaptured': decryptedTlsCaptured,
  };
}

class HttpTransaction {
  final String id;
  final String connectionId;
  final String sessionId;
  final int revision;
  final DateTime startedAt;
  final DateTime observedAt;
  final DateTime updatedAt;
  final String kind;
  final String transport;
  final String inboundType;
  final String scheme;
  final String authority;
  final String host;
  final String destinationIP;
  final int destinationPort;
  final String sourceIP;
  final int sourcePort;
  final String process;
  final String processPath;
  final int uid;
  final String rule;
  final String rulePayload;
  final List<String> chains;
  final List<String> providerChains;
  final int upload;
  final int download;
  final String remoteDestination;
  final int observedBytes;
  final bool truncated;
  final bool complete;
  final HttpTransactionRequest? request;
  final HttpTransactionResponse? response;
  final HttpTransactionTls? tls;
  final HttpTransactionTimings timings;
  final HttpTransactionPrivacy privacy;

  const HttpTransaction({
    required this.id,
    required this.connectionId,
    required this.sessionId,
    required this.revision,
    required this.startedAt,
    required this.observedAt,
    required this.updatedAt,
    required this.kind,
    required this.transport,
    required this.inboundType,
    required this.scheme,
    required this.authority,
    required this.host,
    required this.destinationIP,
    required this.destinationPort,
    required this.sourceIP,
    required this.sourcePort,
    required this.process,
    required this.processPath,
    required this.uid,
    required this.rule,
    required this.rulePayload,
    required this.chains,
    required this.providerChains,
    required this.upload,
    required this.download,
    required this.remoteDestination,
    required this.observedBytes,
    required this.truncated,
    required this.complete,
    required this.request,
    required this.response,
    required this.tls,
    required this.timings,
    required this.privacy,
  });

  factory HttpTransaction.fromJson(Map<String, Object?> json) {
    Map<String, Object?>? object(Object? value) =>
        value is Map ? Map<String, Object?>.from(value) : null;
    final requestJson = object(json['request']);
    final responseJson = object(json['response']);
    final tlsJson = object(json['tls']);
    final timingsJson = object(json['timings']) ?? const <String, Object?>{};
    final privacyJson = object(json['privacy']) ?? const <String, Object?>{};
    final id = _boundedUtf8(json['id'], 128);
    final connectionId = _boundedUtf8(json['connectionId'], 128);
    final sessionId = _boundedUtf8(
      json['sessionId'],
      httpTransactionMaximumSessionIdBytes,
    );
    final scheme = switch (_boundedUtf8(json['scheme'], 16, lowerCase: true)) {
      'http' => 'http',
      'https' => 'https',
      _ => '',
    };
    return HttpTransaction(
      id: id.isNotEmpty ? id : connectionId,
      connectionId: connectionId.isNotEmpty ? connectionId : id,
      sessionId: sessionId,
      revision: _integer(json['revision'], maximum: 1 << 53),
      startedAt: _date(json['startedAt']),
      observedAt: _date(json['observedAt']),
      updatedAt: _date(json['updatedAt']),
      kind: _boundedUtf8(json['kind'], 32, lowerCase: true),
      transport: _boundedUtf8(json['transport'], 16, lowerCase: true),
      inboundType: _boundedUtf8(json['inboundType'], 32),
      scheme: scheme,
      authority: _safeHost(json['authority'], maximumBytes: 320),
      host: _safeHost(json['host']),
      destinationIP: _boundedUtf8(json['destinationIP'], 64),
      destinationPort: _integer(json['destinationPort'], maximum: 65535),
      sourceIP: _boundedUtf8(json['sourceIP'], 64),
      sourcePort: _integer(json['sourcePort'], maximum: 65535),
      process: _boundedUtf8(json['process'], 256),
      processPath: _boundedUtf8(json['processPath'], 1024),
      uid: _integer(json['uid'], maximum: 1 << 32),
      rule: _boundedUtf8(json['rule'], 128),
      rulePayload: _boundedUtf8(json['rulePayload'], 1024),
      chains: _boundedStrings(
        json['chains'],
        maximumItems: 64,
        maximumBytes: 256,
      ),
      providerChains: _boundedStrings(
        json['providerChains'],
        maximumItems: 64,
        maximumBytes: 256,
      ),
      upload: _integer(json['upload'], maximum: 1 << 53),
      download: _integer(json['download'], maximum: 1 << 53),
      remoteDestination: _boundedUtf8(json['remoteDestination'], 320),
      observedBytes: _integer(json['observedBytes'], maximum: 32 * 1024),
      truncated: _boolean(json['truncated']),
      complete: _boolean(json['complete']),
      request: requestJson == null
          ? null
          : HttpTransactionRequest.fromJson(requestJson),
      response: responseJson == null
          ? null
          : HttpTransactionResponse.fromJson(responseJson),
      tls: tlsJson == null ? null : HttpTransactionTls.fromJson(tlsJson),
      timings: HttpTransactionTimings.fromJson(timingsJson),
      privacy: HttpTransactionPrivacy.fromJson(privacyJson),
    );
  }

  bool get valid =>
      id.isNotEmpty &&
      connectionId.isNotEmpty &&
      sessionId.isNotEmpty &&
      privacy.metadataOnly &&
      (request != null || tls != null);

  bool get isHttp => request != null;

  bool get isTlsClientHello => tls != null && request == null;

  String get methodLabel => request?.method.isNotEmpty == true
      ? request!.method
      : isTlsClientHello
      ? 'TLS'
      : '—';

  String get statusLabel => switch (response?.statusCode ?? 0) {
    final code when code >= 100 => '$code',
    _ when isTlsClientHello => 'ClientHello',
    _ => 'Pending',
  };

  String get requestUrl {
    final endpoint = authority.isNotEmpty ? authority : host;
    final path = request?.path ?? '';
    if (endpoint.isEmpty) {
      return path.isEmpty ? 'unknown://' : path;
    }
    final actualScheme = scheme.isEmpty
        ? (isTlsClientHello ? 'https' : 'http')
        : scheme;
    if (request?.method == 'CONNECT') {
      return 'https://$endpoint/';
    }
    if (path.isEmpty) {
      return '$actualScheme://$endpoint/';
    }
    if (path == '*') {
      return '$actualScheme://$endpoint/*';
    }
    return path.startsWith('/')
        ? '$actualScheme://$endpoint$path'
        : '$actualScheme://$endpoint/$path';
  }

  String get ruleText => rule.isEmpty
      ? ''
      : rulePayload.isEmpty
      ? rule
      : '$rule($rulePayload)';

  String get searchText => [
    methodLabel,
    statusLabel,
    requestUrl,
    host,
    destinationIP,
    sourceIP,
    process,
    processPath,
    ruleText,
    ...chains,
    ...?request?.headerNames,
    ...?response?.headerNames,
    ...?tls?.alpn,
  ].join('\n').toLowerCase();

  Map<String, Object?> toJson() => {
    'id': id,
    'connectionId': connectionId,
    'sessionId': sessionId,
    'revision': revision,
    'startedAt': startedAt.toIso8601String(),
    'observedAt': observedAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'kind': kind,
    'transport': transport,
    'inboundType': inboundType,
    'scheme': scheme,
    'authority': authority,
    'host': host,
    'destinationIP': destinationIP,
    'destinationPort': destinationPort,
    'sourceIP': sourceIP,
    'sourcePort': sourcePort,
    'process': process,
    'processPath': processPath,
    'uid': uid,
    'rule': rule,
    'rulePayload': rulePayload,
    'chains': chains,
    'providerChains': providerChains,
    'upload': upload,
    'download': download,
    'remoteDestination': remoteDestination,
    'observedBytes': observedBytes,
    'truncated': truncated,
    'complete': complete,
    if (request != null) 'request': request!.toJson(),
    if (response != null) 'response': response!.toJson(),
    if (tls != null) 'tls': tls!.toJson(),
    'timings': timings.toJson(),
    'privacy': privacy.toJson(),
  };
}

class HttpTransactionSnapshot {
  final HttpTransactionCaptureStatus status;
  final List<HttpTransaction> transactions;

  const HttpTransactionSnapshot({
    this.status = const HttpTransactionCaptureStatus(),
    this.transactions = const [],
  });

  factory HttpTransactionSnapshot.fromJson(Map<String, Object?> json) {
    final rawStatus = json['status'];
    final status = rawStatus is Map
        ? HttpTransactionCaptureStatus.fromJson(
            Map<String, Object?>.from(rawStatus),
          )
        : const HttpTransactionCaptureStatus();
    final rawTransactions = json['transactions'];
    final transactions = <HttpTransaction>[];
    if (status.mode == 'metadata-only' && rawTransactions is List) {
      for (final item in rawTransactions) {
        if (item is! Map) {
          continue;
        }
        final transaction = HttpTransaction.fromJson(
          Map<String, Object?>.from(item),
        );
        if (transaction.valid && transaction.sessionId == status.sessionId) {
          transactions.add(transaction);
        }
        if (transactions.length >= status.maxEntries) {
          break;
        }
      }
    }
    return HttpTransactionSnapshot(
      status: status,
      transactions: List.unmodifiable(transactions),
    );
  }

  Map<String, Object?> toJson() => {
    'status': status.toJson(),
    'transactions': transactions.map((item) => item.toJson()).toList(),
  };
}
