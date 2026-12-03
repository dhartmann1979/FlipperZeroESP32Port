# ESP32 Port Studio

![T-Embed Flipper Zero](../docs/brand/banner-1280.png)

**[Schnellstart](docs/ANLEITUNG.md) · [Handbuch](docs/HANDBUCH.md)**

Desktop-App für den Flipper-Zero-ESP32-Port auf dem **LilyGo T-Embed CC1101** – für Windows, macOS und Linux,
gebaut mit Flutter im Die-N8schicht-Design (Farbprofil „T-Embed“ in Bernstein, weitere Profile wählbar).

![Gerät](docs/screenshots/geraet.png)

## Was sie kann

| Seite | Funktion |
|---|---|
| **Gerät** | Live-Bild des Displays, Steuerkreuz (auch per Tastatur, Umschalt = langer Druck), Bildschirmfoto, Geräte- und Akkuwerte, Uhrzeit setzen, Neustart |
| **Dateien** | Explorer für SD-Karte (`/ext`) und internen Speicher (`/int`): hoch-/herunterladen (auch ganze Ordner), umbenennen, löschen, neuer Ordner, `.fap` direkt starten |
| **Apps** | Katalog aus der `sdcard.zip` des Releases gegen die installierten Apps: *nicht installiert / installiert / Update verfügbar / nur auf dem Gerät*, mit Symbol, Kategorie und API-Version. Installieren, alle aktualisieren, entfernen, starten, eigene `.fap` mit Kategorie installieren |
| **SD-Karte** | SD-Inhalt aus Release, ZIP oder Ordner mit der Karte abgleichen (Größe oder MD5), nur Fehlendes/Geändertes übertragen, ganze Karte sichern |
| **Firmware** | Installierte Version gegen die Releases, Release-Notizen, **OTA-Update** über die SD-Karte, **Komplett flashen** (Bootloader + Partitionen + Firmware) über den ROM-Download-Modus – ohne esptool oder Python |
| **Einstellungen** | Firmware-Quelle (eigener Fork, Upstream auf GitHub, Upstream-Server, eigene URL oder lokaler Build-Ordner), Vorabversionen, automatisch verbinden, Aussehen, Protokoll |

Die App verbindet sich selbst: Sie weckt über die USB-Konsole die Flipper-Schnittstelle des Ports auf
(`qflipper`) und spricht dann das Flipper-Protobuf-RPC. Für das Komplett-Flashen schickt sie das Gerät in den
Download-Modus; klappt das nicht, BOOT-Taste halten und einstecken.

## Firmware-Releases

Der Workflow `.github/workflows/release.yml` baut bei jedem Tag `v*` (oder manuell) Firmware, `sdcard.zip` und die
App für alle drei Systeme und legt alles in ein GitHub-Release. Die App lädt von dort (Prüfsummen werden geprüft,
Downloads zwischengespeichert).

```bash
git tag v2.0.0-dh1 && git push origin v2.0.0-dh1
```

## Installation

- **Windows:** `PortStudio-windows-x86_64.zip` entpacken, `port_studio.exe` starten.
- **macOS:** `PortStudio-macos.zip` entpacken, „ESP32 Port Studio“ in *Programme* ziehen. Beim ersten Start
  Rechtsklick → *Öffnen* (nicht signiert).
- **Linux:** `PortStudio-linux-x86_64.tar.gz` entpacken und `./install.sh` ausführen. Das legt Startmenü-Eintrag,
  Symbole in allen Größen (hicolor, scalable, symbolic – GNOME, KDE Plasma, XFCE, Cinnamon, MATE, LXQt) und die
  AppStream-Beschreibung an. `sudo ./install.sh` installiert systemweit und richtet die udev-Regel für den
  USB-Zugriff ein; ohne sudo den Benutzer in die Gruppe `dialout` aufnehmen.

## Entwicklung

```bash
cd studio
flutter pub get
flutter run -d linux            # bzw. windows / macos
flutter analyze && flutter test
```

- Flutter **3.50.1** (wie der N8 Client).
- Die Tests laufen gegen den Emulator aus `tools/portstudio` (Python mit `protobuf` und `pyserial`;
  `PORTSTUDIO_PYTHON` zeigt bei Bedarf auf den Interpreter) und gegen einen simulierten ESP32-S3-ROM.
- Ohne Hardware testen: `python -m portstudio.emulator --root ./emu-sd` in `tools/portstudio` starten und in den
  Einstellungen als festen Anschluss `socket://127.0.0.1:7777` eintragen.
- Symbole neu erzeugen (nach Änderung von `assets/brand/port-studio-icon.svg`): `tool/icons.sh`
  (braucht `rsvg-convert` und Pillow).
- Protobuf-Klassen (`lib/proto`) stammen aus `tools/portstudio/proto/src` (flipperzero-protobuf 0.25):
  `protoc --dart_out=lib/proto -I ../tools/portstudio/proto/src ../tools/portstudio/proto/src/*.proto`

## Aufbau

```
lib/device/    USB-Seriell bzw. TCP, Aufwecken, RPC-Rahmen, Speicher/System/Apps/Bildschirm
lib/firmware/  Image-Prüfung, Partitionstabelle, ROM-Flasher (SLIP, zlib, MD5), Release-Quellen
lib/content/   SD-Inhalt (ZIP/Ordner), Abgleich, FAP-Metadaten und Symbole
lib/core/      AppController (Verbindung, Auftragswarteschlange, Releases), Einstellungen
lib/ui/        Seiten und N8-Bausteine
packaging/     Linux: .desktop, AppStream, Installer, udev-Regel, Symbole
```
