import SwiftUI

// MARK: - Disques

struct DisksPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            PageHeader(title: "Disques", subtitle: "Un rôle par disque, ou les trois dans des dossiers d'un même volume (réglage dans nas.conf).")
            if let status = model.status {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 16) {
                    ForEach(status.roleDisks) { DiskTile(disk: $0) }
                }
                if status.mountedRoles < status.roleDisks.count {
                    Card {
                        CardTitle(title: "Préparer la baie", symbol: "externaldrive.badge.plus", tint: .blue)
                        Text("Branchez la baie, puis lancez la préparation. Au choix : un disque par rôle (chaque disque est effacé après confirmation — tapez EFFACER diskN — puis formaté en APFS, chiffré pour Données et Sauvegarde), ou tout dans des dossiers d'un volume déjà branché, sans rien effacer. Elle crée ensuite les dossiers et les partages.")
                            .font(.callout).foregroundStyle(.secondary)
                        if model.mode == .server {
                            Button("Préparer les disques…") { model.runInTerminal("Préparer les disques.command") }
                                .buttonStyle(.borderedProminent)
                        } else {
                            ServerOnlyNote()
                        }
                    }
                }
                if status.backupOnDataDisk {
                    Card {
                        CardTitle(title: "Sauvegarde sur le même disque", symbol: "exclamationmark.triangle.fill", tint: .orange)
                        Text("Les copies de chaque nuit protègent d'une suppression ou d'une erreur, mais pas d'une panne : si ce disque lâche, les données et leurs copies partent ensemble. Avec un disque de plus, mettez SAUVEGARDE=\"/Volumes/NAS-Sauvegarde\" dans nas.conf et relancez la préparation.")
                            .font(.callout).foregroundStyle(.secondary)
                        if model.mode == .server {
                            Button("Réglages (nas.conf)") { NSWorkspace.shared.open(NASConfig.dir.appendingPathComponent("nas.conf")) }
                        }
                    }
                }
                let others = status.disks.filter { $0.role == nil }
                if !others.isEmpty {
                    Text("Autres volumes").font(.title3.bold()).padding(.top, 6)
                    ForEach(others) { d in
                        Card(padding: 14) {
                            HStack {
                                Image(systemName: d.isInternal ? "internaldrive" : "externaldrive").font(.title2).foregroundStyle(.secondary)
                                VStack(alignment: .leading) {
                                    Text(d.isInternal ? "Disque interne" : d.name).font(.headline)
                                    Text("\(d.free.bytes) libres sur \(d.total.bytes)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                ProgressView(value: d.usedFraction).frame(width: 160)
                            }
                        }
                    }
                }
                Card {
                    CardTitle(title: "Bon à savoir", symbol: "lightbulb.fill", tint: .yellow)
                    Text("Médias (films, séries, musique) est remplaçable. Données (photos, vidéos perso, documents) est copié chaque nuit sur Sauvegarde. Pour une protection complète, gardez aussi une copie des photos hors de la maison : un disque chez un proche ou un stockage en ligne.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Sauvegardes

struct BackupPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            PageHeader(title: "Sauvegardes", subtitle: "Chaque nuit à 3 h, copie versionnée sur le disque Sauvegarde.")
            if let status = model.status {
                Card {
                    HStack(spacing: 16) {
                        Image(systemName: status.backupOK ? "checkmark.circle.fill" : status.backup == nil ? "clock" : "xmark.octagon.fill")
                            .font(.system(size: 38)).foregroundStyle(status.backupOK ? .green : status.backup == nil ? .secondary : .red)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(status.backup.map { ($0.ok ? "Dernière sauvegarde " : "Échec ") + $0.date.relative } ?? "Aucune sauvegarde pour l'instant")
                                .font(.title3.bold())
                            Text(status.backup?.message ?? "La première aura lieu la nuit suivant le branchement des disques.")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        ActionButton(action: .backupNow).frame(width: 230).disabled(!status.agentsInstalled)
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    Card {
                        CardTitle(title: "Ce qui est copié", symbol: "doc.on.doc.fill", tint: .blue)
                        ForEach(["Photos (photothèque Immich et archives)", "Vidéos perso", "Documents", "Musique"], id: \.self) {
                            Label($0, systemImage: "checkmark").font(.callout)
                        }
                    }
                    Card {
                        CardTitle(title: "Combien de temps", symbol: "calendar", tint: .teal)
                        Label("Une copie par jour pendant 14 jours", systemImage: "1.circle").font(.callout)
                        Label("Une par semaine pendant 8 semaines", systemImage: "7.circle").font(.callout)
                        Label("Une par mois pendant 12 mois", systemImage: "30.circle").font(.callout)
                        Text("Chaque copie est complète mais ne prend que la place des fichiers modifiés.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if model.mode == .server {
                    HStack {
                        Button("Ouvrir les copies") {
                            if let d = status.disk("SAUVEGARDE") { NSWorkspace.shared.open(URL(fileURLWithPath: d.path).appendingPathComponent("Copies")) }
                        }
                        .disabled(status.disk("SAUVEGARDE")?.mounted != true)
                        Button("Journal") { NSWorkspace.shared.open(NASConfig.dir.appendingPathComponent("logs/sauvegarde.log")) }
                        Button("Réglages (nas.conf)") { NSWorkspace.shared.open(NASConfig.dir.appendingPathComponent("nas.conf")) }
                    }
                }
                Card {
                    CardTitle(title: "Time Machine du MacBook Air", symbol: "clock.badge.checkmark.fill", tint: .green)
                    Text("Sur le Mac mini : Réglages → Général → Partage → Partage de fichiers (i) → « TimeMachine » → cochez « Partager en tant que destination Time Machine ». Puis sur le MacBook Air : Réglages → Time Machine → Ajouter un disque de sauvegarde → TimeMachine.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        if model.mode == .server {
                            Button("Réglages de partage…") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")!)
                            }
                        } else {
                            Button("Réglages Time Machine…") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Sécurité

struct SecurityPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            PageHeader(title: "Sécurité", subtitle: "Rien n'est ouvert sur Internet ; tout est chiffré là où ça compte.")
            if let s = model.status {
                Card {
                    CardTitle(title: "État", symbol: "lock.shield.fill", tint: s.secure ? .green : .orange)
                    CheckRow(ok: s.fileVaultOn, text: "FileVault : le disque interne (réglages, base Immich, clés) est chiffré")
                    CheckRow(ok: s.firewallOn, text: "Pare-feu macOS activé, en mode furtif")
                    CheckRow(ok: s.smbGuestOff && !s.shares.contains(where: \.guest), text: "Partages réservés aux comptes de ce Mac, pas d'invités")
                    CheckRow(ok: true, text: "Disques Données et Sauvegarde chiffrés (APFS) dès leur préparation")
                    CheckRow(ok: true, text: "NASBox : appareils appairés par code, échanges chiffrés (ChaCha20-Poly1305)")
                    CheckRow(ok: s.serverMode, text: "Pas de mise en veille, redémarrage après coupure de courant")
                    if model.mode == .server {
                        HStack {
                            Button("Sécuriser le Mac…") { model.runInTerminal("Sécuriser le Mac.command") }
                                .buttonStyle(.borderedProminent)
                            if !s.serverMode { Button("Activer le mode serveur") { model.applyServerMode() } }
                            if !s.agentsInstalled { Button("Installer les tâches automatiques") { model.installAgents() } }
                        }
                    } else if !s.secure {
                        ServerOnlyNote()
                    }
                }
                Card {
                    CardTitle(title: "Coupure de courant et FileVault", symbol: "bolt.slash.fill", tint: .orange)
                    Text("Comme le disque interne est chiffré, le Mac mini redémarre sur l'écran de mot de passe après une coupure. Rien ne tourne avant que la session soit ouverte : tapez le mot de passe sur place, ou depuis le MacBook Air avec Partage d'écran (Finder → Réseau → Mac mini → Partager l'écran).")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Pour un redémarrage prévu (mise à jour) sans être devant : dans le Terminal du Mac mini, « sudo fdesetup authrestart ». Le Mac garde une seule fois la clé de déverrouillage, redémarre et passe l'écran FileVault tout seul.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Card {
                    CardTitle(title: "Bonnes pratiques", symbol: "hand.raised.fill", tint: .blue)
                    Label("Un mot de passe différent pour Jellyfin, Immich et la session macOS", systemImage: "key").font(.callout)
                    Label("Hors de chez vous : Tailscale (VPN privé), jamais de port ouvert sur la box", systemImage: "network.badge.shield.half.filled").font(.callout)
                    Label("Des comptes non administrateurs dans Jellyfin pour le reste de la maison", systemImage: "person.2").font(.callout)
                }
            }
        }
    }
}

// MARK: - Fichiers et accès

struct FilesPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            PageHeader(title: "Fichiers et accès",
                       subtitle: model.mode == .server ? "Ce que les autres appareils voient de ce Mac." : "Ouvrez les dossiers du Mac mini dans le Finder.")
            if let status = model.status {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 16) {
                    ForEach(status.shares) { share in
                        Card {
                            HStack {
                                Image(systemName: share.name == "TimeMachine" ? "clock.arrow.circlepath" : "folder.fill")
                                    .font(.system(size: 26)).foregroundStyle(.blue.gradient)
                                Spacer()
                                if share.guest { Pill(text: "Invité", color: .orange) }
                            }
                            Text(share.name).font(.headline)
                            Text(model.mode == .server ? share.path : model.shareURL(share.name).absoluteString)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Button(model.mode == .server ? "Ouvrir" : "Se connecter") { model.open(share: share) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                if status.shares.isEmpty {
                    Text("Aucun partage : ils sont créés par la préparation des disques.").foregroundStyle(.secondary)
                }
            }
            Card {
                CardTitle(title: "Adresses", symbol: "link", tint: .indigo)
                AddressRow(title: "Films, séries, musique (Jellyfin)", value: model.jellyfinPublicURL.absoluteString)
                AddressRow(title: "Photos (Immich)", value: model.immichPublicURL.absoluteString)
                AddressRow(title: "Fichiers (Finder → ⌘K)", value: "smb://\(model.host)")
            }
            Card {
                CardTitle(title: "Hors de la maison", symbol: "globe.europe.africa.fill", tint: .teal)
                Text("Tailscale relie vos appareils entre eux par un tunnel chiffré, où que vous soyez, sans rien ouvrir sur la box. Installez-le sur le MacBook Air et le téléphone avec le même compte que sur le Mac mini.")
                    .font(.callout).foregroundStyle(.secondary)
                if let ts = model.status?.tailscaleHost {
                    AddressRow(title: "Films et séries, en déplacement", value: "http://\(ts):\(Jellyfin.port)")
                    AddressRow(title: "Photos, en déplacement", value: "http://\(ts):\(Immich.port)")
                    Text("NASBox sur le MacBook Air bascule tout seul sur Tailscale hors de la maison.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("Tailscale n'est pas connecté sur le Mac mini.", systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
                }
            }
        }
    }
}

struct AddressRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(value).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless).help("Copier")
            if value.hasPrefix("http") {
                Button { NSWorkspace.shared.open(URL(string: value)!) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.borderless).help("Ouvrir")
            }
        }
    }
}

// MARK: - Services

struct ServicesPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            PageHeader(title: "Services", subtitle: "Ils démarrent seuls quand leurs disques sont branchés.")
            if let s = model.status {
                Card {
                    HStack { CardTitle(title: "Jellyfin", symbol: "play.tv.fill", tint: .purple); StatusDot(on: s.jellyfinUp) }
                    Text("Films, séries et musique, dans le navigateur, la médiathèque de NASBox ou les apps Jellyfin, Swiftfin et Infuse.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let medias = s.disk("MEDIAS"), let donnees = s.disk("DONNEES") {
                        Text("Médiathèques à créer dans Jellyfin (Tableau de bord → Médiathèques) :").font(.callout.weight(.semibold))
                        ForEach([("Films", "\(medias.path)/Films"), ("Séries", "\(medias.path)/Séries"),
                                 ("Musique", "\(medias.path)/Musique"), ("Vidéos perso", "\(donnees.path)/Vidéos perso")], id: \.0) { kind, path in
                            HStack { Text(kind).frame(width: 110, alignment: .leading); Text(path).font(.callout.monospaced()).textSelection(.enabled) }
                                .font(.callout)
                        }
                    }
                    Text("Transcodage : Tableau de bord → Lecture → « Apple VideoToolbox ». Noms : « Titre (Année)/Titre (Année).mkv » et « Série/Saison 01/Série S01E01.mkv ».")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Ouvrir Jellyfin") { NSWorkspace.shared.open(model.jellyfinPublicURL) }.disabled(!s.jellyfinUp)
                        if !s.jellyfinUp { ActionButton(action: .startJellyfin).frame(width: 200) }
                    }
                    if model.mode == .server {
                        Divider()
                        Text("Apparence du site Jellyfin").font(.callout.weight(.semibold))
                        Text("Le thème NASBox (sombre, police Apple, affiches arrondies) s'applique au navigateur et aux apps Jellyfin. Jellyfin redémarre quelques secondes. Pensez aussi à Réglages → Affichage → « Arrière-plans » dans Jellyfin.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Appliquer le thème NASBox") { model.jellyfinTheme(install: true) }
                            Button("Revenir à l'apparence d'origine") { model.jellyfinTheme(install: false) }
                        }
                    }
                }
                Card {
                    HStack { CardTitle(title: "Immich", symbol: "photo.stack.fill", tint: .orange); StatusDot(on: s.immichUp) }
                    Text("Vos photos et vidéos, sauvegardées automatiquement depuis le téléphone, avec reconnaissance des visages et recherche (« plage », « chien »…).")
                        .font(.callout).foregroundStyle(.secondary)
                    Label("Le premier compte créé est l'administrateur.", systemImage: "1.circle").font(.callout)
                    Label("App Immich sur le téléphone, serveur \(model.immichPublicURL.absoluteString), puis « Sauvegarde ».", systemImage: "2.circle").font(.callout)
                    Label("Photos existantes : copiez-les dans Données/Photos/Archives, puis Administration → Bibliothèques externes → /mnt/archives.", systemImage: "3.circle").font(.callout)
                    HStack {
                        Button("Ouvrir Immich") { NSWorkspace.shared.open(model.immichPublicURL) }.disabled(!s.immichUp)
                        ActionButton(action: .restartImmich).frame(width: 200).disabled(!s.dockerUp)
                    }
                }
            }
        }
    }
}
