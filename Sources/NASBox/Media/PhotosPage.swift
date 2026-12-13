import SwiftUI
import WebKit

/// Immich's own web app, inside NASBox.
struct PhotosPage: View {
    @EnvironmentObject var model: AppModel
    @State private var reloadToken = 0

    var body: some View {
        Group {
            if model.status?.immichUp == true {
                WebView(url: model.immichURL, reloadToken: reloadToken)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "photo.stack").font(.system(size: 50)).foregroundStyle(.orange.gradient)
                    Text("Photos").font(.system(size: 28, weight: .bold, design: .rounded))
                    if model.status?.disk("DONNEES")?.mounted == false {
                        Text("Immich démarrera tout seul quand le disque Données sera branché et préparé.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                        Text("Il garde vos photos sur ce disque, jamais sur le SSD du Mac.")
                            .font(.caption).foregroundStyle(.tertiary)
                    } else {
                        Text("Immich n'est pas en marche.").foregroundStyle(.secondary)
                        if model.status?.dockerUp == true { ActionButton(action: .restartImmich).frame(width: 220) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { reloadToken += 1 } label: { Image(systemName: "arrow.clockwise") }.help("Recharger")
                Button { NSWorkspace.shared.open(model.immichPublicURL) } label: { Image(systemName: "safari") }.help("Ouvrir dans le navigateur")
            }
        }
    }
}

private struct WebView: NSViewRepresentable {
    let url: URL
    let reloadToken: Int

    final class Coordinator { var token = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: url))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if context.coordinator.token != reloadToken {
            context.coordinator.token = reloadToken
            view.reload()
        }
    }
}
