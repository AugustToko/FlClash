import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('proxy manager awaits proxy platform updates before returning', () async {
    final proxyManager = await File('lib/manager/proxy_manager.dart')
        .readAsString();

    expect(
      proxyManager.contains(
        '      await proxy?.startProxy(port, proxyState.bassDomain);',
      ),
      isTrue,
    );
    expect(
      proxyManager.contains('      await proxy?.stopProxy();'),
      isTrue,
    );
    expect(
      proxyManager.contains(
        '      (prev, next) async {\n'
        '        if (prev != next) {\n'
        '          await _updateProxy(next);\n'
        '        }\n'
        '      },',
      ),
      isTrue,
    );
  });
}
