#!/bin/bash
# À lancer UNE FOIS, quand la baie est branchée avec ses disques neufs :
#   ~/NAS/scripts/preparer-disques.sh
# Pour chaque rôle (Médias, Données, Sauvegarde) il demande quel disque utiliser, EFFACE ce disque
# après confirmation, le formate en APFS (chiffré pour Données et Sauvegarde), puis crée les
# dossiers, les partages réseau, et démarre Immich et Jellyfin.
# Un rôle dont le volume existe déjà est sauté : le script peut être relancé sans risque.
# Autre possibilité : tout mettre sur un volume déjà branché (une baie en RAID, un gros disque) ;
# chaque rôle devient alors un dossier de ce volume et rien n'est effacé.
set -uo pipefail
source "$(dirname "$0")/commun.sh"

gras() { printf '\033[1m%s\033[0m\n' "$*"; }
rouge() { printf '\033[31m%s\033[0m\n' "$*"; }

lister() {
    echo
    gras "Disques externes branchés :"
    for d in $(diskutil list external physical | awk '/^\/dev\/disk/ {sub("/dev/","",$1); print $1}'); do
        info="$(diskutil info "$d")"
        nom="$(echo "$info" | awk -F': *' '/Media Name/ {print $2}')"
        taille="$(echo "$info" | awk -F': *' '/Disk Size/ {print $2}' | cut -d'(' -f1)"
        gras "  $d — $nom — $taille"
        diskutil list "$d" | tail -n +3 | sed 's/^/      /'
    done
    echo
}

