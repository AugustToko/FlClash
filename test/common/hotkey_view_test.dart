import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hotkey update writes provider state once per action', () async {
    final hotkeyView = await File('lib/views/hotkey.dart').readAsString();
    final assignmentPattern =
        'ref.read(hotKeyActionsProvider.notifier).value =';

    expect(
      assignmentPattern.allMatches(hotkeyView).length,
      1,
    );
  });

  test('hotkey dialog validates before closing', () async {
    final hotkeyView = await File('lib/views/hotkey.dart').readAsString();
    final handleConfirmStart = hotkeyView.indexOf(
      'Future<void> _handleConfirm() async {',
    );
    final handleConfirmBody = hotkeyView.substring(handleConfirmStart);
    final popIndex = handleConfirmBody.indexOf('Navigator.of(context).pop();');
    final validationIndex = handleConfirmBody.indexOf(
      'if (currentHotkeyAction.key == null ||',
    );

    expect(handleConfirmStart, greaterThan(-1));
    expect(popIndex, greaterThan(-1));
    expect(validationIndex, greaterThan(-1));
    expect(popIndex, greaterThan(validationIndex));
  });

  test('hotkey confirm flow awaits validation feedback', () async {
    final hotkeyView = await File('lib/views/hotkey.dart').readAsString();

    expect(hotkeyView.contains('Future<void> _handleConfirm() async {'), isTrue);
    expect(hotkeyView.contains('await globalState.showMessage('), isTrue);
    expect(hotkeyView.contains('await _handleConfirm();'), isTrue);
  });

  test('hotkey manager awaits hotkey re-registration updates', () async {
    final hotkeyManager = await File(
      'lib/manager/hotkey_manager.dart',
    ).readAsString();

    expect(
      hotkeyManager.contains(
        '    ref.listenManual(hotKeyActionsProvider, (prev, next) async {\n'
        '      if (!hotKeyActionListEquality.equals(prev, next)) {\n'
        '        await _updateHotKeys(hotKeyActions: next);\n'
        '      }\n'
        '    }, fireImmediately: true);',
      ),
      isTrue,
    );
  });
}
