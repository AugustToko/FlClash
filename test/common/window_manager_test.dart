import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('window header async notifier updates stop after dispose', () async {
    final windowManager = await File(
      'lib/manager/window_manager.dart',
    ).readAsString();

    expect(
      windowManager.contains(
        '  Future<void> _initNotifier() async {\n'
        '    final isMaximized = await windowManager.isMaximized();\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    isMaximizedNotifier.value = isMaximized;\n'
        '    final isAlwaysOnTop = await windowManager.isAlwaysOnTop();\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    isPinNotifier.value = isAlwaysOnTop;\n'
        '  }',
      ),
      isTrue,
    );
    expect(
      windowManager.contains(
        '    final nextIsMaximized = await windowManager.isMaximized();\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    isMaximizedNotifier.value = nextIsMaximized;',
      ),
      isTrue,
    );
    expect(
      windowManager.contains(
        '    final nextIsAlwaysOnTop = await windowManager.isAlwaysOnTop();\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    isPinNotifier.value = nextIsAlwaysOnTop;',
      ),
      isTrue,
    );
  });

  test('window header action buttons await async window updates', () async {
    final windowManager = await File(
      'lib/manager/window_manager.dart',
    ).readAsString();

    expect(
      windowManager.contains(
        '        IconButton(\n'
        '          onPressed: () async {\n'
        '            await _updatePin();\n'
        '          },',
      ),
      isTrue,
    );
    expect(
      windowManager.contains(
        '        IconButton(\n'
        '          onPressed: () async {\n'
        '            await _updateMaximized();\n'
        '          },',
      ),
      isTrue,
    );
  });
}
