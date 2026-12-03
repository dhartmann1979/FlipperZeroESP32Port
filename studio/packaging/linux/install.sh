#!/usr/bin/env bash
# ESP32 Port Studio – Installation unter Linux (GNOME, KDE Plasma, XFCE, Cinnamon, MATE, LXQt, i3/sway …)
#   ./install.sh              für den aktuellen Benutzer nach ~/.local (ohne sudo)
#   sudo ./install.sh         systemweit nach /opt/port-studio, inkl. udev-Regel für den USB-Zugriff
#   ./install.sh --uninstall  entfernen (Einstellungen bleiben erhalten)
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
ID=de.dien8schicht.port_studio
MODE="${1:-install}"

if [ "$(id -u)" -eq 0 ]; then
  DEST=/opt/port-studio; BIN=/usr/local/bin; SHARE=/usr/share
else
  DEST="$HOME/.local/share/port-studio"; BIN="$HOME/.local/bin"; SHARE="${XDG_DATA_HOME:-$HOME/.local/share}"
fi
APPS="$SHARE/applications"; ICONS="$SHARE/icons/hicolor"; META="$SHARE/metainfo"

refresh() {
  command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t -f "$ICONS" 2>/dev/null || true
  command -v update-desktop-database >/dev/null && update-desktop-database -q "$APPS" 2>/dev/null || true
  command -v xdg-desktop-menu >/dev/null && xdg-desktop-menu forceupdate 2>/dev/null || true
  if [ "$(id -u)" -ne 0 ]; then
    for k in kbuildsycoca6 kbuildsycoca5; do
      if command -v $k >/dev/null; then $k --noincremental >/dev/null 2>&1 || true; break; fi
    done
  fi
  return 0
}

if [ "$MODE" = "--uninstall" ]; then
  rm -rf "$DEST" "$BIN/port-studio" "$APPS/$ID.desktop" "$META/$ID.metainfo.xml"
  find "$ICONS" \( -name "$ID.png" -o -name "$ID.svg" -o -name "$ID-symbolic.svg" \) -delete 2>/dev/null || true
  [ "$(id -u)" -eq 0 ] && rm -f /etc/udev/rules.d/99-port-studio.rules
  refresh
  echo "ESP32 Port Studio entfernt."
  exit 0
fi

mkdir -p "$DEST" "$BIN" "$APPS" "$ICONS" "$META"
# Programm (bundle) kopieren
rm -rf "$DEST.neu" && mkdir -p "$DEST.neu"
cp -a "$SRC/port_studio" "$SRC/lib" "$SRC/data" "$DEST.neu/"
cp -a "$SRC/icons" "$DEST.neu/" 2>/dev/null || true
rm -rf "$DEST" && mv "$DEST.neu" "$DEST"
chmod -R u+rwX,go+rX,go-w "$DEST"
ln -sfn "$DEST/port_studio" "$BIN/port-studio"

# Symbole, Startmenü, AppStream
cp -r "$SRC/icons/hicolor/." "$ICONS/"
sed "s#^Exec=.*#Exec=$BIN/port-studio#; s#^TryExec=.*#TryExec=$BIN/port-studio#" "$SRC/$ID.desktop" > "$APPS/$ID.desktop"
chmod 644 "$APPS/$ID.desktop"
cp "$SRC/$ID.metainfo.xml" "$META/" 2>/dev/null || true

# USB-Zugriff
if [ "$(id -u)" -eq 0 ]; then
  install -m 644 "$SRC/99-port-studio.rules" /etc/udev/rules.d/99-port-studio.rules
  udevadm control --reload-rules 2>/dev/null && udevadm trigger 2>/dev/null || true
else
  if ! id -nG | grep -qwE 'dialout|uucp|plugdev'; then
    echo "Hinweis: Für den USB-Zugriff einmal 'sudo ./install.sh' ausführen (udev-Regel)"
    echo "         oder den Benutzer der Gruppe dialout hinzufügen: sudo usermod -aG dialout $USER"
  fi
fi
refresh
echo "ESP32 Port Studio installiert: $DEST (Start: port-studio oder über das Startmenü)"
