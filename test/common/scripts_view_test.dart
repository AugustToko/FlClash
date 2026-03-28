import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scripts deletion awaits cleanup before returning', () async {
    final scriptsView = await File('lib/views/config/scripts.dart')
        .readAsString();

    expect(scriptsView.contains('await _clearEffect(id);'), isTrue);
  });

  test('scripts editor pop flow awaits save handling', () async {
    final scriptsView = await File('lib/views/config/scripts.dart')
        .readAsString();
    final handleEditorPopStart = scriptsView.indexOf(
      'Future<bool> _handleEditorPop(',
    );
    final handleToEditorStart = scriptsView.indexOf(
      'Future<void> _handleToEditor(',
    );
    final handleEditorPopBody = scriptsView.substring(
      handleEditorPopStart,
      handleToEditorStart,
    );

    expect(handleEditorPopStart, greaterThan(-1));
    expect(handleToEditorStart, greaterThan(handleEditorPopStart));
    expect(
      handleEditorPopBody.contains(
        'await _handleEditorSave(context, title, content, script: script);',
      ),
      isTrue,
    );
  });

  test('scripts actions await async editor and delete handlers', () async {
    final scriptsView = await File('lib/views/config/scripts.dart')
        .readAsString();

    expect(scriptsView.contains('Future<void> _handleToEditor([int? id]) async {'), isTrue);
    expect(scriptsView.contains('onPressed: () async {'), isTrue);
    expect(scriptsView.contains('await _handleDelScript(selectedScriptId);'), isTrue);
    expect(scriptsView.contains('await _handleToEditor(selectedScriptId);'), isTrue);
    expect(scriptsView.contains('await _handleToEditor();'), isTrue);
  });
}
