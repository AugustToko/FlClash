import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('editor save callbacks support and await async handlers', () async {
    final editorPage = await File('lib/pages/editor.dart').readAsString();
    final profileEdit = await File('lib/views/profiles/edit.dart')
        .readAsString();
    final scriptsView = await File('lib/views/config/scripts.dart')
        .readAsString();

    expect(
      editorPage.contains('final FutureOr<void> Function('),
      isTrue,
    );
    expect(editorPage.contains('await widget.onSave!('), isTrue);
    expect(profileEdit.contains('await _handleSaveEdit(context, content);'), isTrue);
    expect(scriptsView.contains('await _handleEditorSave('), isTrue);
  });
}
