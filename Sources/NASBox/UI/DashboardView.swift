import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            HeroCard()
            if let version = model.updateAvailable { UpdateCard(version: version) }
            if let status = model.status {
                Text("Stockage").font(.title3.bold()).padding(.top, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: max(1, min(3, status.roleDisks.count))), spacing: 16) {
                    ForEach(status.roleDisks) { DiskTile(disk: $0) }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16)], alignment: .leading, spacing: 16) {
                    ServicesCard(status: status)
                    BackupCard(status: status)
                    SecurityCard(status: status)
                    QuickActionsCard(status: status)
                }
            } else if model.connectionError == nil {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
    }
}

private struct HeroCard: View {
    @EnvironmentObject var model: AppModel

    var title: String {
        if let e = model.connectionError, model.mode == .client { return "Mac mini injoignable" + (e.isEmpty ? "" : "") }
        switch model.health {
        case .good: return "Tout fonctionne"
        case .warning: return model.status!.issues.count == 1 ? "1 point à vérifier" : "\(model.status!.issues.count) points à vérifier"
        case .critical: return "Un disque a un problème"
        case .waiting: return "En attente de la baie"
        case .unknown: return "Connexion…"
        }
    }

    var tint: Color { model.connectionError != nil && model.mode == .client ? .gray : model.health.color }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: model.connectionError != nil && model.mode == .client ? "wifi.exclamationmark" : model.health.symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                if model.mode == .client, let e = model.connectionError {
                    Text(e).foregroundStyle(.white.opacity(0.9))
                } else if model.health == .waiting {
                    Text("Tout est prêt : Jellyfin, Immich, sauvegardes et sécurité attendent les disques. Branchez la baie, puis lancez la préparation.")
                        .foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                    if model.mode == .server {
                        Button { model.runInTerminal("Préparer les disques.command") } label: {
                            Label("Préparer les disques…", systemImage: "externaldrive.badge.plus")
                        }
                        .buttonStyle(GlassButtonStyle()).padding(.top, 6)
                    }
                } else if let issues = model.status?.issues, !issues.isEmpty {
                    ForEach(issues.prefix(4), id: \.self) { issue in
                        Label(issue, systemImage: "circle.fill").labelStyle(BulletLabel()).foregroundStyle(.white.opacity(0.92))
                    }
                } else {
                    Text("Disques, services, sauvegarde et sécurité sont au vert.").foregroundStyle(.white.opacity(0.9))
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Label(model.serverName, systemImage: "macmini.fill").font(.headline).foregroundStyle(.white)
                if let s = model.status {
                    Text("Mis à jour \(s.date.relative)").font(.caption).foregroundStyle(.white.opacity(0.8))
                }
                Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).foregroundStyle(.white).padding(.top, 4).help("Actualiser")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: tint.opacity(0.35), radius: 16, y: 6)
        }
    }
}

private struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.font(.system(size: 5))
            configuration.title
        }
    }
}

struct DiskTile: View {
    let disk: NASStatus.Disk

    var body: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(disk.title).font(.headline)
                    Text(disk.name).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let smart = disk.smart, disk.mounted {
                    Pill(text: smart == .passed ? "Santé OK" : smart == .failed ? "DÉFAILLANCE" : "SMART ?",
                         color: smart == .passed ? .green : smart == .failed ? .red : .secondary)
                }
            }
            if disk.mounted {
                HStack(spacing: 16) {
                    RingGauge(fraction: disk.usedFraction).frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(disk.free.bytes).font(.system(.title3, design: .rounded).weight(.semibold))
                        Text("libres sur \(disk.total.bytes)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "externaldrive.badge.xmark").font(.system(size: 30)).foregroundStyle(.tertiary)
                    Text("Pas branché").foregroundStyle(.secondary)
                }
                .frame(height: 72)
            }
            Spacer(minLength: 0)
            Text(disk.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .frame(minHeight: 200)
    }
}

private struct ServicesCard: View {
    @EnvironmentObject var model: AppModel
    let status: NASStatus

