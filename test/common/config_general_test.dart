import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('general config actions await async handlers', () async {
    final generalView = await File('lib/views/config/general.dart')
        .readAsString();

    expect(generalView.contains('onTap: () async {'), isTrue);
    expect(generalView.contains('await handleShowPortDialog();'), isTrue);
  });
}
