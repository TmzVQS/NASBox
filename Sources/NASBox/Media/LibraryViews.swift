import SwiftUI

/// What the player window opens.
struct PlayRequest: Codable, Hashable {
    let item: JellyfinItem
    let resume: Bool
}

enum MediaRoute: Hashable {
    case library(JellyfinItem)
    case item(JellyfinItem)
}

extension View {
    /// The dark, cinema-like look of the media screens.
    func mediaStyle() -> some View {
        environment(\.colorScheme, .dark)
            .background(Color(red: 0.06, green: 0.06, blue: 0.08))
            .toolbarBackground(Color(red: 0.06, green: 0.06, blue: 0.08), for: .windowToolbar)
            .toolbarColorScheme(.dark, for: .windowToolbar)
    }
}

struct MediaPage: View {
    @EnvironmentObject var model: AppModel
    @State private var path: [MediaRoute] = []

    var body: some View {
        Group {
            if let session = model.jellyfin {
                NavigationStack(path: $path) {
                    MediaHome(api: JellyfinAPI(session: session))
                        .mediaStyle()
                        .navigationDestination(for: MediaRoute.self) { route in
                            switch route {
                            case .library(let lib): LibraryGrid(api: JellyfinAPI(session: session), library: lib).mediaStyle()
                            case .item(let item): ItemDetail(api: JellyfinAPI(session: session), item: item).mediaStyle()
                            }
                        }
                }
            } else {
                JellyfinSignIn()
            }
        }
        .mediaStyle()
        .task { await openFromArguments() }
    }

    @Environment(\.openWindow) private var openWindow

    /// `--item <id>` shows an item's page and `--play <id>` plays it at launch (for tests and screenshots).
    private static var argumentsHandled = false

    private func openFromArguments() async {
        guard !Self.argumentsHandled else { return }
        Self.argumentsHandled = true
        let args = CommandLine.arguments
        guard let session = model.jellyfin else { return }
        let api = JellyfinAPI(session: session)
        for (flag, play) in [("--item", false), ("--play", true)] {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count,
                  let item = try? await api.item(args[i + 1]) else { continue }
            if play { openWindow(value: PlayRequest(item: item, resume: false)) } else { path = [.item(item)] }
        }
    }
}

// MARK: - Connexion

