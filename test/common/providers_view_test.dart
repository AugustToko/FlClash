import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('providers refresh action awaits batch update handler', () async {
    final providersView = await File('lib/views/proxies/providers.dart')
        .readAsString();

    expect(providersView.contains('onPressed: () async {'), isTrue);
    expect(providersView.contains('await _updateProviders();'), isTrue);
  });
}
