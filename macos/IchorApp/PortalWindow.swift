import SwiftUI
import WebKit

/// Percent-encodes a value for a query or form field, including `+` and `&`.
func encoded(_ value: String) -> String {
    let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    return value.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
}

/// A web view that takes a dropped folder instead of letting the page have it.
final class PortalWebView: WKWebView {
    var onFolder: (URL) -> Void = { _ in }

    private func folder(_ drag: NSDraggingInfo) -> URL? {
        let urls = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (urls as? [URL])?.first(where: \.hasDirectoryPath)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        folder(sender) == nil ? super.draggingEntered(sender) : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        folder(sender) == nil ? super.draggingUpdated(sender) : .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        folder(sender) != nil || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let folder = folder(sender) else { return super.performDragOperation(sender) }
        onFolder(folder)
        return true
    }
}

/// The signed-in view of the local portal.
@MainActor
final class Portal: NSObject, WKNavigationDelegate, WKUIDelegate {
    let web = PortalWebView(frame: .zero, configuration: WKWebViewConfiguration())
    private let node: NodeSupervisor
    private var pending: String?

    init(node: NodeSupervisor) {
        self.node = node
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.onFolder = { [weak self] in self?.go("/onboarding?import=\(encoded($0.path))") }
    }

    /// Opens a portal path. No path means the current page, or the one Blood picks for a first visit.
    func go(_ path: String? = nil) {
        if path == nil && web.url != nil && pending == nil { return }
        pending = path ?? pending ?? ""
        load()
    }

    /// A new node has a new session and maybe a new port, so sign in again on the same page.
    func nodeReady() {
        if pending == nil, let url = web.url {
            pending = url.path(percentEncoded: true) + (url.query(percentEncoded: true).map { "?\($0)" } ?? "")
        }
        load()
    }

    /// Posts the owner token to Blood's sign-in form, which sets the session cookie and redirects.
    private func load() {
        guard let path = pending, let state = node.state else { return }
        pending = nil
        web.load(node.request("/login", form: "token=\(node.token)&next=\(encoded(path.isEmpty ? state.openUrl : path))"))
    }

    /// Turns an `ichor://` link into the portal page that asks the owner to confirm it. Nothing runs here.
    func open(link: URL) -> Bool {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "ichor",
              let verb = parts.host?.lowercased(), ["open", "fork", "copy", "pair"].contains(verb) else { return false }
        let slug = parts.path.split(separator: "/").map(String.init)
        let named = slug.count == 2 && slug.allSatisfy { $0.wholeMatch(of: #/\.?[A-Za-z0-9_-][A-Za-z0-9._-]*/#) != nil }
        guard verb == "pair" ? slug.isEmpty : named else { return false }
        let taken = ["import", "open", "fork", "copy", "pair"]
        let extra = (parts.queryItems ?? []).filter { !taken.contains($0.name) }
            .map { "&\(encoded($0.name))=\(encoded($0.value ?? ""))" }.joined()
        go("/onboarding?\(verb)=\(verb == "pair" ? "1" : encoded(slug.joined(separator: "/")))\(extra)")
        return true
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if url.scheme == "http" && url.host == node.base.host && url.port == node.base.port {
            // Signing out lands on the sign-in form. The owner has no token to type, so sign back in.
            guard url.path == "/login" && action.request.httpMethod == "GET" else { return .allow }
            go("/")
        } else if !open(link: url), ["http", "https", "mailto"].contains(url.scheme) {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme) { NSWorkspace.shared.open(url) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { nodeReady() }
}

private struct PortalWeb: NSViewRepresentable {
    let web: PortalWebView
    func makeNSView(context: Context) -> PortalWebView { web }
    func updateNSView(_ view: PortalWebView, context: Context) {}
}

struct PortalView: View {
    @ObservedObject var node: NodeSupervisor
    let portal: Portal

    var body: some View {
        PortalWeb(web: portal.web)
            .opacity(node.state == nil ? 0 : 1)
            .overlay {
                if node.state == nil { ContentUnavailableView(node.status, systemImage: "flame") }
            }
            .frame(minWidth: 420, minHeight: 480)
    }
}
