import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('about and access actions await async handlers', () async {
    final aboutView = await File('lib/views/about.dart').readAsString();
    final accessView = await File('lib/views/access.dart').readAsString();
    final requestSource = await File('lib/common/request.dart').readAsString();

    expect(aboutView.contains('onTap: () async {'), isTrue);
    expect(aboutView.contains('await _checkUpdate(context);'), isTrue);
    expect(aboutView.contains('await request.checkForUpdateResult();'), isTrue);
    expect(aboutView.contains('if (result.isError) {'), isTrue);
    expect(accessView.contains('onPop: (_) async {'), isTrue);
    expect(accessView.contains('await _handleBack();'), isTrue);
    expect(accessView.contains('Future<void> _exportToClipboard() async {'), isTrue);
    expect(accessView.contains('await appController.safeRun(() async {'), isTrue);
    expect(accessView.contains('await Clipboard.setData('), isTrue);
    expect(
      requestSource.contains('Future<Result<Map<String, dynamic>?>> checkForUpdateResult() async {'),
      isTrue,
    );
  });
}
