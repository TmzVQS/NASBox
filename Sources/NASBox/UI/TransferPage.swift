import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Browse Médias and Données, send files and folders to them, fetch files back.
struct TransferPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var transfers: Transfers
    // `--folder MEDIAS/Films` opens a folder at launch (screenshots).
    @State private var root = Self.start.first ?? FileArea.roots[0].key
    @State private var folder: [String] = Array(Self.start.dropFirst())

    private static var start: [String] {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--folder"), i + 1 < args.count else { return [] }
        return args[i + 1].split(separator: "/").map(String.init)
    }
    @State private var entries: [RemoteEntry] = []
    @State private var loading = false
    @State private var error: String?
    @State private var dropTargeted = false
    @State private var newFolder = ""
    @State private var askingFolder = false
    @State private var selection: RemoteEntry.ID?

    private var path: String { ([root] + folder).joined(separator: "/") }

    var body: some View {
        Page {
            PageHeader(title: "Transferts",
                       subtitle: model.mode == .server
                           ? "Rangez des fichiers dans les dossiers du NAS."
                           : "Envoyez et récupérez des fichiers par le Wi-Fi, chiffrés de bout en bout.")
            browser
            if !transfers.items.isEmpty { queue }
            Card {
                CardTitle(title: "Comment ça marche", symbol: "lock.fill", tint: .green)
                Text(model.mode == .server
                     ? "Sur le Mac mini, les fichiers sont copiés directement. Depuis le MacBook Air, ils passent par la liaison chiffrée de NASBox."
                     : "Les fichiers passent par la liaison de NASBox avec le Mac mini, chiffrée avec la clé reçue à l'appairage (ChaCha20-Poly1305) : à la maison par le Wi-Fi, en déplacement par Tailscale. Rien ne passe par Internet ni par un service extérieur.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .task(id: path) { await reload() }
        .onChange(of: transfers.landed) { Task { await reload() } }
        .alert("Nouveau dossier", isPresented: $askingFolder) {
            TextField("Nom", text: $newFolder)
            Button("Créer") { createFolder() }
            Button("Annuler", role: .cancel) {}
        }
    }

    // MARK: Browser

    private var browser: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                toolbar.padding(14)
                Divider()
                ZStack {
                    list
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                            .overlay(Label("Déposer pour envoyer dans « \(folder.last ?? title(root)) »", systemImage: "arrow.up.doc.fill")
                                .font(.headline))
                            .padding(10)
                    }
                }
                .frame(minHeight: 340)
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    receive(providers)
                    return true
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $root) {
                ForEach(FileArea.roots, id: \.key) { r in Label(r.title, systemImage: r.symbol).tag(r.key) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .onChange(of: root) { folder = [] }
            Button { folder.removeLast() } label: { Image(systemName: "chevron.left") }
                .disabled(folder.isEmpty)
            breadcrumb
            Spacer()
            Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                .help("Actualiser")
            Button { newFolder = ""; askingFolder = true } label: { Image(systemName: "folder.badge.plus") }
                .help("Nouveau dossier")
            Button { pickFiles() } label: { Label("Envoyer…", systemImage: "arrow.up.circle.fill") }
                .buttonStyle(.borderedProminent)
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            Button(title(root)) { folder = [] }.buttonStyle(.link)
            ForEach(Array(folder.enumerated()), id: \.offset) { i, name in
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                Button(name) { folder = Array(folder.prefix(i + 1)) }.buttonStyle(.link).lineLimit(1)
            }
        }
        .font(.callout)
    }

    @ViewBuilder private var list: some View {
        if let error {
            ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
        } else if entries.isEmpty && !loading {
            ContentUnavailableView("Dossier vide", systemImage: "folder",
                                   description: Text("Glissez des fichiers ou des dossiers ici pour les envoyer."))
        } else {
            Table(entries, selection: $selection) {
                TableColumn("Nom") { e in
                    Label(e.name, systemImage: e.isPackage == true ? "app.dashed" : e.isDirectory ? "folder.fill" : icon(e.name))
                        .foregroundStyle(e.isDirectory && e.isPackage != true ? Color.accentColor : .primary)
                }
                TableColumn("Taille") { e in Text(e.isDirectory ? (e.isPackage == true ? "App" : "—") : e.size.bytes).foregroundStyle(.secondary) }
                    .width(90)
                TableColumn("Modifié") { e in Text(e.modified?.formatted(date: .abbreviated, time: .shortened) ?? "").foregroundStyle(.secondary) }
                    .width(150)
            }
            .contextMenu(forSelectionType: RemoteEntry.ID.self) { ids in
                if let e = entry(ids.first) {
                    Button(model.mode == .server ? "Copier dans Téléchargements"
                           : e.isDirectory && e.isPackage != true ? "Télécharger le dossier" : "Télécharger") { fetch(e) }
                }
                if let e = entry(ids.first), model.mode == .server {
                    Button("Afficher dans le Finder") { reveal(e) }
                }
            } primaryAction: { ids in
                guard let e = entry(ids.first) else { return }
                if e.isDirectory && e.isPackage != true { folder.append(e.name) } else { fetch(e) }
            }
            .scrollContentBackground(.hidden)
            .opacity(loading ? 0.5 : 1)
        }
    }

    // MARK: Queue

    private var queue: some View {
        Card {
            HStack {
                CardTitle(title: "File d'attente", symbol: "arrow.up.arrow.down", tint: .blue)
                if transfers.active {
                    Button("Tout annuler", role: .destructive) { transfers.cancelAll() }
                } else {
                    Button("Effacer la liste") { transfers.clearFinished() }
                }
            }
            ForEach(transfers.items.suffix(12).reversed()) { item in
                HStack(spacing: 12) {
                    Image(systemName: item.upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.title3).foregroundStyle(item.upload ? Color.blue : Color.green)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        switch item.state {
                        case .waiting: Text(item.package ? "En attente · sera zippé avant l'envoi" : "En attente · \(item.total.bytes)").font(.caption).foregroundStyle(.secondary)
                        case .running:
                            ProgressView(value: item.fraction)
                            Text("\(item.done.bytes) sur \(item.total.bytes)" + (item.speed.map { " · \($0.bytes)/s" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        case .done(let name):
                            Text(item.upload ? "Envoyé" + (name == (item.name as NSString).lastPathComponent ? "" : " sous « \(name) »")
                                             : "Dans Téléchargements")
                                .font(.caption).foregroundStyle(.green)
                        case .failed(let message): Text(message).font(.caption).foregroundStyle(.red)
                        }
                    }
                    Spacer()
                    if case .done = item.state, !item.upload {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.local]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).help("Afficher dans le Finder")
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            entries = try await transfers.list(path)
            error = nil
        } catch {
            entries = []
            self.error = error.localizedDescription
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Envoyer"
        panel.message = "Choisissez les fichiers ou dossiers à envoyer dans « \(folder.last ?? title(root)) »"
        if panel.runModal() == .OK { transfers.upload(panel.urls, into: path) }
    }

    private func receive(_ providers: [NSItemProvider]) {
        let target = path
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in transfers.upload([url], into: target) }
            }
        }
    }

    private func createFolder() {
        let name = newFolder.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty else { return }
        Task {
            do {
                try await transfers.makeFolder(path + "/" + name)
                folder.append(name)
            } catch {
                model.toast = error.localizedDescription
            }
        }
    }

    private func fetch(_ e: RemoteEntry) { transfers.download(path + "/" + e.name, name: e.name, size: e.size) }

    private func reveal(_ e: RemoteEntry) {
        if let (url, _) = try? FileArea.resolve(path + "/" + e.name, config: NASConfig.load()) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func entry(_ id: RemoteEntry.ID?) -> RemoteEntry? { entries.first { $0.id == id } }
    private func title(_ key: String) -> String { FileArea.roots.first { $0.key == key }?.title ?? key }

    private func icon(_ name: String) -> String {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .pdf) || type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}
