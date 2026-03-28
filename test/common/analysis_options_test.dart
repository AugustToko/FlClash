import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('root analyzer excludes vendored plugin workspaces', () async {
    final analysisOptions = await File('analysis_options.yaml').readAsString();

    expect(
      analysisOptions.contains('- plugins/flutter_distributor/**'),
      isTrue,
    );
    expect(analysisOptions.contains('- plugins/tray_manager/**'), isTrue);
  });

  test('global state does not hold deprecated CorePalette references', () async {
    final globalState = await File('lib/state.dart').readAsString();

    expect(globalState.contains('CorePalette? corePalette;'), isFalse);
    expect(
      globalState.contains(
        'package:material_color_utilities/palettes/core_palette.dart',
      ),
      isFalse,
    );
  });
}
