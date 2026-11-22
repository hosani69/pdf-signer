import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'incoming.dart';
import 'signer_page.dart';

void main([List<String> args = const []]) {
  WidgetsFlutterBinding.ensureInitialized();
  pdfrxFlutterInitialize();
  SystemIntegration.instance
    ..windowsLaunchPath = args.isNotEmpty ? args.first : null
    ..init();
  runApp(const PdfSignerApp());
}

class PdfSignerApp extends StatelessWidget {
  const PdfSignerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF1565C0);
    return MaterialApp(
      title: 'PDF Signer',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.light),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      home: const SignerPage(),
    );
  }
}
