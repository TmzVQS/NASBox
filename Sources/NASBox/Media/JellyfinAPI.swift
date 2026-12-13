import Foundation

/// A small Jellyfin REST client: sign in, browse libraries, get a playable URL, report progress.
struct JellyfinItem: Codable, Identifiable, Hashable {
    let Id: String
    let Name: String
    let `Type`: String
    var ProductionYear: Int?
    var Overview: String?
    var CommunityRating: Double?
    var OfficialRating: String?
    var RunTimeTicks: Int64?
    var Genres: [String]?
    var SeriesName: String?
    var SeriesId: String?
    var ParentIndexNumber: Int?
    var IndexNumber: Int?
    var CollectionType: String?
    var ImageTags: [String: String]?
    var BackdropImageTags: [String]?
    var UserData: PlayState?

    struct PlayState: Codable, Hashable {
        var PlaybackPositionTicks: Int64?
        var PlayedPercentage: Double?
        var Played: Bool?
    }

    var id: String { Id }
    var isFolder: Bool { ["Series", "Season", "CollectionFolder", "BoxSet", "Folder"].contains(Type) }
    var runtimeText: String? {
        guard let t = RunTimeTicks, t > 0 else { return nil }
        let minutes = max(1, Int((t + 300_000_000) / 600_000_000))
        return minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))" : "\(minutes) min"
    }
    var episodeLabel: String? {
        guard Type == "Episode", let s = ParentIndexNumber, let e = IndexNumber else { return nil }
        return "S\(s) · É\(e)"
    }
    var progress: Double? { UserData?.PlayedPercentage.map { $0 / 100 } }
    var resumeSeconds: Double { Double(UserData?.PlaybackPositionTicks ?? 0) / 10_000_000 }
}

private struct ItemsPage: Codable { let Items: [JellyfinItem] }

struct JellyfinSession: Codable, Equatable {
    var baseURL: URL
    var token: String
    var userID: String
    var userName: String
}

enum JellyfinError: LocalizedError {
    case badLogin, http(Int), unreachable
    var errorDescription: String? {
        switch self {
        case .badLogin: return "Nom d'utilisateur ou mot de passe incorrect."
        case .http(let code): return "Jellyfin a répondu \(code)."
        case .unreachable: return "Jellyfin ne répond pas."
        }
    }
}

