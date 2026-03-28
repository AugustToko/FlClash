import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('backup and restore flows await follow-up work', () async {
    final backupView = await File('lib/views/backup_and_restore.dart')
        .readAsString();

    expect(backupView.contains('await globalState.showMessage('), isTrue);
    expect(
      backupView.contains(
        'await _restoreOnWebDAV(context, client, restoreOption);',
      ),
      isTrue,
    );
    expect(backupView.contains('await _restoreOnLocal(option);'), isTrue);
    expect(backupView.contains('onTap: () async {'), isTrue);
  });

  test('logs export awaits success feedback', () async {
    final logsView = await File('lib/views/logs.dart').readAsString();

    expect(logsView.contains('await _handleExport();'), isTrue);
    expect(logsView.contains('await globalState.showMessage('), isTrue);
  });
}
