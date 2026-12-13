# NASBox

Fait d'un Mac (Apple Silicon) un NAS multimédia, et le gère depuis n'importe quel autre Mac.

## Côté serveur : le Mac mini

Le Mac qui a les disques. NASBox y surveille les disques, la sauvegarde de chaque nuit, Jellyfin, Immich et la sécurité,
et répond aux Mac appairés.

![Tableau de bord du serveur](docs/images/serveur-tableau-de-bord.png)

![Disques du serveur](docs/images/serveur-disques.png)

## Côté client : le MacBook Air

La même interface, à distance : état du NAS, films et séries, photos, et **transferts de fichiers par le Wi-Fi**,
chiffrés de bout en bout. Le client se met aussi à jour tout seul depuis le Mac mini.

![Tableau de bord du client](docs/images/client-tableau-de-bord.png)

![Transferts depuis le client](docs/images/client-transferts.png)

## Fonctionnement

- **Sur le Mac mini (serveur)** — repéré par `~/NAS/nas.conf` : tableau de bord, disques, sauvegardes, services,
  sécurité ; écoute les Mac appairés sur le port 47800 (annoncé en Bonjour `_nasbox._tcp`).
- **Sur un autre Mac (client)** : même interface, alimentée à distance. Appairage par un code à usage unique
  (8 caractères, 3 minutes, 5 essais) ; ensuite tout est chiffré en ChaCha20-Poly1305 avec une clé partagée
  de 256 bits, chaque requête est datée et à usage unique (pas de rejeu). « Retirer tous les appareils » change la clé.
- **Films et séries** : médiathèque native sur l'API Jellyfin (affiches, fiches, épisodes, reprise, lecture
  AVPlayer — directe pour MP4/MOV, HLS convertie par Jellyfin pour le reste).
- **Photos** : l'interface d'Immich intégrée.
- **Transferts** : parcourir Médias, Données et **Disques** (chaque disque externe du Mac mini en entier, jamais
  son disque interne ; les sauvegardes en lecture seule), envoyer des fichiers ou des dossiers (bouton ou glisser-déposer),
  télécharger, créer des dossiers. Tout passe par la liaison chiffrée de NASBox (Wi-Fi à la maison, Tailscale
  ailleurs) : le contenu part en morceaux de 1 Mo, chacun scellé en ChaCha20-Poly1305 et lié à la requête et à sa
  position (ni échange, ni perte, ni rejeu possible). Le Mac mini refuse tout chemin hors de ces dossiers
  (`..`, liens symboliques), n'écrase jamais un fichier (« nom 2.ext ») et écrit dans un fichier temporaire
  renommé à la fin. Une app (`.app`) ou un dossier voyage zippé (ditto), dans les deux sens, et arrive dézippé avec ses liens et ses droits.
- **Mises à jour** : comme les autres apps, NASBox regarde au lancement (une fois par jour au plus) s'il existe
  une nouvelle release sur GitHub et la propose (menu NASBox → Rechercher les mises à jour…, réglage dans
  Appareils). Un client peut aussi prendre la version installée sur le Mac mini, par la liaison chiffrée.
  Dans les deux cas, la nouvelle version n'est installée que si elle porte la même signature que l'app en place
  (`codesign -R`). Publier : `./release.sh X.Y.Z [notes.md]`.
- **Thème Jellyfin** : `~/NAS/jellyfin/theme-nasbox.css`, installé par `~/NAS/scripts/theme-jellyfin.sh`
  (ou le bouton de la page Services).

Les secrets (clé partagée, jeton Jellyfin) sont dans `~/Library/Application Support/NASBox/secrets`
(dossier 0700, fichiers 0600) : le trousseau macOS redemanderait le mot de passe après chaque mise à jour,
l'app n'ayant pas d'identifiant d'équipe Apple.

Options de lancement pour les tests : `--client` / `--server`, `--pane media`, `--demo` (données
d'exemple, sans réseau : ce sont les captures ci-dessus), `--folder MEDIAS/Films` (page Transferts), `--item <id>`, `--play <id>`,
`--pair-code CODE` (client) et `NASBOX_OPEN_PAIRING=1` (serveur, affiche un code sur la sortie standard).

Chaque rôle est soit un disque entier, soit un dossier sur un volume partagé (une baie en RAID, un gros disque) :
`~/NAS/nas.conf` le dit, et « Préparer les disques » propose les deux. On peut mélanger, par exemple tout sur la baie
puis un disque à part pour la sauvegarde.

| Rôle | Disque entier | Contenu |
|---|---|---|
| Médias | `NAS-Medias` | Films, Séries, Musique (Jellyfin) |
| Données (chiffré) | `NAS-Donnees` | Photos (Immich), Vidéos perso, Documents |
| Sauvegarde (chiffré) | `NAS-Sauvegarde` | Copies versionnées chaque nuit + Time Machine du MacBook Air |

NASBox affiche l'état de tout cela et lance les actions ; le travail est fait par les scripts de `~/NAS`,
dont une copie est dans [`nas/`](nas) (`nas/immich/env.exemple` sans le mot de passe de la base) :

```
~/NAS/nas.conf                     rôles des disques, dossiers sauvegardés, rétention
~/NAS/Préparer les disques.command un disque par rôle (formaté après confirmation) ou tout sur un volume, dossiers, partages
~/NAS/Sécuriser le Mac.command     pare-feu, pas d'invités, signature SMB, mises à jour auto
~/NAS/scripts/services.sh          démarre Immich/Jellyfin quand leurs disques sont là
~/NAS/scripts/sauvegarde.sh        copie nocturne (rsync --link-dest), 14 j / 8 sem / 12 mois
~/NAS/scripts/sante.sh             SMART, température, espace, disques absents → notification
~/NAS/scripts/installer.sh         installe les LaunchAgents com.tmzvqs.nas.*
~/NAS/immich/                      docker-compose d'Immich (OrbStack)
```

Dépendances : `brew install --cask jellyfin orbstack` et `brew install smartmontools rsync`.

## Compilation

```bash
./install.sh            # compile, signe et installe dans /Applications
Tests/run-unit.sh       # tests unitaires
swift tools/make-icon.swift   # régénère l'icône
```

macOS 15 ou plus récent.
