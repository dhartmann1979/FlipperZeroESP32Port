// Einstellungen (shared_preferences).

import 'package:shared_preferences/shared_preferences.dart';

import '../firmware/releases.dart';

class AppSettings {
  late SharedPreferences _p;

  String source = defaultRepo;
  bool prerelease = true;
  bool autoconnect = true;
  bool wake = true;
  bool autostream = true;
  bool autoCatalog = true;
  String manualPort = '';
  String preset = 'tembed';
  String font = 'plex';
  double scale = 1.0;
  bool effects = true;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    source = _p.getString('source') ?? source;
    prerelease = _p.getBool('prerelease') ?? prerelease;
    autoconnect = _p.getBool('autoconnect') ?? autoconnect;
    wake = _p.getBool('wake') ?? wake;
    autostream = _p.getBool('autostream') ?? autostream;
    autoCatalog = _p.getBool('autoCatalog') ?? autoCatalog;
    manualPort = _p.getString('manualPort') ?? manualPort;
    preset = _p.getString('preset') ?? preset;
    font = _p.getString('font') ?? font;
    scale = _p.getDouble('scale') ?? scale;
    effects = _p.getBool('effects') ?? effects;
  }

  Future<void> save() async {
    await _p.setString('source', source);
    await _p.setBool('prerelease', prerelease);
    await _p.setBool('autoconnect', autoconnect);
    await _p.setBool('wake', wake);
    await _p.setBool('autostream', autostream);
    await _p.setBool('autoCatalog', autoCatalog);
    await _p.setString('manualPort', manualPort);
    await _p.setString('preset', preset);
    await _p.setString('font', font);
    await _p.setDouble('scale', scale);
    await _p.setBool('effects', effects);
  }
}
