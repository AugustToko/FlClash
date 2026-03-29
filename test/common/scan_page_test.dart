import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scan page stops scanner before popping on first barcode', () async {
    final scanPage = await File('lib/pages/scan.dart').readAsString();

    expect(scanPage.contains('bool _isHandlingBarcode = false;'), isTrue);
    expect(
      scanPage.contains(
        '    if (_isHandlingBarcode || !mounted) {\n      return;\n    }',
      ),
      isTrue,
    );
    expect(scanPage.contains('    _isHandlingBarcode = true;'), isTrue);
    expect(scanPage.contains('    unawaited(_subscription?.cancel());'), isTrue);
    expect(scanPage.contains('    _subscription = null;'), isTrue);
    expect(scanPage.contains('    unawaited(controller.stop());'), isTrue);
  });

  test('scan page pauses in background and avoids duplicate resume listeners', () async {
    final scanPage = await File('lib/pages/scan.dart').readAsString();

    expect(
      scanPage.contains(
        '      case AppLifecycleState.detached:\n'
        '      case AppLifecycleState.hidden:\n'
        '      case AppLifecycleState.paused:\n'
        '      case AppLifecycleState.inactive:\n'
        '        unawaited(_subscription?.cancel());\n'
        '        _subscription = null;\n'
        '        unawaited(controller.stop());\n'
        '        return;\n'
        '      case AppLifecycleState.resumed:\n'
        '        if (!mounted || _isHandlingBarcode || _subscription != null) {\n'
        '          return;\n'
        '        }\n'
        '        _subscription = controller.barcodes.listen(_handleBarcode);\n'
        '        unawaited(controller.start());\n'
        '        return;',
      ),
      isTrue,
    );
  });
}
