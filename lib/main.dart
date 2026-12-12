import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'ui/splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  const windowOptions = WindowOptions(
    titleBarStyle: TitleBarStyle.hidden,
    backgroundColor: Colors.black,
  );

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.setFullScreen(true);
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(const ElsaApp());
}

class ElsaApp extends StatelessWidget {
  const ElsaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Elsa 3.0',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: Colors.black,
        textTheme: ThemeData.dark().textTheme.apply(
              fontFamilyFallback: const [
                'Nirmala UI',
                'Noto Sans Malayalam',
                'Arial',
              ],
            ),
      ),
      home: const SplashScreen(),
    );
  }
}