private struct JellyfinSignIn: View {
    @EnvironmentObject var model: AppModel
    @State private var user = ""
    @State private var password = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "play.rectangle.on.rectangle.fill").font(.system(size: 52))
                .foregroundStyle(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text("Médiathèque").font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Connectez-vous avec votre compte Jellyfin pour parcourir et regarder vos films et séries ici.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 380)
            VStack(spacing: 10) {
                TextField("Nom d'utilisateur", text: $user).textFieldStyle(.roundedBorder)
                SecureField("Mot de passe", text: $password).textFieldStyle(.roundedBorder).onSubmit(signIn)
            }
            .frame(width: 280)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            Button(action: signIn) {
                HStack { if working { ProgressView().controlSize(.small) }; Text("Se connecter") }.frame(width: 180)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(user.isEmpty || working)
            Button("Pas encore de compte ? Créez-le dans Jellyfin") { NSWorkspace.shared.open(model.jellyfinPublicURL) }
                .buttonStyle(.link).font(.callout)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func signIn() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                model.jellyfin = try await JellyfinAPI.signIn(baseURL: model.jellyfinURL, user: user, password: password)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Accueil

private struct MediaHome: View {
    @EnvironmentObject var model: AppModel
    let api: JellyfinAPI
    @State private var resume: [JellyfinItem] = []
    @State private var latest: [JellyfinItem] = []
    @State private var libraries: [JellyfinItem] = []
    @State private var perLibrary: [String: [JellyfinItem]] = [:]
    @State private var error: String?
    @State private var search = ""
    @State private var results: [JellyfinItem] = []

    var featured: JellyfinItem? { latest.first { $0.BackdropImageTags?.isEmpty == false } ?? latest.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if !search.isEmpty {
                    Shelf(title: "Résultats pour « \(search) »") {
                        PosterGrid(api: api, items: results)
                    }
                } else {
                    if let featured { FeaturedBanner(api: api, item: featured) }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(.horizontal, 28)
                    }
                    if !resume.isEmpty {
                        Shelf(title: "Reprendre") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 16) { ForEach(resume) { WideCard(api: api, item: $0) } }.padding(.horizontal, 28)
                            }
                        }
                    }
                    ForEach(libraries.filter { ["movies", "tvshows", "homevideos"].contains($0.CollectionType ?? "") }) { lib in
                        if let items = perLibrary[lib.Id], !items.isEmpty {
                            Shelf(title: lib.Name, more: .library(lib)) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 16) {
                                        ForEach(items) { PosterCard(api: api, item: $0) }
                                    }
                                    .padding(.horizontal, 28)
                                }
                            }
                        }
                    }
                    if libraries.isEmpty && error == nil {
                        Text("Aucune médiathèque : créez-en dans Jellyfin (Tableau de bord → Médiathèques).")
                            .foregroundStyle(.secondary).padding(28)
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Films, séries…")
        .task(id: search) {
            guard !search.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(300))
            results = (try? await api.search(search)) ?? []
        }
        .task { await load() }
        .toolbar {
            ToolbarItem {
                Menu {
                    Text("Connecté : \(api.session.userName)")
                    Button("Actualiser") { Task { await load() } }
                    Button("Ouvrir Jellyfin dans le navigateur") { NSWorkspace.shared.open(model.jellyfinPublicURL) }
                    Divider()
                    Button("Se déconnecter") { model.jellyfin = nil }
                } label: { Image(systemName: "person.crop.circle") }
            }
        }
    }

    private func load() async {
        do {
            libraries = try await api.libraries()
            resume = (try? await api.resume()) ?? []
            latest = (try? await api.latest()) ?? []
            for lib in libraries {
                perLibrary[lib.Id] = (try? await api.latest(in: lib.Id)) ?? []
            }
            error = nil
        } catch JellyfinError.badLogin {
            model.jellyfin = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct Shelf<Content: View>: View {
    let title: String
    var more: MediaRoute?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 21, weight: .bold, design: .rounded))
                Spacer()
                if let more {
                    NavigationLink(value: more) { HStack(spacing: 3) { Text("Tout voir"); Image(systemName: "chevron.right") } }
                        .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout.weight(.medium))
                }
            }
            .padding(.horizontal, 28)
            content
        }
    }
}

private struct FeaturedBanner: View {
    @Environment(\.openWindow) private var openWindow
    let api: JellyfinAPI
    let item: JellyfinItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(height: 380).frame(maxWidth: .infinity)
                .overlay { RemoteImage(url: api.imageURL(item, kind: "Backdrop", width: 1920)) }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.35), Color(red: 0.06, green: 0.06, blue: 0.08)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .leading, endPoint: .center)
            VStack(alignment: .leading, spacing: 10) {
                Pill(text: "Ajout récent", color: .white)
                Text(item.Name).font(.system(size: 40, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6)
                MetaLine(item: item)
                if let o = item.Overview {
                    Text(o).lineLimit(2).foregroundStyle(.white.opacity(0.85)).frame(maxWidth: 560, alignment: .leading)
                }
                HStack(spacing: 10) {
                    if item.isFolder {
                        NavigationLink(value: MediaRoute.item(item)) { Label("Voir", systemImage: "info.circle") }
                            .buttonStyle(PlayButtonStyle())
                    } else {
                        Button { openWindow(value: PlayRequest(item: item, resume: true)) } label: { Label("Lecture", systemImage: "play.fill") }
                            .buttonStyle(PlayButtonStyle())
                        NavigationLink(value: MediaRoute.item(item)) { Label("Détails", systemImage: "info.circle") }
                            .buttonStyle(GlassButtonStyle())
                    }
                }
                .padding(.top, 4)
            }
            .padding(32)
        }
        .frame(height: 380)
    }
}

// MARK: - Cartes

struct PosterCard: View {
    let api: JellyfinAPI
    let item: JellyfinItem
    var width: CGFloat = 158
    @State private var hover = false

