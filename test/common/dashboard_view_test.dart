import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dashboard pop flow awaits edit-state persistence', () async {
    final dashboardView = await File('lib/views/dashboard/dashboard.dart')
        .readAsString();

    expect(dashboardView.contains('onPop: (context) async {'), isTrue);
    expect(dashboardView.contains('await _handleUpdateIsEdit();'), isTrue);
  });
}
