import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rule management actions await async handlers', () async {
    final globalRulesView = await File('lib/views/config/rules.dart')
        .readAsString();
    final profileOverwriteView = await File('lib/views/profiles/overwrite.dart')
        .readAsString();

    expect(globalRulesView.contains('onPressed: () async {'), isTrue);
    expect(globalRulesView.contains('await _handleAddOrUpdate();'), isTrue);
    expect(profileOverwriteView.contains('onPressed: () async {'), isTrue);
    expect(profileOverwriteView.contains('await _handleDelete();'), isTrue);
    expect(profileOverwriteView.contains('await _handleAddOrUpdate();'), isTrue);
  });
}
