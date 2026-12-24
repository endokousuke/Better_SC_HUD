import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'hud/hud_app.dart';

/// Minimum outer width in logical pixels; zero leaves height unconstrained.
const minimumWindowSize = Size(430, 500);

Future<void> configureWindowSize() async {
  await windowManager.ensureInitialized();
  await windowManager.setMinimumSize(minimumWindowSize);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    await configureWindowSize();
  }
  runApp(const HudApp());
}
