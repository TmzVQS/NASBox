#!/bin/bash
# Démarre Immich et Jellyfin quand leurs disques sont branchés.
#   services.sh demarrer   (lancé à l'ouverture de session puis toutes les 5 min)
#   services.sh arreter    (avant d'éteindre la baie ; suspend le redémarrage automatique)
#   services.sh reprendre  (annule « arreter »)
set -uo pipefail
source "$(dirname "$0")/commun.sh"
PAUSE="$ETAT/services-en-pause"

jellyfin_tourne() { pgrep -f "Jellyfin.app/Contents/MacOS/jellyfin" >/dev/null; }
docker_pret() { docker info >/dev/null 2>&1; }

case "${1:-demarrer}" in
demarrer)
    [ -e "$PAUSE" ] && exit 0
    if monte "$MEDIAS" && ! jellyfin_tourne && [ -d /Applications/Jellyfin.app ]; then
        log "Démarrage de Jellyfin"; open -g -a Jellyfin
    fi
    if monte "$DONNEES" && [ -d "$DONNEES/Photos/Immich" ]; then
        if ! docker_pret; then orb start >/dev/null 2>&1; for _ in $(seq 1 30); do docker_pret && break; sleep 2; done; fi
        if docker_pret && [ "$(docker ps -q --filter name=immich_server --filter status=running)" = "" ]; then
            log "Démarrage d'Immich"; (cd "$NAS_DIR/immich" && docker compose up -d) 2>&1
        fi
    fi
    ;;
arreter)
    touch "$PAUSE"
    log "Arrêt des services"
    (cd "$NAS_DIR/immich" && docker compose stop) 2>&1 || true
    osascript -e 'quit app "Jellyfin"' 2>/dev/null || pkill -f "Jellyfin.app/Contents/MacOS/jellyfin" || true
    echo "Services arrêtés. Vous pouvez éjecter les disques. Pour relancer : $0 reprendre"
    ;;
reprendre)
    rm -f "$PAUSE"; exec "$0" demarrer
    ;;
*) echo "usage: $0 demarrer|arreter|reprendre"; exit 2 ;;
esac
