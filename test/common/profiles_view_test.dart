import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('profile action menu awaits async handlers', () async {
    final profilesView = await File('lib/views/profiles/profiles.dart')
        .readAsString();

    expect(profilesView.contains('await _handleCopyLink(context);'), isTrue);
    expect(profilesView.contains('await _handleExportFile(context);'), isTrue);
    expect(
      profilesView.contains('await _handleDeleteProfile(context);'),
      isTrue,
    );
  });

  test('profiles batch refresh awaits aggregated error dialog', () async {
    final profilesView = await File('lib/views/profiles/profiles.dart')
        .readAsString();

    expect(profilesView.contains('onPressed: () async {'), isTrue);
    expect(profilesView.contains('await _updateProfiles(profiles);'), isTrue);
    expect(
      profilesView.contains(
        'await globalState.showAllUpdatingMessagesDialog(messages);',
      ),
      isTrue,
    );
  });
}
