import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('picker qr code analysis disposes temporary scanner controller', () async {
    final pickerSource = await File('lib/common/picker.dart').readAsString();

    expect(
      pickerSource.contains(
        '    final controller = MobileScannerController();\n'
        '    try {\n'
        '      final capture = await controller.analyzeImage(\n'
        '        xFile.path,\n'
        '        formats: [BarcodeFormat.qrCode],\n'
        '      );',
      ),
      isTrue,
    );
    expect(
      pickerSource.contains(
        '    } finally {\n'
        '      await controller.dispose();\n'
        '    }',
      ),
      isTrue,
    );
  });
}
