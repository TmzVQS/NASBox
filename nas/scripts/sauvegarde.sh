#!/bin/bash
# Copie versionnée chaque nuit des dossiers A_SAUVEGARDER (nas.conf) vers SAUVEGARDE/Copies/AAAA-MM-JJ.
# Les fichiers inchangés sont des liens physiques vers la copie précédente : chaque copie est
# complète mais n'occupe que la place des fichiers modifiés. Une suppression ou un rançongiciel
# sur le disque de données ne touche donc pas les copies des jours précédents.
set -uo pipefail
source "$(dirname "$0")/commun.sh"
exec >> "$LOGS/sauvegarde.log" 2>&1

echec() { log "ÉCHEC : $1"; etat sauvegarde false "$1"; notifier "Sauvegarde du NAS échouée" "$1"; exit 1; }

VERROU="$ETAT/sauvegarde.verrou"
if ! mkdir "$VERROU" 2>/dev/null; then
    # Verrou laissé par une sauvegarde interrompue (coupure de courant…) : sans ce contrôle, plus aucune ne partirait.
    pid="$(cat "$VERROU/pid" 2>/dev/null)"
    if [ -n "$pid" ] && ps -p "$pid" -o command= | grep -q sauvegarde; then log "Une sauvegarde est déjà en cours"; exit 0; fi
    log "Verrou d'une sauvegarde interrompue : repris"
fi
echo $$ > "$VERROU/pid"
trap 'rm -f "$VERROU/pid"; rmdir "$VERROU"' EXIT

log "── Début de la sauvegarde"
monte "$SAUVEGARDE" || echec "le disque $(basename "$SAUVEGARDE") n'est pas branché"
monte "$DONNEES" || echec "le disque $(basename "$DONNEES") n'est pas branché"
RSYNC=/opt/homebrew/bin/rsync
[ -x "$RSYNC" ] || echec "rsync manquant : brew install rsync"

COPIES="$SAUVEGARDE/Copies"
# Accès refusé par macOS : le dire clairement, au lieu de laisser chaque copie échouer.
ls "$SAUVEGARDE" >/dev/null 2>&1 && ls "$DONNEES" >/dev/null 2>&1 \
    || echec "macOS refuse l'accès au disque : Réglages Système › Confidentialité et sécurité › Fichiers et dossiers › NASBox › Volumes amovibles"
mkdir -p "$COPIES" || echec "impossible d'écrire sur $(basename "$SAUVEGARDE")"
AUJOURDHUI="$(date +%Y-%m-%d)"
PRECEDENTE="$(ls -1 "$COPIES" | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' | grep -v "$AUJOURDHUI" | sort | tail -1)"
CIBLE="$COPIES/$AUJOURDHUI"
mkdir -p "$CIBLE" || echec "impossible d'écrire sur $(basename "$SAUVEGARDE")"

erreurs=0
for src in "${A_SAUVEGARDER[@]}"; do
    vol="$(basename "$(echo "$src" | cut -d/ -f1-3)")"
    rel="${src#/Volumes/$vol/}"
    if ! monte "/Volumes/$vol" || [ ! -d "$src" ]; then log "ignoré (absent) : $src"; continue; fi
    dest="$CIBLE/$vol/$rel"
    mkdir -p "$dest"
    lien=()
    [ -n "$PRECEDENTE" ] && [ -d "$COPIES/$PRECEDENTE/$vol/$rel" ] && lien=(--link-dest="$COPIES/$PRECEDENTE/$vol/$rel")
    log "copie : $src"
    # Les vignettes et vidéos réencodées d'Immich se régénèrent : inutile de les garder.
    "$RSYNC" -a --delete --numeric-ids ${lien[@]+"${lien[@]}"} \
        --exclude='.DS_Store' --exclude='.Spotlight-V100' --exclude='.Trashes' --exclude='.fseventsd' \
        --exclude='Immich/thumbs/' --exclude='Immich/encoded-video/' \
        "$src/" "$dest/" || { code=$?; erreurs=$((erreurs + 1)); log "erreur rsync ($code) sur $src"; }
done
ln -sfn "$AUJOURDHUI" "$COPIES/derniere"

# Rétention : une copie par jour sur GARDER_JOURS jours, une par semaine, une par mois.
garder=()
jours=0; semaines=" "; mois=" "; nbs=0; nbm=0
for c in $(ls -1 "$COPIES" | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' | sort -r); do
    s="$(date -j -f %Y-%m-%d "$c" +%G-%V)"; m="${c:0:7}"
    garde=0
    [ $jours -lt "$GARDER_JOURS" ] && { garde=1; jours=$((jours + 1)); }
    if [[ "$semaines" != *" $s "* ]]; then semaines="$semaines$s "; [ $nbs -lt "$GARDER_SEMAINES" ] && garde=1; nbs=$((nbs + 1)); fi
    if [[ "$mois" != *" $m "* ]]; then mois="$mois$m "; [ $nbm -lt "$GARDER_MOIS" ] && garde=1; nbm=$((nbm + 1)); fi
    [ $garde = 1 ] && garder+=("$c")
done
for c in $(ls -1 "$COPIES" | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'); do
    if [[ " ${garder[*]:-} " != *" $c "* ]]; then log "suppression de l'ancienne copie $c"; rm -rf "${COPIES:?}/$c"; fi
done

libre="$(df -P "$SAUVEGARDE" | awk 'NR==2 {print 100 - $5}')"
nb="$(ls -1 "$COPIES" | grep -cE '^[0-9]{4}-')"
if [ $erreurs -gt 0 ]; then echec "$erreurs dossier(s) mal copié(s), voir ~/NAS/logs/sauvegarde.log"; fi
msg="$nb copies, ${libre}% libre sur $(basename "$(volume_de "$SAUVEGARDE")")"
# Sur le même disque que les données, les copies protègent d'une suppression, pas d'une panne du disque.
[ "$(volume_de "$SAUVEGARDE")" = "$(volume_de "$DONNEES")" ] && msg="$msg (même disque que les données)"
[ "${libre%\%}" -lt 10 ] && notifier "Disque de sauvegarde presque plein" "$msg"
etat sauvegarde true "$msg"
log "── Terminé : $msg"
