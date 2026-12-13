import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case dashboard, media, photos, transfer, disks, backup, services, files, security, devices
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Tableau de bord"
        case .media: return "Films et séries"
        case .photos: return "Photos"
        case .transfer: return "Transferts"
        case .disks: return "Disques"
        case .backup: return "Sauvegardes"
        case .services: return "Services"
        case .files: return "Fichiers et accès"
        case .security: return "Sécurité"
        case .devices: return "Appareils"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .media: return "play.rectangle.fill"
        case .photos: return "photo.on.rectangle.angled"
        case .transfer: return "arrow.up.arrow.down.circle.fill"
        case .disks: return "externaldrive.fill"
        case .backup: return "clock.arrow.circlepath"
        case .services: return "server.rack"
        case .files: return "folder.fill"
        case .security: return "lock.shield.fill"
        case .devices: return "laptopcomputer.and.iphone"
        }
    }

    var tint: Color {
        switch self {
        case .dashboard: return .blue
        case .media: return .purple
        case .photos: return .orange
        case .transfer: return .blue
        case .disks: return .gray
        case .backup: return .teal
        case .services: return .indigo
        case .files: return .cyan
        case .security: return .green
        case .devices: return .pink
        }
    }

    static let groups: [(String, [Pane])] = [
        ("", [.dashboard]),
        ("Regarder", [.media, .photos]),
        ("Fichiers", [.transfer]),
        ("NAS", [.disks, .backup, .services, .files, .security]),
        ("Réglages", [.devices]),
    ]
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    // `--pane media` opens a given page at launch (handy for screenshots and tests).
    @State private var pane: Pane? = {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--pane"), i + 1 < args.count { return Pane(rawValue: args[i + 1]) }
        return .dashboard
    }()

    var body: some View {
        Group {
            if let client = model.client, client.paired == nil, !Demo.on {
                PairingView(client: client)
            } else {
                NavigationSplitView {
                    Sidebar(selection: $pane)
                        .navigationSplitViewColumnWidth(min: 210, ideal: 230)
                } detail: {
                    detail
                }
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .overlay(alignment: .bottom) { Toast() }
    }

    @ViewBuilder private var detail: some View {
        switch pane ?? .dashboard {
        case .dashboard: DashboardView()
        case .media: MediaPage()
        case .photos: PhotosPage()
        case .transfer: TransferPage(transfers: model.transfers)
        case .disks: DisksPage()
        case .backup: BackupPage()
        case .services: ServicesPage()
        case .files: FilesPage()
        case .security: SecurityPage()
        case .devices: DevicesPage()
        }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: Pane?

    var body: some View {
        List(selection: $selection) {
            ServerHeader()
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 10, trailing: 4))
                .selectionDisabled()
            ForEach(Pane.groups, id: \.0) { group, panes in
                Section(group) {
                    ForEach(panes) { p in
                        Label {
                            Text(p.title)
                        } icon: {
                            Image(systemName: p.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(p.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .tag(p)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct ServerHeader: View {
    @EnvironmentObject var model: AppModel

    var label: String {
        if model.mode == .client && model.connectionError != nil { return "Injoignable" }
        switch model.health {
        case .good: return "Tout va bien"
        case .warning: return "À vérifier"
        case .critical: return "Problème disque"
        case .waiting: return "En attente des disques"
        case .unknown: return "Connexion…"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "macmini.fill")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.serverName).font(.headline).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(model.mode == .client && model.connectionError != nil ? .gray : model.health.color).frame(width: 7, height: 7)
                    Text(label).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct Toast: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let text = model.toast {
            Text(text)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { model.toast = nil }
                .task(id: text) {
                    try? await Task.sleep(for: .seconds(4))
                    if model.toast == text { withAnimation { model.toast = nil } }
                }
        }
    }
}
