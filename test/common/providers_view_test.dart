import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('providers refresh action awaits batch update handler', () async {
    final providersView = await File('lib/views/proxies/providers.dart')
        .readAsString();

    expect(providersView.contains('onPressed: () async {'), isTrue);
    expect(providersView.contains('await _updateProviders();'), isTrue);
  });

  test('provider item refresh only updates groups after success', () async {
    final providersView = await File('lib/views/proxies/providers.dart')
        .readAsString();

    expect(
      providersView.contains('final success = await appController.safeRun<bool>('),
      isTrue,
    );
    expect(providersView.contains('if (success != true) return;'), isTrue);
  });

  test('providers batch refresh awaits aggregated error dialog', () async {
    final providersView = await File('lib/views/proxies/providers.dart')
        .readAsString();

    expect(
      providersView.contains(
        'await globalState.showAllUpdatingMessagesDialog(messages);',
      ),
      isTrue,
    );
  });
}