    var body: some View {
        Card {
            CardTitle(title: "Services", symbol: "server.rack", tint: .indigo)
            ServiceRow(name: "Jellyfin", detail: "Films, séries, musique", on: status.jellyfinUp) {
                NSWorkspace.shared.open(model.jellyfinPublicURL)
            }
            Divider()
            ServiceRow(name: "Immich", detail: "Photos et vidéos perso", on: status.immichUp) {
                NSWorkspace.shared.open(model.immichPublicURL)
            }
            Divider()
            ServiceRow(name: "Docker", detail: "OrbStack, fait tourner Immich", on: status.dockerUp, open: nil)
        }
    }
}

struct ServiceRow: View {
    let name: String
    let detail: String
    let on: Bool
    let open: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(on: on)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let open, on {
                Button("Ouvrir", action: open).buttonStyle(.bordered).controlSize(.small)
            } else if !on {
                Text("Arrêté").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BackupCard: View {
    @EnvironmentObject var model: AppModel
    let status: NASStatus

    var body: some View {
        Card {
            CardTitle(title: "Sauvegarde", symbol: "clock.arrow.circlepath", tint: status.backupOK ? .teal : .orange)
            if let b = status.backup {
                Text(b.ok ? "Réussie \(b.date.relative)" : "Échec \(b.date.relative)")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(b.ok ? Color.primary : Color.red)
                Text(b.message).font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Pas encore de sauvegarde").font(.system(.title3, design: .rounded).weight(.semibold))
                Text("Chaque nuit à 3 h, dès que les disques sont branchés.").font(.callout).foregroundStyle(.secondary)
            }
            ActionButton(action: .backupNow).disabled(!status.agentsInstalled)
        }
    }
}

private struct SecurityCard: View {
    let status: NASStatus

    var body: some View {
        Card {
            CardTitle(title: "Sécurité", symbol: "lock.shield.fill", tint: status.secure ? .green : .orange)
            CheckRow(ok: status.fileVaultOn, text: "Disque interne chiffré (FileVault)")
            CheckRow(ok: status.firewallOn, text: "Pare-feu activé")
            CheckRow(ok: status.smbGuestOff && !status.shares.contains(where: \.guest), text: "Aucun accès invité")
            CheckRow(ok: status.serverMode, text: "Toujours allumé, redémarre après coupure")
        }
    }
}

private struct QuickActionsCard: View {
    @EnvironmentObject var model: AppModel
    let status: NASStatus

    var body: some View {
        Card {
            CardTitle(title: "Actions", symbol: "bolt.fill", tint: .purple)
            if status.paused {
                Text("Les services sont en pause : les disques peuvent être éjectés.").font(.callout).foregroundStyle(.orange)
                ActionButton(action: .resumeServices)
            } else {
                ActionButton(action: .pauseServices)
            }
            ActionButton(action: .checkHealth)
            if status.immichUp || status.dockerUp { ActionButton(action: .restartImmich) }
            if !status.jellyfinUp { ActionButton(action: .startJellyfin) }
        }
    }
}

/// A button for a RemoteAction, with a spinner while it runs (locally or on the Mac mini).
struct ActionButton: View {
    @EnvironmentObject var model: AppModel
    let action: RemoteAction
    var prominent = false

    var symbol: String {
        switch action {
        case .backupNow: return "arrow.triangle.2.circlepath"
        case .pauseServices: return "pause.circle"
        case .resumeServices: return "play.circle"
        case .startJellyfin: return "play.tv"
        case .restartImmich: return "arrow.clockwise.circle"
        case .checkHealth: return "stethoscope"
        }
    }

    var body: some View {
        Button { model.perform(action) } label: {
            HStack {
                if model.running.contains(action) { ProgressView().controlSize(.small) } else { Image(systemName: symbol) }
                Text(action.title)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .disabled(model.running.contains(action))
    }
}

/// On a client: the Mac mini runs a newer NASBox, which this Mac can fetch from it.
private struct UpdateCard: View {
    @EnvironmentObject var model: AppModel
    let version: String

    var body: some View {
        Card {
            HStack(spacing: 14) {
                CardTitle(title: "NASBox \(version) est disponible", symbol: "arrow.down.app.fill", tint: .blue)
                if let p = model.updating {
                    ProgressView(value: p).frame(width: 160)
                } else {
                    Button("Mettre à jour") { model.installUpdate() }.buttonStyle(.borderedProminent)
                }
            }
            Text("Le Mac mini a la version \(version), ce Mac la \(Updater.currentVersion). La mise à jour vient du Mac mini par la liaison chiffrée, et elle est installée seulement si elle est signée comme cette app.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
