#!/bin/bash
# Durcit macOS pour un usage en NAS. À lancer en administrateur :
#   sudo ~/NAS/scripts/securiser.sh
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "À lancer avec sudo."; exit 1; }
FW=/usr/libexec/ApplicationFirewall/socketfilterfw

echo "▸ Pare-feu activé, mode furtif (ne répond pas aux sondes réseau)"
$FW --setglobalstate on >/dev/null
$FW --setstealthmode on >/dev/null
$FW --setallowsigned on >/dev/null
for app in /Applications/Jellyfin.app /Applications/OrbStack.app /Applications/Tailscale.app /Applications/NASBox.app; do
    [ -d "$app" ] && $FW --add "$app" >/dev/null && $FW --unblockapp "$app" >/dev/null && echo "  autorisé : $(basename "$app")"
done

echo "▸ Partage de fichiers : invités interdits, signature SMB obligatoire"
sysadminctl -smbGuestAccess off 2>/dev/null
sysadminctl -guestAccount off 2>/dev/null
sharing -l | awk -F'\t+' '/^name:/ {n=$2} /guest access:/ && $NF+0 == 1 {print n}' | sort -u |
    while read -r share; do sharing -e "$share" -g 000 && echo "  accès invité retiré : $share"; done
defaults write /Library/Preferences/SystemConfiguration/com.apple.smb.server SigningRequired -bool true

echo "▸ Mises à jour de sécurité installées automatiquement"
softwareupdate --schedule on >/dev/null 2>&1
defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticCheckEnabled -bool true
defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool true
defaults write /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall -bool true
defaults write /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall -bool true

echo "▸ Mode serveur : pas de veille, redémarrage après coupure, réveil réseau"
pmset -a sleep 0 autorestart 1 womp 1 disksleep 20

echo "✓ Terminé."
