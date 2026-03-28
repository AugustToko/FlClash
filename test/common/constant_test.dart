import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('unused equality constants are removed from common constants', () async {
    final source = await File('lib/common/constant.dart').readAsString();

    expect(source.contains('const listEquality = ListEquality();'), isFalse);
    expect(
      source.contains(
        'const navigationItemListEquality = ListEquality<NavigationItem>();',
      ),
      isFalse,
    );
    expect(
      source.contains('const groupListEquality = ListEquality<Group>();'),
      isFalse,
    );
    expect(
      source.contains(
        'const externalProviderListEquality = ListEquality<ExternalProvider>();',
      ),
      isFalse,
    );
    expect(
      source.contains('const packageListEquality = ListEquality<Package>();'),
      isFalse,
    );
    expect(
      source.contains(
        'const stringAndStringMapEquality = MapEquality<String, String>();',
      ),
      isFalse,
    );
    expect(
      source.contains('const stringAndStringMapEntryIterableEquality ='),
      isFalse,
    );
    expect(
      source.contains('const stringAndObjectMapEntryIterableEquality ='),
      isFalse,
    );
    expect(
      source.contains(
        'const delayMapEquality = MapEquality<String, Map<String, int?>>();',
      ),
      isFalse,
    );
    expect(
      source.contains('const stringSetEquality = SetEquality<String>();'),
      isFalse,
    );
  });
}
