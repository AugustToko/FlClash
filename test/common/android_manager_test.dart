import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('android manager awaits platform side effects before returning', () async {
    final androidManager = await File('lib/manager/android_manager.dart')
        .readAsString();

    expect(
      androidManager.contains(
        '    ref.listenManual(appSettingProvider.select((state) => state.hidden), (\n'
        '      prev,\n'
        '      next,\n'
        '    ) async {\n'
        '      await app?.updateExcludeFromRecents(next);\n'
        '    }, fireImmediately: true);',
      ),
      isTrue,
    );
    expect(
      androidManager.contains(
        '        debouncer.call(FunctionTag.saveSharedFile, () async {\n'
        '          await preferences.saveShareState(next);\n'
        '        }, duration: Duration(seconds: 1));',
      ),
      isTrue,
    );
    expect(
      androidManager.contains(
        '          await service?.syncState(next.needSyncSharedState);',
      ),
      isTrue,
    );
  });
}
