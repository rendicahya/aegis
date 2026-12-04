import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/exam_screen.dart';
import 'screens/home_screen.dart';
import 'services/session_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // An exam that was never ended with the quit password resumes on launch.
  final session = await SessionStore().load();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(AegisApp(session: session));
}

class AegisApp extends StatelessWidget {
  const AegisApp({super.key, this.session});

  final ExamSession? session;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF1F3A93);
    return MaterialApp(
      title: 'Aegis',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: session == null
          ? const HomeScreen()
          : ExamScreen.restore(session: session!),
    );
  }
}