struct JellyfinAPI {
    let session: JellyfinSession

    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "jellyfin.deviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "jellyfin.deviceID")
        return id
    }

    static func authorization(token: String? = nil) -> String {
        let device = (Host.current().localizedName ?? "Mac").replacingOccurrences(of: "\"", with: "")
        var value = "MediaBrowser Client=\"NASBox\", Device=\"\(device)\", DeviceId=\"\(deviceID)\", Version=\"2.0.0\""
        if let token { value += ", Token=\"\(token)\"" }
        return value
    }

    static func signIn(baseURL: URL, user: String, password: String) async throws -> JellyfinSession {
        var request = URLRequest(url: baseURL.appendingPathComponent("Users/AuthenticateByName"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorization(), forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["Username": user, "Pw": password])
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw JellyfinError.unreachable }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw code == 401 ? JellyfinError.badLogin : JellyfinError.http(code) }
        struct Auth: Codable { struct User: Codable { let Id: String; let Name: String }; let AccessToken: String; let User: User }
        let auth = try JSONDecoder().decode(Auth.self, from: data)
        return JellyfinSession(baseURL: baseURL, token: auth.AccessToken, userID: auth.User.Id, userName: auth.User.Name)
    }

    private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var c = URLComponents(url: session.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    private func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [String: String] = [:]) async throws -> T {
        var request = URLRequest(url: url(path, query))
        request.setValue(Self.authorization(token: session.token), forHTTPHeaderField: "Authorization")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw JellyfinError.unreachable }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw code == 401 ? JellyfinError.badLogin : JellyfinError.http(code) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post(_ path: String, _ body: [String: Any]) async {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.authorization(token: session.token), forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: request)
    }

    static let fields = "Overview,Genres,CommunityRating,OfficialRating,ProductionYear,RunTimeTicks"

    func libraries() async throws -> [JellyfinItem] {
        try await get(ItemsPage.self, "UserViews", ["userId": session.userID]).Items
    }

    func resume() async throws -> [JellyfinItem] {
        try await get(ItemsPage.self, "UserItems/Resume",
                      ["userId": session.userID, "Limit": "12", "MediaTypes": "Video", "Fields": Self.fields]).Items
    }

    func latest(in parent: String? = nil) async throws -> [JellyfinItem] {
        var q = ["userId": session.userID, "Limit": "24", "Fields": Self.fields]
        if let parent { q["ParentId"] = parent }
        return try await get([JellyfinItem].self, "Items/Latest", q)
    }

    func items(in parent: String, types: String? = nil, search: String? = nil) async throws -> [JellyfinItem] {
        var q = ["userId": session.userID, "ParentId": parent, "SortBy": "SortName", "Fields": Self.fields]
        if let types { q["IncludeItemTypes"] = types; q["Recursive"] = "true" }
        if let search, !search.isEmpty { q["SearchTerm"] = search; q["Recursive"] = "true" }
        return try await get(ItemsPage.self, "Items", q).Items
    }

    func item(_ id: String) async throws -> JellyfinItem {
        try await get(JellyfinItem.self, "Items/\(id)", ["userId": session.userID, "Fields": Self.fields])
    }

    func episodes(series: String) async throws -> [JellyfinItem] {
        try await get(ItemsPage.self, "Shows/\(series)/Episodes", ["userId": session.userID, "Fields": Self.fields]).Items
    }

    func search(_ text: String) async throws -> [JellyfinItem] {
        try await get(ItemsPage.self, "Items", ["userId": session.userID, "SearchTerm": text, "Recursive": "true",
                                                 "IncludeItemTypes": "Movie,Series,Episode", "Limit": "40",
                                                 "Fields": Self.fields]).Items
    }

    func imageURL(_ item: JellyfinItem, kind: String = "Primary", width: Int = 400) -> URL? {
        if kind == "Backdrop" {
            guard item.BackdropImageTags?.isEmpty == false else { return imageURL(item, kind: "Thumb", width: width) }
        } else if item.ImageTags?[kind] == nil {
            if kind != "Primary" { return imageURL(item, kind: "Primary", width: width) }
            if let series = item.SeriesId { return url("Items/\(series)/Images/Primary", ["maxWidth": "\(width)"]) }
            return nil
        }
        return url("Items/\(item.Id)/Images/\(kind)", ["maxWidth": "\(width)", "quality": "90"])
    }

    /// A URL AVPlayer can open: the file itself when it can play it, else an HLS stream Jellyfin builds on the fly.
    func playback(_ item: JellyfinItem) async throws -> (url: URL, sessionID: String?) {
        let profile: [String: Any] = [
            "MaxStreamingBitrate": 60_000_000,
            "DirectPlayProfiles": [["Container": "mp4,m4v,mov", "Type": "Video", "VideoCodec": "h264,hevc", "AudioCodec": "aac,ac3,eac3,alac,mp3"]],
            "TranscodingProfiles": [["Container": "mp4", "Type": "Video", "VideoCodec": "hevc,h264", "AudioCodec": "aac,ac3,eac3",
                                     "Protocol": "hls", "Context": "Streaming", "BreakOnNonKeyFrames": true]],
            "SubtitleProfiles": [["Format": "vtt", "Method": "Hls"]],
        ]
        var request = URLRequest(url: url("Items/\(item.Id)/PlaybackInfo", ["userId": session.userID]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.authorization(token: session.token), forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["DeviceProfile": profile])
        let (data, _) = try await URLSession.shared.data(for: request)
        struct Info: Codable {
            struct Source: Codable { let Id: String; let SupportsDirectPlay: Bool; let TranscodingUrl: String?; let Container: String? }
            let MediaSources: [Source]; let PlaySessionId: String?
        }
        let info = try JSONDecoder().decode(Info.self, from: data)
        guard let source = info.MediaSources.first else { throw JellyfinError.http(404) }
        if !source.SupportsDirectPlay, let path = source.TranscodingUrl,
           let u = URL(string: path, relativeTo: session.baseURL.appendingPathComponent("/")) {
            return (u.absoluteURL, info.PlaySessionId)
        }
        return (url("Videos/\(item.Id)/stream", ["static": "true", "MediaSourceId": source.Id, "api_key": session.token]),
                info.PlaySessionId)
    }

    func reportStart(_ item: JellyfinItem, session id: String?) async {
        await post("Sessions/Playing", ["ItemId": item.Id, "PlaySessionId": id ?? "", "CanSeek": true])
    }

    func reportProgress(_ item: JellyfinItem, session id: String?, seconds: Double, paused: Bool) async {
        await post("Sessions/Playing/Progress", ["ItemId": item.Id, "PlaySessionId": id ?? "",
                                                 "PositionTicks": Int64(seconds * 10_000_000), "IsPaused": paused])
    }

    func reportStop(_ item: JellyfinItem, session id: String?, seconds: Double) async {
        await post("Sessions/Playing/Stopped", ["ItemId": item.Id, "PlaySessionId": id ?? "",
                                                "PositionTicks": Int64(seconds * 10_000_000)])
    }

    /// The same item in Jellyfin's web interface.
    func webURL(_ item: JellyfinItem) -> URL {
        URL(string: "\(session.baseURL.absoluteString)/web/#/details?id=\(item.Id)")!
    }
}
