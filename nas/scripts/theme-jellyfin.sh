#!/bin/bash
# Installe (ou retire) le thème NASBox dans Jellyfin : « CSS personnalisé » de branding.xml.
#   theme-jellyfin.sh            installe ~/NAS/jellyfin/theme-nasbox.css
#   theme-jellyfin.sh retirer    revient à l'apparence d'origine
#   JELLYFIN_CONFIG=… pour un autre dossier de configuration (tests)
# Jellyfin est arrêté pendant la modification puis relancé s'il tournait.
set -euo pipefail
CONFIG="${JELLYFIN_CONFIG:-$HOME/Library/Application Support/jellyfin/config}"
CSS="$HOME/NAS/jellyfin/theme-nasbox.css"
BRANDING="$CONFIG/branding.xml"
[ -d "$CONFIG" ] || { echo "Configuration Jellyfin introuvable : $CONFIG"; exit 1; }
[ -f "$CSS" ] || { echo "Thème introuvable : $CSS"; exit 1; }

tournait=0
if [ -z "${JELLYFIN_CONFIG:-}" ] && pgrep -f "Jellyfin.app/Contents/MacOS/jellyfin" >/dev/null; then
    tournait=1
    osascript -e 'quit app "Jellyfin"' 2>/dev/null || true
    for _ in $(seq 1 20); do pgrep -f "Jellyfin.app/Contents/MacOS/jellyfin" >/dev/null || break; sleep 1; done
fi

if [ -f "$BRANDING" ]; then
    cp "$BRANDING" "$BRANDING.avant-theme"
else
    printf '<?xml version="1.0" encoding="utf-8"?>\n<BrandingOptions xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema" />\n' > "$BRANDING"
fi
/usr/bin/python3 - "$BRANDING" "${1:-installer}" "$CSS" <<'PY'
import sys, xml.etree.ElementTree as ET
path, mode, css_path = sys.argv[1:4]
ET.register_namespace("xsi", "http://www.w3.org/2001/XMLSchema-instance")
ET.register_namespace("xsd", "http://www.w3.org/2001/XMLSchema")
tree = ET.parse(path)
root = tree.getroot()
node = root.find("CustomCss")
if mode == "retirer":
    if node is not None:
        root.remove(node)
else:
    if node is None:
        node = ET.SubElement(root, "CustomCss")
    node.text = open(css_path, encoding="utf-8").read()
tree.write(path, encoding="utf-8", xml_declaration=True)
PY
echo "✓ Thème : ${1:-installé}."
[ $tournait = 1 ] && open -g -a Jellyfin
echo "Dans le navigateur, rechargez la page (⌘⇧R)."
