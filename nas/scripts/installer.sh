#!/bin/bash
# Installe les tâches automatiques du NAS (LaunchAgents de l'utilisateur) :
#   services   à l'ouverture de session puis toutes les 5 min : démarre Immich/Jellyfin si les disques sont là
#   sauvegarde chaque nuit à SAUVEGARDE_HEURE
#   sante      chaque jour à 9 h et à l'ouverture de session
set -euo pipefail
source "$(dirname "$0")/commun.sh"
SCRIPTS="$NAS_DIR/scripts"
AGENTS="$HOME/Library/LaunchAgents"
mkdir -p "$AGENTS"

# La sauvegarde passe par NASBox : macOS refuse les disques externes à un agent /bin/bash.
NASBOX="/Applications/NASBox.app/Contents/MacOS/NASBox"

agent() { # nom, script, plist supplémentaire
    local programme="<string>/bin/bash</string><string>$SCRIPTS/$2</string>"
    [ "$1" = sauvegarde ] && [ -x "$NASBOX" ] && programme="<string>$NASBOX</string><string>--sauvegarde</string>"
    local label="com.tmzvqs.nas.$1" f="$AGENTS/com.tmzvqs.nas.$1.plist"
    cat > "$f" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$label</string>
    <key>ProgramArguments</key><array>$programme</array>
    <key>StandardOutPath</key><string>$LOGS/$1.log</string>
    <key>StandardErrorPath</key><string>$LOGS/$1.log</string>
    <key>LowPriorityIO</key><true/>
$3
</dict>
</plist>
PLIST
    launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$f"
    echo "✓ $label"
}

agent services services.sh "    <key>RunAtLoad</key><true/>
    <key>StartInterval</key><integer>300</integer>"
agent sauvegarde sauvegarde.sh "    <key>StartCalendarInterval</key><dict><key>Hour</key><integer>${SAUVEGARDE_HEURE}</integer><key>Minute</key><integer>0</integer></dict>"
agent sante sante.sh "    <key>RunAtLoad</key><true/>
    <key>StartCalendarInterval</key><dict><key>Hour</key><integer>9</integer><key>Minute</key><integer>0</integer></dict>"
