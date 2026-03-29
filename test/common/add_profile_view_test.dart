import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scan import runs directly after scan and only while mounted', () async {
    final addProfileView = await File('lib/views/profiles/add.dart')
        .readAsString();

    expect(
      addProfileView.contains('class AddProfileView extends StatefulWidget {'),
      isTrue,
    );
    expect(
      addProfileView.contains(
        '    if (!mounted || url == null) {\n      return;\n    }\n    await _handleAddProfileFormURL(url);',
      ),
      isTrue,
    );
    expect(
      addProfileView.contains(
        'WidgetsBinding.instance.addPostFrameCallback((_) async {',
      ),
      isFalse,
    );
  });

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
