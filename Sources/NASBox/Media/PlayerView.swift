import AVKit
import SwiftUI

/// Plays a Jellyfin item with AVPlayer in its own window, resuming where it stopped and reporting progress.
struct PlayerWindow: View {
    @EnvironmentObject var model: AppModel
    let request: PlayRequest
    @State private var player: AVPlayer?
    @State private var error: String?
    @State private var sessionID: String?
    @State private var observer: Any?

    var body: some View {
        ZStack {
            Color.black
            if let player {
                PlayerLayerView(player: player)
            } else if let error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(error)
                }
                .foregroundStyle(.white)
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .navigationTitle(request.item.SeriesName.map { "\($0) — \(request.item.Name)" } ?? request.item.Name)
        .task { await start() }
        .onDisappear { stop() }
    }

    private var api: JellyfinAPI? { model.jellyfin.map(JellyfinAPI.init) }

    private func start() async {
        guard let api else { error = "Connectez-vous à Jellyfin dans la médiathèque."; return }
        do {
            let (url, sid) = try await api.playback(request.item)
            sessionID = sid
            let p = AVPlayer(url: url)
            if request.resume, request.item.resumeSeconds > 30 {
                await p.seek(to: CMTime(seconds: request.item.resumeSeconds, preferredTimescale: 600))
            }
            p.play()
            player = p
            await api.reportStart(request.item, session: sid)
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { t in
                let paused = p.timeControlStatus == .paused
                Task { await api.reportProgress(request.item, session: sid, seconds: t.seconds, paused: paused) }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func stop() {
        guard let player else { return }
        let seconds = player.currentTime().seconds
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        if let api { Task { await api.reportStop(request.item, session: sessionID, seconds: seconds) } }
    }
}

private struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .floating
        v.showsFullScreenToggleButton = true
        v.allowsPictureInPicturePlayback = true
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) { v.player = player }
}
