# Handbuch ESP32 Port Studio

![T-Embed Flipper Zero](../../docs/brand/banner-1280.png)

ESP32 Port Studio verwaltet den Flipper-Zero-ESP32-Port auf dem LilyGo T-Embed CC1101 über USB: Firmware, SD-Karte,
Apps und Dateien, dazu ein Live-Bild des Displays. Für den schnellen Einstieg siehe [Schnellstart](ANLEITUNG.md).

**Inhalt:** [Oberfläche](#oberfläche) · [Gerät](#gerät) · [Dateien](#dateien) · [Apps](#apps) ·
[SD-Karte](#sd-karte) · [Firmware](#firmware) · [Einstellungen](#einstellungen) · [Releases](#releases-veröffentlichen) ·
[Fehlerhilfe](#fehlerhilfe)

## Oberfläche

- **Kopfzeile:** Logo, Menü der sechs Seiten, rechts *Verbinden* bzw. *Trennen*. Rote Zahlen am Menü zeigen
  verfügbare App-Updates und eine neuere Firmware.
- **Statusleiste** darunter: Verbindung, Firmware, Board, freier SD-Speicher, Akku; rechts das gewählte Release und der
  laufende Auftrag mit Prozent.
- **Auftragsleiste** unten: erscheint bei längeren Aufgaben (Upload, Abgleich, Flashen) mit Fortschritt und
  *Abbrechen*. Aufträge laufen nacheinander – der T-Embed kann immer nur eine Sache zur Zeit.

## Gerät

![Gerät](screenshots/geraet.png)

- **Bildschirm:** Live-Bild des 128×64-Displays (Schalter *Live*). Bedienen mit dem Steuerkreuz, *Zurück* und
  *Lang Zurück*, oder mit der Tastatur: Pfeile, Enter/Leertaste = OK, Esc/Rücktaste = Zurück, mit gehaltener
  Umschalttaste = langer Druck. Ein langer Klick auf einen Knopf ist ebenfalls ein langer Druck.
- **Foto:** speichert das aktuelle Bild als PNG (vierfach vergrößert).
- **Gerät:** Firmware, Board, ob OTA-Updates möglich sind, API-Version, SD-Karte, Akku. *Alle Werte* zeigt sämtliche
  Angaben des Geräts. *Uhrzeit setzen* übernimmt die Uhrzeit des Rechners, *Neustart* startet den T-Embed neu.

## Dateien

![Dateien](screenshots/dateien.png)

Explorer für **SD-Karte** (`/ext`) und **internen Speicher** (`/int`). Klick auf einen Ordner öffnet ihn, die
Pfadleiste und der Pfeil führen zurück.

- *Dateien hochladen* / *Ordner hochladen* in den aktuellen Ordner
- Menü ⋮ an jedem Eintrag: *Herunterladen* (Ordner samt Inhalt), *Umbenennen*, *Löschen*, bei `.fap`
  *Auf dem Gerät starten*
- Doppelklick auf eine Datei lädt sie herunter

## Apps

![Apps](screenshots/apps.png)

Vergleicht den **Katalog** (alle `.fap` aus der `sdcard.zip` des Releases) mit den Apps auf der SD-Karte
(`/ext/apps/<Kategorie>/`):

| Status | Bedeutung |
|---|---|
| nicht installiert | im Katalog, nicht auf der Karte |
| installiert | gleiche Datei (MD5) wie im Katalog |
| Update verfügbar | auf der Karte, aber anders als im Katalog |
| nur auf dem Gerät | selbst installiert, nicht im Katalog |

- **x aktualisieren** bringt alle veralteten Apps auf den neuen Stand.
- Download-Knopf an der Karte installiert eine App, inklusive ihrer Daten aus `apps_assets/<appid>/`.
- Menü ⋮: *Neu installieren*, *Auf dem Gerät starten*, *Entfernen*.
- *Eigene .fap installieren* fragt nach der Kategorie (Ordner unter `/ext/apps`).
- Suche, Statusfilter und Kategorie-Chips grenzen die Liste ein.
- *Katalog aus ZIP* nimmt eine beliebige `sdcard.zip` statt der aus dem Release.

## SD-Karte

![SD-Karte](screenshots/sd-karte.png)

1. **SD-Inhalt** wählen: *Aus Release*, *ZIP wählen* oder *Ordner wählen* (z. B. der `sdcard`-Ordner des Repos).
   Eine ZIP mit einem Oberordner `sdcard/` wird automatisch richtig entpackt.
2. **Prüfen**: vergleicht Ordner für Ordner mit der Karte. Ohne *MD5* zählt nur die Dateigröße (schnell), mit MD5
   auch der Inhalt (gründlich).
3. **Dateien übertragen**: kopiert nur, was *neu* oder *geändert* ist. Es wird nie etwas gelöscht.

**Sicherung:** *Ganze SD-Karte sichern* kopiert `/ext` komplett in einen Ordner `tembed-sd-<Datum>` auf dem Rechner.

## Firmware

![Firmware](screenshots/firmware.png)

- **Installiert:** Version und Board des Geräts; ein Hinweis zeigt, ob das gewählte Release neuer ist.
- **Releases:** Version wählen, Dateien und Notizen ansehen.
  - **Update installieren (OTA):** lädt `furi_esp32.bin` nach `/ext/update/`, der T-Embed prüft und installiert sie
    selbst und startet neu. Braucht das OTA-Partitionslayout (wird unter *Gerät* angezeigt).
  - **Komplett flashen:** schreibt `bootloader.bin` (0x0), `partition-table.bin` (0x8000) und `furi_esp32.bin`
    (erste App-Partition) über den ROM-Bootloader des ESP32-S3 und prüft alles per MD5. Die App schickt das Gerät
    dazu selbst in den Download-Modus. Die SD-Karte bleibt erhalten, Einstellungen im internen Speicher können
    zurückgesetzt werden.
- **Aus Dateien:** eigene Builds – eine `furi_esp32.bin` per OTA, oder einen Ordner (z. B. `build_t_embed` oder ein
  entpacktes `firmware-…zip`) komplett flashen.

## Einstellungen

![Einstellungen](screenshots/einstellungen.png)

- **Firmware-Quelle:**
  - *Mein Fork* – `dhartmann1979/FlipperZeroESP32Port` (Standard, mit SD-Inhalt und Apps)
  - *Upstream (GitHub)* – `Sor3nt/Flipper-Zero-ESP32-Port`
  - *Upstream-Server* – nur die aktuelle Firmware, ohne SD-Inhalt
  - *Eigene Quelle* – `besitzer/repo`, eine URL mit `version.txt` und den Dateien, oder ein lokaler Ordner
- *Vorabversionen anzeigen*, *App-Katalog automatisch laden*
- **Verbindung:** automatisch verbinden, Gerät wecken, Live-Bild beim Verbinden; *Fester Anschluss* nur wenn die
  Suche nicht klappt (z. B. `/dev/ttyACM1`, `COM5`) oder für den Emulator (`socket://127.0.0.1:7777`). Darunter die
  gefundenen Anschlüsse: *Flipper-RPC* (Schnittstelle der Firmware) und *Konsole/Download* (USB des ESP32-S3).
- **Aussehen:** Farbprofil (Standard *T-Embed*), Schrift, Größe, Glas-Effekte
- **Protokoll:** alle Meldungen der Sitzung, zum Kopieren bei Fehlern

Downloads werden mit ihrer SHA-256-Prüfsumme aus dem Release geprüft und zwischengespeichert.

## Releases veröffentlichen

Ein Tag `v<version>` auf `main` startet `.github/workflows/release.yml`:

```bash
git tag v2.0.0-dh1 && git push origin v2.0.0-dh1
```

Der Workflow setzt die Version in die Firmware, baut sie mit ESP-IDF 5.4.1, erzeugt `sdcard.zip` und `files.txt`,
baut die App für Linux, Windows und macOS und legt alles in ein GitHub-Release. Versionen mit Bindestrich
(`-dh1`, `-rc1`) werden als Vorabversion markiert. Alternativ unter *Actions → Release → Run workflow* mit Version.

## Fehlerhilfe

| Problem | Lösung |
|---|---|
| „Kein Gerät gefunden“ | Datenkabel prüfen; Linux: USB-Rechte (`sudo ./install.sh` oder Gruppe `dialout`); *Gerät wecken* einschalten |
| Verbindet nicht, Konsole gefunden | Firmware zu alt oder ohne Flipper-Schnittstelle → *Komplett flashen* |
| „Gerät beschäftigt (App offen?)“ | Auf dem T-Embed die laufende App beenden (Zurück) |
| OTA nicht möglich | Altes Partitionslayout → einmal *Komplett flashen* |
| Kein Download-Port beim Flashen | BOOT halten, USB einstecken, loslassen, erneut *Komplett flashen* |
| Releases laden nicht | Internetverbindung, GitHub-Limit (60 Abrufe/Stunde) – später erneut, oder lokale Quelle |
| macOS meldet „nicht verifiziert“ | Rechtsklick auf die App → *Öffnen* |
| Live-Bild bleibt bei „Warte auf Bild …“ | Die App fordert den Stream nach 6 s ohne Bild neu an (ab App 0.2.0). Bleibt es leer: Live-Schalter aus und wieder an, sonst USB kurz trennen |
| Linux: Verbindung bricht beim Einstecken ab | ModemManager greift sich den Port. `sudo ./install.sh` erneut ausführen (die udev-Regel schließt das Gerät jetzt aus) oder `sudo systemctl stop ModemManager` |
| Meldung „Das Gerät ist vor dem letzten Start abgestürzt …“ | Die Firmware merkt sich den letzten Absturz (Art, Adresse, Task). Text aus dem Protokoll kopieren und melden – damit lässt sich die Ursache finden |

Weitere Hilfe: Protokoll in den Einstellungen kopieren und im Repository als Issue melden.
