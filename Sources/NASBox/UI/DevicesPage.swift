import SwiftUI

struct DevicesPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page {
            if let server = model.server {
                ServerDevices(server: server)
            } else if let client = model.client {
                ClientConnection(client: client)
            }
            Card {
                CardTitle(title: "Cette app", symbol: "app.badge.fill", tint: .gray)
                Toggle("Ouvrir NASBox à l'ouverture de session", isOn: Binding(
                    get: { model.appAtLogin }, set: { model.setAppAtLogin($0) }))
                Text("NASBox \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") — mode \(model.mode == .server ? "serveur (Mac mini)" : "client")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            UpdatesCard()
        }
    }
}

private struct ServerDevices: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var server: RemoteServer
    @State private var confirmRevoke = false

    var body: some View {
        PageHeader(title: "Appareils", subtitle: "Les Mac qui gèrent ce NAS à distance avec NASBox.")
        Card {
            CardTitle(title: "Ajouter un Mac", symbol: "laptopcomputer.and.arrow.down", tint: .blue)
            if let code = server.pairingCode, let expires = server.pairingExpires {
                VStack(spacing: 10) {
                    Text("Sur le MacBook Air, ouvrez NASBox, choisissez « \(model.serverName) » et tapez :")
                        .foregroundStyle(.secondary)
                    Text(code)
                        .font(.system(size: 46, weight: .bold, design: .monospaced))
                        .tracking(4)
                        .textSelection(.enabled)
                        .padding(.vertical, 8).padding(.horizontal, 26)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, Int(expires.timeIntervalSince(ctx.date)))
                        Text("Valable encore \(left / 60):\(String(format: "%02d", left % 60))").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Annuler") { server.closePairing() }
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("Installez NASBox sur l'autre Mac (copiez l'app par AirDrop), puis affichez un code ici. Le code ne sert qu'une fois et expire après 3 minutes.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Afficher un code d'appairage") { server.openPairing() }.buttonStyle(.borderedProminent)
            }
        }
        Card {
            CardTitle(title: "Appareils appairés", symbol: "person.2.badge.key.fill", tint: .indigo)
            if server.devices.isEmpty {
                Text("Aucun pour l'instant.").foregroundStyle(.secondary)
            }
            ForEach(server.devices) { d in
                HStack {
                    Image(systemName: "laptopcomputer").font(.title3).foregroundStyle(.secondary)
                    VStack(alignment: .leading) {
                        Text(d.name).font(.callout.weight(.semibold))
                        Text("Appairé \(d.paired.relative)" + (d.lastSeen.map { " · vu \($0.relative)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            if !server.devices.isEmpty {
                Button("Retirer tous les appareils…", role: .destructive) { confirmRevoke = true }
                    .confirmationDialog("Tous les appareils devront être appairés de nouveau.", isPresented: $confirmRevoke) {
                        Button("Retirer tous les appareils", role: .destructive) { server.revokeAll() }
                    }
            }
        }
        Card {
            CardTitle(title: "Connexion", symbol: "antenna.radiowaves.left.and.right", tint: server.listening ? .green : .red)
            HStack { StatusDot(on: server.listening); Text(server.listening ? "À l'écoute sur le port \(Wire.port)" : "Arrêté") }
            if let e = server.error { Text(e).font(.caption).foregroundStyle(.red) }
            Text("Si macOS demande d'accepter les connexions entrantes pour NASBox, cliquez « Autoriser ».")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ClientConnection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var client: RemoteClient
    @State private var host = ""
    @State private var confirmUnpair = false

    var body: some View {
        PageHeader(title: "Connexion", subtitle: "Le Mac mini que ce Mac gère.")
        if let p = client.paired {
            Card {
                CardTitle(title: p.name, symbol: "macmini.fill", tint: model.connectionError == nil ? .green : .orange)
                HStack { StatusDot(on: model.connectionError == nil); Text(model.connectionError ?? "Connecté") }
                Text("Adresse").font(.callout.weight(.semibold))
                HStack {
                    TextField("Mac-mini.local ou nom Tailscale", text: $host)
                        .textFieldStyle(.roundedBorder)
                        .onAppear { host = p.host }
                    Button("Enregistrer") {
                        client.paired?.host = host.trimmingCharacters(in: .whitespaces)
                        Task { await model.refresh() }
                    }
                    .disabled(host == p.host || host.isEmpty)
                }
                Text(client.paired?.tailscaleHost.map { "Hors de la maison, NASBox passe automatiquement par Tailscale (\($0))." }
                     ?? "Hors de la maison, NASBox passera par Tailscale dès qu'il sera connecté sur le Mac mini.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Oublier ce Mac mini…", role: .destructive) { confirmUnpair = true }
                    .confirmationDialog("Il faudra un nouveau code pour le gérer.", isPresented: $confirmUnpair) {
                        Button("Oublier", role: .destructive) { client.unpair(); model.status = nil }
                    }
            }
        }
    }
}

/// First screen on a client: find the Mac mini and type the code it shows.
struct PairingView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var client: RemoteClient
    @State private var selected: RemoteClient.Found?
    @State private var manualHost = ""
    @State private var code = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "externaldrive.connected.to.line.below.fill")
                .font(.system(size: 54)).foregroundStyle(.tint)
            VStack(spacing: 6) {
                Text("Connecter ce Mac au NAS").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Sur le Mac mini : NASBox → Appareils → « Afficher un code d'appairage ».")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("NAS trouvés sur le réseau").font(.headline)
                if client.found.isEmpty {
                    HStack { ProgressView().controlSize(.small); Text("Recherche…").foregroundStyle(.secondary) }
                }
                ForEach(client.found) { f in
                    Button { selected = f; manualHost = "" } label: {
                        HStack {
                            Image(systemName: "macmini.fill").font(.title2)
                            Text(f.name).font(.headline)
                            Spacer()
                            if selected == f { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                        }
                        .padding(12)
                        .background(selected == f ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                DisclosureGroup("Autre adresse (Tailscale…)") {
                    TextField("nom-du-mac-mini ou 100.x.y.z", text: $manualHost)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: manualHost) { _, v in if !v.isEmpty { selected = nil } }
                }
                .font(.callout)
            }
            .frame(width: 420)
            VStack(spacing: 8) {
                TextField("ABCD-2345", text: $code)
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.plain)
                    .padding(.vertical, 10)
                    .frame(width: 280)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
                    .onSubmit(pair)
                if let error { Text(error).foregroundStyle(.red).font(.callout) }
                Button(action: pair) {
                    HStack { if working { ProgressView().controlSize(.small) }; Text("Appairer") }.frame(width: 200)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(working || code.filter(\.isLetter).count + code.filter(\.isNumber).count < 8 || (selected == nil && manualHost.isEmpty))
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if selected == nil { selected = client.found.first } }
        .onChange(of: client.found) { _, list in if selected == nil && manualHost.isEmpty { selected = list.first } }
    }

    private func pair() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await client.pair(endpoint: selected?.endpoint, host: manualHost.isEmpty ? nil : manualHost, code: code)
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// New versions of NASBox: from GitHub, like the other apps; a client can also take the Mac mini's.
private struct UpdatesCard: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(SelfUpdate.automaticKey) private var automatic = true
    @State private var skipped = SelfUpdate.skippedVersion

    var body: some View {
        Card {
            CardTitle(title: "Mises à jour", symbol: "arrow.down.app.fill", tint: .blue)
            Toggle(SelfUpdate.automaticTitle, isOn: $automatic)
            Text("Au lancement, une fois par jour au plus, NASBox regarde s'il existe une nouvelle version sur GitHub et la propose avant de l'installer. Elle n'est installée que si elle est signée comme celle-ci."
                 + (model.mode == .client ? " Ce Mac peut aussi prendre la version du Mac mini, depuis le tableau de bord." : ""))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(SelfUpdate.menuTitle) { SelfUpdate.checkNow() }
                if let skipped {
                    Text("Version ignorée : \(skipped)").font(.caption).foregroundStyle(.secondary)
                    Button("Ne plus l'ignorer") {
                        SelfUpdate.skippedVersion = nil
                        self.skipped = nil
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .onAppear { skipped = SelfUpdate.skippedVersion }
    }
}