    var body: some View {
        NavigationLink(value: MediaRoute.item(item)) {
            VStack(alignment: .leading, spacing: 7) {
                RemoteImage(url: api.imageURL(item, width: 360))
                    .frame(width: width, height: width * 1.5)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let p = item.progress, p > 0 { ProgressBar(value: p).padding(8) }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(hover ? 0.6 : 0.08), lineWidth: hover ? 2 : 1))
                    .shadow(color: .black.opacity(0.5), radius: hover ? 14 : 6, y: hover ? 8 : 3)
                    .scaleEffect(hover ? 1.04 : 1)
                Text(item.SeriesName ?? item.Name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(item.episodeLabel.map { "\($0) · \(item.Name)" } ?? item.ProductionYear.map(String.init) ?? " ")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: width)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

private struct WideCard: View {
    @Environment(\.openWindow) private var openWindow
    let api: JellyfinAPI
    let item: JellyfinItem
    @State private var hover = false

    var body: some View {
        Button { openWindow(value: PlayRequest(item: item, resume: true)) } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    RemoteImage(url: api.imageURL(item, kind: "Thumb", width: 640))
                        .frame(width: 300, height: 169)
                    if hover {
                        Image(systemName: "play.circle.fill").font(.system(size: 46)).foregroundStyle(.white).shadow(radius: 8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottom) { if let p = item.progress { ProgressBar(value: p).padding(10) } }
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                Text(item.SeriesName ?? item.Name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(item.episodeLabel.map { "\($0) · \(item.Name)" } ?? item.runtimeText ?? "").font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 300)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.5))
                Capsule().fill(Color.accentColor).frame(width: g.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 4)
    }
}

struct PosterGrid: View {
    let api: JellyfinAPI
    let items: [JellyfinItem]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 180), spacing: 18, alignment: .top)], spacing: 24) {
            ForEach(items) { PosterCard(api: api, item: $0) }
        }
        .padding(.horizontal, 28)
    }
}

/// AsyncImage with a placeholder that keeps its frame while loading.
struct RemoteImage: View {
    let url: URL?
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom)
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else if phase.error != nil { Image(systemName: "film").font(.largeTitle).foregroundStyle(.tertiary) }
                }
            } else {
                Image(systemName: "film").font(.largeTitle).foregroundStyle(.tertiary)
            }
        }
    }
}

struct MetaLine: View {
    let item: JellyfinItem
    var body: some View {
        HStack(spacing: 10) {
            if let y = item.ProductionYear { Text(String(y)) }
            if let r = item.runtimeText { Text(r) }
            if let o = item.OfficialRating, !o.hasSuffix("NR") { Text(o).padding(.horizontal, 5).overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.5))) }
            if let c = item.CommunityRating { Label(String(format: "%.1f", c), systemImage: "star.fill").labelStyle(.titleAndIcon) }
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.white.opacity(0.85))
    }
}

struct PlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 22).padding(.vertical, 11)
            .foregroundStyle(.black)
            .background(.white.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 20).padding(.vertical, 11)
            .foregroundStyle(.white)
            .background(.ultraThinMaterial.opacity(configuration.isPressed ? 0.6 : 1), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
    }
}

// MARK: - Médiathèque complète

private struct LibraryGrid: View {
    let api: JellyfinAPI
    let library: JellyfinItem
    @State private var items: [JellyfinItem] = []
    @State private var loading = true

    var types: String? {
        switch library.CollectionType {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "homevideos": return "Video"
        default: return nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(library.Name).font(.system(size: 30, weight: .bold, design: .rounded)).padding(.horizontal, 28).padding(.top, 20)
                if loading { ProgressView().frame(maxWidth: .infinity).padding(40) }
                PosterGrid(api: api, items: items)
            }
            .padding(.bottom, 30)
        }
        .navigationTitle(library.Name)
        .task {
            items = (try? await api.items(in: library.Id, types: types)) ?? []
            loading = false
        }
    }
}

// MARK: - Fiche

private struct ItemDetail: View {
    @Environment(\.openWindow) private var openWindow
    let api: JellyfinAPI
    let item: JellyfinItem
    @State private var episodes: [JellyfinItem] = []
    @State private var season: Int?

