import 'dart:io';

import 'package:setup_hooks/src/core_patch.dart';

void main(List<String> arguments) {
  if (arguments.length != 1) {
    stderr.writeln('Usage: dart apply_core_patches.dart <repository-root>');
    exitCode = 64;
    return;
  }
  try {
    applyCorePatches(rootDir: arguments.single);
  } catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}
