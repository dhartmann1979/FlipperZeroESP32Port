# portstudio (Python-Werkzeuge)

Kommandozeile und Emulator zum Protokoll des Flipper-Zero-ESP32-Ports. Die Desktop-App liegt in [`studio/`](../../studio).

```bash
pip install -r requirements.txt
python -m portstudio ports                 # gefundene T-Embed-Anschlüsse
python -m portstudio info                  # Geräteinfo
python -m portstudio ls /ext/apps
python -m portstudio put datei.sub /ext/subghz/
python -m portstudio sync --sd sdcard.zip  # SD-Inhalt abgleichen
python -m portstudio apps list             # installierte Apps
python -m portstudio releases              # Releases der Firmware-Quelle
python -m portstudio update                # OTA-Update aus dem neuesten Release
python -m portstudio flash                 # Komplett-Flash (esptool)
```

`python -m portstudio.emulator --root ./emu-sd --port 7777` startet einen Emulator der Flipper-Schnittstelle
(Konsole + RPC über TCP). Die Tests der App und `pytest` hier laufen dagegen.
