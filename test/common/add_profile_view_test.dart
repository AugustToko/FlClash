import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('url profile form uses a single submit path', () async {
    final addProfileView = await File('lib/views/profiles/add.dart')
        .readAsString();

    expect(
      addProfileView.contains(
        'onSubmitted: (_) async {\n                await _handleAddProfileFormURL();\n              },',
      ),
      isTrue,
    );
    expect(
      addProfileView.contains('onEditingComplete: _handleAddProfileFormURL,'),
      isFalse,
    );
  });
}
