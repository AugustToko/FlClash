import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('application startup callback stops initialization after dispose', () async {
    final application = await File('lib/application.dart').readAsString();

    expect(
      application.contains(
        '    WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {\n'
        '      if (!mounted) {\n'
        '        return;\n'
        '      }\n'
        '      final currentContext = globalState.navigatorKey.currentContext;',
      ),
      isTrue,
    );
    expect(
      application.contains(
        '      if (!mounted) {\n'
        '        return;\n'
        '      }\n'
        '      _autoUpdateProfilesTask();\n'
        '      appController.initLink();\n'
        '      app?.initShortcuts();',
      ),
      isTrue,
    );
  });

  test('application auto update timer does not reschedule after dispose', () async {
    final application = await File('lib/application.dart').readAsString();

    expect(
      application.contains(
        '    _autoUpdateProfilesTaskTimer = Timer(const Duration(minutes: 20), () async {\n'
        '      await appController.autoUpdateProfiles();\n'
        '      if (!mounted) {\n'
        '        return;\n'
        '      }\n'
        '      _autoUpdateProfilesTask();\n'
        '    });',
      ),
      isTrue,
    );
  });
}
