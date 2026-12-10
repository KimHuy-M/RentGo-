import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'screens/auth.dart';
import 'screens/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await api.restore();
  runApp(const RentGoApp());
}

class RentGoApp extends StatelessWidget {
  const RentGoApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1769ED));
    return MaterialApp(
      title: 'RentGo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme.copyWith(
          primary: const Color(0xff1769ed),
          onSurface: const Color(0xff152641),
        ),
        scaffoldBackgroundColor: const Color(0xfff6f9fd),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
      home: ValueListenableBuilder(
        valueListenable: api.me,
        builder: (context, me, _) =>
            me == null ? const AuthScreen() : Shell(key: ValueKey(me['id'])),
      ),
    );
  }
}
