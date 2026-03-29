import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('image cache widget rechecks mounted after async download', () async {
    final iconWidget = await File('lib/widgets/icon.dart').readAsString();

    expect(
      iconWidget.contains(
        '    final downloadFile = await _cacheMange.downloadFile(src, key: src);\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    _imageNotifier.value = downloadFile.file;',
      ),
      isTrue,
    );
  });
}