    var seasons: [Int] { Array(Set(episodes.compactMap(\.ParentIndexNumber))).sorted() }
    var nextEpisode: JellyfinItem? {
        episodes.first { ($0.UserData?.PlaybackPositionTicks ?? 0) > 0 && $0.UserData?.Played != true }
            ?? episodes.first { $0.UserData?.Played != true } ?? episodes.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear.frame(height: 440).frame(maxWidth: .infinity)
                        .overlay { RemoteImage(url: api.imageURL(item, kind: "Backdrop", width: 1920)) }
                        .clipped()
                    LinearGradient(colors: [.clear, Color(red: 0.06, green: 0.06, blue: 0.08)], startPoint: .center, endPoint: .bottom)
                    HStack(alignment: .bottom, spacing: 26) {
                        RemoteImage(url: api.imageURL(item, width: 400))
                            .frame(width: 190, height: 285)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(item.Name).font(.system(size: 38, weight: .heavy, design: .rounded))
                                .lineLimit(2).minimumScaleFactor(0.6).shadow(color: .black.opacity(0.5), radius: 8)
                            MetaLine(item: item)
                            if let g = item.Genres, !g.isEmpty {
                                HStack { ForEach(g.prefix(4), id: \.self) { Pill(text: $0, color: .white) } }
                            }
                            HStack(spacing: 10) {
                                if item.Type == "Series" {
                                    if let next = nextEpisode {
                                        Button { openWindow(value: PlayRequest(item: next, resume: true)) } label: {
                                            Label(next.episodeLabel.map { "Lecture \($0)" } ?? "Lecture", systemImage: "play.fill")
                                        }
                                        .buttonStyle(PlayButtonStyle())
                                    }
                                } else {
                                    Button { openWindow(value: PlayRequest(item: item, resume: true)) } label: {
                                        Label(item.resumeSeconds > 30 ? "Reprendre" : "Lecture", systemImage: "play.fill")
                                    }
                                    .buttonStyle(PlayButtonStyle())
                                    if item.resumeSeconds > 30 {
                                        Button { openWindow(value: PlayRequest(item: item, resume: false)) } label: {
                                            Label("Depuis le début", systemImage: "backward.end.fill")
                                        }
                                        .buttonStyle(GlassButtonStyle())
                                    }
                                }
                                Button { NSWorkspace.shared.open(api.webURL(item)) } label: { Image(systemName: "safari") }
                                    .buttonStyle(GlassButtonStyle()).help("Ouvrir dans Jellyfin")
                            }
                            .padding(.top, 6)
                        }
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 32).padding(.bottom, 10)
                }
                if let o = item.Overview {
                    Text(o).font(.body).foregroundStyle(.white.opacity(0.85)).lineSpacing(3)
                        .frame(maxWidth: 760, alignment: .leading).padding(.horizontal, 32).padding(.top, 22)
                }
                if item.Type == "Series" {
                    VStack(alignment: .leading, spacing: 14) {
                        if seasons.count > 1 {
                            Picker("Saison", selection: Binding(get: { season ?? seasons.first ?? 1 }, set: { season = $0 })) {
                                ForEach(seasons, id: \.self) { Text("Saison \($0)").tag($0) }
                            }
                            .pickerStyle(.segmented).frame(maxWidth: 420)
                        } else {
                            Text("Épisodes").font(.system(size: 21, weight: .bold, design: .rounded))
                        }
                        ForEach(episodes.filter { $0.ParentIndexNumber == (season ?? seasons.first) }) { ep in
                            EpisodeRow(api: api, episode: ep)
                        }
                    }
                    .padding(.horizontal, 32).padding(.top, 26)
                    .task { episodes = (try? await api.episodes(series: item.Id)) ?? [] }
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .navigationTitle("")
    }
}

private struct EpisodeRow: View {
    @Environment(\.openWindow) private var openWindow
    let api: JellyfinAPI
    let episode: JellyfinItem
    @State private var hover = false

    var body: some View {
        Button { openWindow(value: PlayRequest(item: episode, resume: true)) } label: {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RemoteImage(url: api.imageURL(episode, width: 480)).frame(width: 220, height: 124)
                    if hover { Image(systemName: "play.circle.fill").font(.system(size: 38)).foregroundStyle(.white) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottom) { if let p = episode.progress, p > 0 { ProgressBar(value: p).padding(8) } }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("\(episode.IndexNumber.map { "\($0). " } ?? "")\(episode.Name)").font(.headline)
                        if episode.UserData?.Played == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                    if let r = episode.runtimeText { Text(r).font(.caption).foregroundStyle(.secondary) }
                    if let o = episode.Overview { Text(o).font(.callout).foregroundStyle(.secondary).lineLimit(3) }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(hover ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
