import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('proxy card awaits proxy change handler', () async {
    final proxyCard = await File('lib/views/proxies/card.dart').readAsString();

    expect(proxyCard.contains('onPressed: () async {'), isTrue);
    expect(proxyCard.contains('await _changeProxy(ref);'), isTrue);
  });

  test('proxy selection state only updates after successful proxy change', () async {
    final proxyCard = await File('lib/views/proxies/card.dart').readAsString();
    final traySource = await File('lib/common/tray.dart').readAsString();
    final appController = await File('lib/controller.dart').readAsString();

    expect(
      proxyCard.contains(
        'appController.updateCurrentSelectedMap(groupName, nextProxyName);',
      ),
      isFalse,
    );
    expect(
      traySource.contains(
        '                final success = await appController.safeRun<bool>(() async {\n'
        '                  await appController.changeProxy(\n'
        '                    groupName: group.name,\n'
        '                    proxyName: proxy.name,\n'
        '                  );\n'
        '                  return true;\n'
        '                });\n'
        '                if (success != true) return;\n'
        '                appController.updateCurrentSelectedMap(group.name, proxy.name);',
      ),
      isTrue,
    );
    expect(
      appController.contains(
        '      final success = await safeRun<bool>(() async {\n'
        '        await changeProxy(groupName: groupName, proxyName: proxyName);\n'
        '        return true;\n'
        '      });\n'
        '      if (success != true) return;\n'
        '      updateCurrentSelectedMap(groupName, proxyName);\n'
        '      updateGroupsDebounce();',
      ),
      isTrue,
    );
  });
}
