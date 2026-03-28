import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('user feedback flows await dialogs and external navigation', () async {
    final globalState = await File('lib/state.dart').readAsString();
    final resourcesView = await File('lib/views/resources.dart').readAsString();
    final profileEdit = await File('lib/views/profiles/edit.dart')
        .readAsString();
    final scriptsView = await File('lib/views/config/scripts.dart')
        .readAsString();
    final aboutView = await File('lib/views/about.dart').readAsString();
    final networkDetection = await File(
      'lib/views/dashboard/widgets/network_detection.dart',
    ).readAsString();

    expect(globalState.contains('await launchUrl(Uri.parse(url));'), isTrue);
    expect(resourcesView.contains('await globalState.showMessage('), isTrue);
    expect(profileEdit.contains('await globalState.showMessage('), isTrue);
    expect(scriptsView.contains('await globalState.showMessage('), isTrue);
    expect(aboutView.contains('await globalState.openUrl('), isTrue);
    expect(networkDetection.contains('await globalState.showMessage('), isTrue);
  });
}
