import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app manager awaits lifecycle side effects', () async {
    final appManager = await File('lib/manager/app_manager.dart').readAsString();

    expect(appManager.contains('await macOS?.updateDns(false);'), isTrue);
    expect(appManager.contains('await macOS?.updateDns(true);'), isTrue);
    expect(appManager.contains('addPostFrameCallback((_) async {'), isTrue);
    expect(appManager.contains('await appController.tryStartCore();'), isTrue);
  });

  test('app manager skips resumed side effects after dispose or lifecycle change', () async {
    final appManager = await File('lib/manager/app_manager.dart').readAsString();

    expect(
      appManager.contains(
        '        if (!mounted ||\n'
        '            WidgetsBinding.instance.lifecycleState !=\n'
        '                AppLifecycleState.resumed) {\n'
        '          return;\n'
        '        }',
      ),
      isTrue,
    );
  });
}
