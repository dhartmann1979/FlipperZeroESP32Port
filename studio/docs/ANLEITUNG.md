# Schnellstart: T-Embed mit ESP32 Port Studio

![T-Embed Flipper Zero](../../docs/brand/banner-1280.png)

In fünf Schritten vom Download bis zur laufenden Firmware mit Apps.

## 1. App laden

Auf [GitHub → Releases](https://github.com/dhartmann1979/FlipperZeroESP32Port/releases) das neueste Release öffnen und
die Datei für das eigene System laden:

| System | Datei | Start |
|---|---|---|
| Windows | `PortStudio-windows-x86_64.zip` | entpacken, `port_studio.exe` |
| macOS | `PortStudio-macos.zip` | entpacken, nach *Programme* ziehen, beim ersten Mal Rechtsklick → *Öffnen* |
| Linux | `PortStudio-linux-x86_64.tar.gz` | entpacken, `sudo ./install.sh`, dann „ESP32 Port Studio“ im Startmenü |

Unter Linux richtet `sudo ./install.sh` auch die USB-Rechte ein. Ohne sudo: `./install.sh` und einmal
`sudo usermod -aG dialout $USER` (danach ab- und wieder anmelden).

## 2. T-Embed anschließen

USB-C-Kabel einstecken (ein Datenkabel, kein reines Ladekabel). Die App sucht das Gerät selbst, weckt die
Flipper-Schnittstelle auf und verbindet sich. Oben in der Statusleiste steht dann **Verbunden** mit Firmware-Version,
freiem SD-Speicher und Akkustand.

## 3. Firmware aktualisieren

Seite **Firmware**:

- **Update installieren** – der normale Weg. Die Firmware wird auf die SD-Karte geladen, der T-Embed installiert sie
  selbst und startet neu. Einstellungen und SD-Inhalt bleiben.
- **Komplett flashen** – für ein neues Gerät, eine andere Firmware oder wenn das Gerät „altes Layout“ meldet. Schreibt
  Bootloader, Partitionstabelle und Firmware. Klappt der automatische Wechsel in den Download-Modus nicht:
  **BOOT-Taste halten, USB einstecken, loslassen**, dann erneut *Komplett flashen*.

## 4. SD-Karte befüllen

Seite **SD-Karte** → *Aus Release* → **Prüfen** → **Dateien übertragen**. Es kommt nur dazu, was fehlt oder sich
geändert hat; eigene Dateien bleiben unangetastet. Vorher lohnt sich *Ganze SD-Karte sichern*.

## 5. Apps installieren

Seite **Apps**: Jede App zeigt ihren Stand. **Aktualisieren** bringt alle veralteten Apps auf den Stand des Releases,
der Download-Knopf an einer Karte installiert einzeln. Eigene `.fap`-Dateien über *Eigene .fap installieren*.

Mehr dazu im [Handbuch](HANDBUCH.md).
