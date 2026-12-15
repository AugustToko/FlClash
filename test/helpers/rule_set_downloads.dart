import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:flutter_test/flutter_test.dart';

void useRuleSetDownloads(FutureOr<ResponseBody> Function(Uri uri) respond) {
  final original = request.downloadDio.httpClientAdapter;
  request.downloadDio.httpClientAdapter = _Downloads(respond);
  addTearDown(() => request.downloadDio.httpClientAdapter = original);
}

class _Downloads implements HttpClientAdapter {
  _Downloads(this.respond);

  final FutureOr<ResponseBody> Function(Uri uri) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options.uri);

  @override
  void close({bool force = false}) {}
}
