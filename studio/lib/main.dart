// ESP32 Port Studio – Desktop-App für den Flipper-Zero-Port auf dem LilyGo T-Embed CC1101:
// Firmware flashen, SD-Karte abgleichen, Apps installieren, Dateien verwalten, Live-Bild.

import 'package:material_ui/material_ui.dart';

import 'core/controller.dart';
import 'theme/n8_theme.dart';
import 'ui/pages/home_shell.dart';
import 'version.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final c = AppController();
  await c.init();
  runApp(PortStudioApp(c));
}

class PortStudioApp extends StatelessWidget {
  final AppController c;
  const PortStudioApp(this.c, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final look = c.look;
      return N8Scope(
        look: look,
        child: MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          theme: look.materialTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(look.scale)),
            child: N8Scope(look: look, child: child!),
          ),
          home: HomeShell(c),
        ),
      );
    },
  );
}
