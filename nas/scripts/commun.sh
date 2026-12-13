# Fonctions partagées par les scripts du NAS. À sourcer, pas à exécuter.
NAS_DIR="$HOME/NAS"
[ "$(id -u)" = 0 ] && [ -n "${SUDO_USER:-}" ] && NAS_DIR="$(eval echo "~$SUDO_USER")/NAS"
# shellcheck source=/dev/null
source "$NAS_DIR/nas.conf"
ETAT="$NAS_DIR/etat"
LOGS="$NAS_DIR/logs"
mkdir -p "$ETAT" "$LOGS"
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:$HOME/.orbstack/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

notifier() { # titre, message
    /usr/bin/osascript -e "display notification \"${2//\"/\'}\" with title \"${1//\"/\'}\" sound name \"Basso\"" >/dev/null 2>&1 || true
}

# Écrit un petit JSON d'état lu par NASBox : nom, ok (true/false), message.
etat() {
    local msg="${3//\\/\\\\}"; msg="${msg//\"/\\\"}"
    printf '{"date":"%s","ok":%s,"message":"%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$msg" > "$ETAT/$1.json.tmp"
    mv "$ETAT/$1.json.tmp" "$ETAT/$1.json"
}

# Vrai si le chemin est un volume monté (et pas un simple dossier créé par erreur dans /Volumes).
monte() { [ -d "$1" ] && [ "$(/usr/bin/stat -f %d "$1")" != "$(/usr/bin/stat -f %d /Volumes)" ]; }

# Un rôle (MEDIAS, DONNEES, SAUVEGARDE) est soit un disque entier (/Volumes/NAS-Medias),
# soit un dossier sur un disque partagé (/Volumes/Save Disk MSI/Medias).
# volume_de affiche le point de montage du volume qui contient le chemin.
volume_de() { /bin/df -P "$1" 2>/dev/null | awk 'NR==2 { $1=$2=$3=$4=$5=""; sub(/^ +/, ""); print }'; }
# Vrai si le rôle est un disque entier, faux si c'est un dossier sur un disque.
disque_entier() { [ "$(echo "$1" | cut -d/ -f1-3)" = "$1" ]; }
