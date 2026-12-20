#!/bin/bash
# Vérifie chaque jour la santé SMART des disques externes, leur température, l'espace libre
# et la présence des trois volumes du NAS. Notifie en cas de problème.
set -uo pipefail
source "$(dirname "$0")/commun.sh"
exec >> "$LOGS/sante.log" 2>&1
SMART="$(command -v smartctl)"   # Homebrew le range dans bin ou sbin selon la version
problemes=()   # pannes : SMART, secteurs, température, disque plein
absents=()
illisibles=()
lus=0
[ -n "$SMART" ] || problemes+=("santé des disques non vérifiée : smartctl manque (brew install smartmontools)")

vus="|"   # un disque partagé par plusieurs rôles n'est contrôlé qu'une fois
for vol in "$MEDIAS" "$DONNEES" "$SAUVEGARDE"; do
    if ! monte "$vol"; then absents+=("$(basename "$vol")"); continue; fi
    racine="$(volume_de "$vol")"
    [[ "$vus" == *"|$racine|"* ]] && continue
    vus="$vus$racine|"
    utilise="$(df -P "$racine" | awk 'NR==2 {sub("%","",$5); print $5}')"
    [ "$utilise" -ge 90 ] && problemes+=("$(basename "$racine") est plein à ${utilise}%")
done

disques="$(diskutil list external physical | awk '/^\/dev\/disk/ {sub("/dev/","",$1); print $1}')"
for d in $disques; do
    [ -n "$SMART" ] || break
    sortie="$($SMART -H -A "$d" 2>&1)"
    echo "$sortie" | grep -qE "result: (PASSED|FAILED)|SMART Health Status" || sortie="$($SMART -d sat -H -A "$d" 2>&1)"
    nom="$(diskutil info "$d" | awk -F': *' '/Media Name/ {print $2}')"
    # Aucune réponse du disque : ne jamais le compter comme sain (certains boîtiers USB ne transmettent pas SMART).
    if ! echo "$sortie" | grep -qE "result: (PASSED|FAILED)|SMART Health Status"; then
        illisibles+=("$nom"); log "$d ($nom) SMART illisible"; continue
    fi
    lus=$((lus + 1))
    # « FAILED » seul ne suffit pas : l'en-tête du tableau contient « WHEN_FAILED ».
    if echo "$sortie" | grep -qE "result: FAILED|FAILING_NOW|SMART Health Status: [^O]"; then problemes+=("$d ($nom) : SMART signale une défaillance"); fi
    realloues="$(echo "$sortie" | awk '/Reallocated_Sector_Ct|Current_Pending_Sector/ {s += $10} END {print s + 0}')"
    [ "$realloues" -gt 0 ] && problemes+=("$d ($nom) : $realloues secteurs défectueux")
    temp="$(echo "$sortie" | awk '/Temperature_Celsius/ {print $10; exit}')"
    [ -n "$temp" ] && [ "$temp" -ge 55 ] && problemes+=("$d ($nom) : ${temp} °C")
    log "$d ($nom) secteurs=$realloues temp=${temp:-?}"
done

joindre() { local IFS=$'\n'; echo "$*" | paste -sd ';' - | sed 's/;/ ; /g'; }
if [ ${#absents[@]} -gt 0 ]; then
    log "absents : ${absents[*]}"
    # Une seule notification par jour pour un disque absent (la baie peut être éteinte exprès).
    if [ "$(cat "$ETAT/absents-notifie" 2>/dev/null)" != "$(date +%F)" ]; then
        notifier "NAS : disque non branché" "$(joindre "${absents[@]}")"
        date +%F > "$ETAT/absents-notifie"
    fi
fi
if [ ${#problemes[@]} -eq 0 ]; then
    if [ $lus -eq 0 ]; then msg="Santé des disques non lisible"; else msg="$lus disque(s) en bonne santé"; fi
    [ $lus -gt 0 ] && [ ${#illisibles[@]} -gt 0 ] && msg="$msg ; non lisible : $(joindre "${illisibles[@]}")"
    etat sante true "$msg"
else
    msg="$(joindre "${problemes[@]}")"
    etat sante false "$msg"; log "PROBLÈME : $msg"
    notifier "NAS : disque à surveiller" "$msg"
fi
