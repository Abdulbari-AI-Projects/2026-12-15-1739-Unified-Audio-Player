import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Directory dataDir;
  try {
    final support = await getApplicationSupportDirectory();
    dataDir = Directory(p.join(support.path, 'sada_audio'));
  } catch (_) {
    dataDir = Directory(p.join(Directory.systemTemp.path, 'sada_audio'));
  }

  final services = await SadaAppServices.bootstrap(
    dataDir: dataDir,
    useSimulatedEngine: false,
    enableDesktopIntegration: true,
    seedDemoIfEmpty: true,
  );

  runApp(
    ProviderScope(
      overrides: [
        sadaServicesProvider.overrideWithValue(services),
      ],
      child: const SadaApp(),
    ),
  );
}
