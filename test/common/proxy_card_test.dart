import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('proxy card awaits proxy change handler', () async {
    final proxyCard = await File('lib/views/proxies/card.dart').readAsString();

    expect(proxyCard.contains('onPressed: () async {'), isTrue);
    expect(proxyCard.contains('await _changeProxy(ref);'), isTrue);
  });
}