# Chiffre le volume tout juste créé avec une phrase de passe choisie par l'utilisateur.
chiffrer() { # volume
    local p1 p2
    while true; do
        read -r -s -p "Phrase de passe pour $(basename "$1") (au moins 12 caractères) : " p1; echo
        [ ${#p1} -ge 12 ] || { rouge "Trop courte."; continue; }
        read -r -s -p "Encore une fois : " p2; echo
        [ "$p1" = "$p2" ] && break
        rouge "Les deux ne correspondent pas."
    done
    printf '%s' "$p1" | diskutil apfs encryptVolume "$1" -user disk -stdinpassphrase || return 1
    # Copie dans le trousseau de session (protégé par FileVault) pour ne jamais la perdre.
    security add-generic-password -U -a "$(basename "$1")" -s "NAS – phrase de passe $(basename "$1")" -w "$p1" \
        && echo "Phrase de passe enregistrée dans le trousseau (Trousseaux d'accès → « NAS – phrase de passe »)."
    unset p1 p2
}

preparer() { # volume, description, chiffré(0/1)
    local vol="$1" desc="$2" chiffre="$3" nom d reponse
    nom="$(basename "$vol")"
    if monte "$vol"; then gras "✓ $nom existe déjà ($desc)."; return 0; fi
    if ! disque_entier "$vol"; then   # un dossier sur un disque partagé : on le crée, rien n'est effacé
        local racine; racine="$(echo "$vol" | cut -d/ -f1-3)"
        monte "$racine" || { rouge "$(basename "$racine") n'est pas branché : impossible de créer $nom."; return 1; }
        mkdir -p "$vol" && gras "✓ dossier $nom créé sur $(basename "$racine") ($desc)."
        [ "$chiffre" = 1 ] && echo "  (pas de chiffrement : il ne s'applique qu'à un disque entier)"
        return 0
    fi
    if [ -d "$vol" ] && ! monte "$vol"; then
        rouge "$vol existe comme simple dossier (pas un disque) : supprimez-le d'abord."; return 1
    fi
    lister
    gras "Rôle : $nom — $desc"
    read -r -p "Identifiant du disque à utiliser (ex. disk4), ou Entrée pour passer : " d
    [ -z "$d" ] && { echo "Passé."; return 0; }
    if ! diskutil list external physical | grep -q "^/dev/$d "; then rouge "$d n'est pas un disque externe physique."; return 1; fi
    rouge "TOUT le contenu de $d va être effacé définitivement."
    read -r -p "Tapez EFFACER $d pour confirmer : " reponse
    [ "$reponse" = "EFFACER $d" ] || { echo "Annulé."; return 1; }
    diskutil eraseDisk APFS "$nom" GPT "$d" || return 1
    if [ "$chiffre" = 1 ]; then chiffrer "$vol" || rouge "Chiffrement non appliqué : relancez-le depuis Utilitaire de disque."; fi
}

dossiers() {
    gras "Création des dossiers…"
    monte "$MEDIAS" && mkdir -p "$MEDIAS"/{Films,Séries,Musique,Téléchargements}
    monte "$DONNEES" && mkdir -p "$DONNEES"/{Photos/Immich,"Photos/Archives",Vidéos\ perso,Documents}
    if monte "$SAUVEGARDE"; then
        mkdir -p "$SAUVEGARDE"/{Copies,TimeMachine}
        disque_entier "$SAUVEGARDE" && touch "$SAUVEGARDE/.metadata_never_index"
    fi
    # Immich range ses photos dans Données, où qu'il soit.
    if [ -f "$NAS_DIR/immich/.env" ]; then
        sed -i '' -e "s|^UPLOAD_LOCATION=.*|UPLOAD_LOCATION=\"$DONNEES/Photos/Immich\"|" \
                  -e "s|^ARCHIVES_LOCATION=.*|ARCHIVES_LOCATION=\"$DONNEES/Photos/Archives\"|" "$NAS_DIR/immich/.env"
    fi
}

# Propose de tout mettre sur un volume déjà branché, quand aucun rôle n'est encore prêt.
choisir_mode() {
    monte "$MEDIAS" || monte "$DONNEES" || monte "$SAUVEGARDE" && return 0
    echo
    gras "Comment organiser le NAS ?"
    echo "  1. Un disque par rôle : chaque disque choisi est EFFACÉ puis formaté (Données et Sauvegarde chiffrés)."
    echo "  2. Tout sur un volume déjà branché (baie en RAID, gros disque) : rien n'est effacé, chaque rôle"
    echo "     devient un dossier de ce volume. Pas de chiffrement, et la sauvegarde est sur le même disque."
    local choix vols i v
    read -r -p "Votre choix (1 ou 2) : " choix
    [ "$choix" = 2 ] || return 0
    vols=()
    while IFS= read -r v; do vols+=("$v"); done < <(find /Volumes -mindepth 1 -maxdepth 1 -type d ! -name "NAS-*" 2>/dev/null |
        while IFS= read -r v; do monte "$v" && [ "$(diskutil info "$v" | awk -F': *' '/Internal/ {print $2; exit}')" != "Yes" ] && echo "$v"; done)
    [ ${#vols[@]} -gt 0 ] || { rouge "Aucun volume externe branché."; exit 1; }
    for i in "${!vols[@]}"; do echo "  $((i + 1)). $(basename "${vols[$i]}") — $(df -H "${vols[$i]}" | awk 'NR==2 {print $4 " libres sur " $2}')"; done
    read -r -p "Numéro du volume : " i
    v="${vols[$((i - 1))]:-}"
    [ -n "$v" ] && [ "$i" -ge 1 ] 2>/dev/null || { rouge "Choix invalide."; exit 1; }
    sed -i '' -e "s|^MEDIAS=.*|MEDIAS=\"$v/Medias\"|" -e "s|^DONNEES=.*|DONNEES=\"$v/Donnees\"|" \
              -e "s|^SAUVEGARDE=.*|SAUVEGARDE=\"$v/Sauvegarde\"|" "$NAS_DIR/nas.conf"
    # shellcheck source=/dev/null
    source "$NAS_DIR/nas.conf"
    gras "nas.conf mis à jour : tout sur $(basename "$v")."
}

systeme() { # partages, Spotlight, exclusions Time Machine : demande le mot de passe administrateur
    gras "Partages réseau et réglages système (mot de passe administrateur demandé)…"
    sudo -v || return 1
    partager() { # chemin, nom
        monte "$(echo "$1" | cut -d/ -f1-3)" || return 0
        sudo sharing -l | grep -q "^path:[[:space:]]*$1\$" && { echo "  déjà partagé : $2"; return 0; }
        sudo sharing -a "$1" -n "$2" -S "$2" -g 000 && echo "  partagé : $2 → smb://$(scutil --get LocalHostName).local/$2"
    }
    partager "$MEDIAS" "Medias"
    partager "$DONNEES" "Donnees"
    partager "$SAUVEGARDE/TimeMachine" "TimeMachine"
    for v in "$MEDIAS" "$DONNEES" "$SAUVEGARDE"; do
        monte "$v" || continue
        sudo tmutil addexclusion -v "$v" 2>/dev/null   # ce Mac ne sauvegarde pas le NAS dans son propre Time Machine
    done
    monte "$SAUVEGARDE" && disque_entier "$SAUVEGARDE" && sudo mdutil -i off "$SAUVEGARDE" >/dev/null
}

gras "Préparation des disques du NAS"
choisir_mode
echo "Médias → $MEDIAS · Données → $DONNEES · Sauvegarde → $SAUVEGARDE (modifiable dans ~/NAS/nas.conf)"
preparer "$MEDIAS" "films, séries, musique (non chiffré)" 0
preparer "$DONNEES" "photos, vidéos perso, documents (chiffré)" 1
preparer "$SAUVEGARDE" "copies de Données + Time Machine du MacBook Air (chiffré)" 1
dossiers
systeme
rm -f "$ETAT/services-en-pause"
"$(dirname "$0")/services.sh" demarrer

echo
gras "Terminé. Dernières étapes manuelles :"
echo " 1. Au prochain démarrage, macOS demandera les phrases de passe : cochez « Mémoriser dans mon trousseau »."
echo " 2. Réglages → Général → Partage → Partage de fichiers (i) → TimeMachine → « Partager en tant que"
echo "    destination Time Machine », limite ${TIMEMACHINE_GO} Go. Puis sur le MacBook Air : Time Machine → Ajouter un disque."
echo " 3. Jellyfin : http://localhost:8096 — médiathèques sur $MEDIAS/Films, Séries, Musique."
echo " 4. Immich : http://localhost:2283 — créez le compte administrateur, puis l'app Immich sur le téléphone."
