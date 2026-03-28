import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resources actions await async handlers', () async {
    final resourcesView = await File('lib/views/resources.dart').readAsString();

    expect(resourcesView.contains('await _updateUrl(url, ref);'), isTrue);
    expect(
      resourcesView.contains('await _handleUpdateGeoDataItem();'),
      isTrue,
    );
  });
}
