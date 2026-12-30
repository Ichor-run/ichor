import SwiftUI
import UserNotifications

@main
struct IchorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    var body: some Scene {
        MenuBarExtra {
            ShellMenu(app: app, node: app.node)
        } label: {
            ShellLabel(app: app, node: app.node)
        }
        Window("Ichor", id: "portal") {
            PortalView(node: app.node, portal: app.portal)
                .onOpenURL { if app.portal.open(link: $0) { app.show() } }
                .onAppear { NSApp.setActivationPolicy(.regular) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .defaultSize(width: 1180, height: 820)
        .commands {
            CommandGroup(before: .toolbar) { Button("Reload") { app.portal.web.reload() }.keyboardShortcut("r") }
        }
    }
}

/// The flame in the menu bar, with busy slots beside it while jobs run.
private struct ShellLabel: View {
    let app: AppDelegate
    @ObservedObject var node: NodeSupervisor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let pill = node.state?.pill ?? ""
        HStack {
            Image(systemName: pill.isEmpty ? "flame" : "flame.fill")
            if !pill.isEmpty { Text(pill).monospacedDigit() }
        }
        .accessibilityLabel("Ichor: \(node.status)")
        .onAppear { app.attach { openWindow(id: "portal") } }
    }
}

private struct ShellMenu: View {
    let app: AppDelegate
    @ObservedObject var node: NodeSupervisor

    /// When Blood wants more than the mode, its own form takes over.
    private func setMode(_ serverMode: Bool) {
        Task { if await !node.setMode(serverMode: serverMode) { app.show("/onboarding") } }
    }

    var body: some View {
        if let state = node.state {
            Text(state.title)
            ForEach(state.lines, id: \.self) { Text($0) }
            Divider()
            ForEach(state.menu, id: \.self) { item in Button(item.title) { app.show(item.url) } }
            Divider()
            Picker("This Mac", selection: Binding { node.serverMode } set: { setMode($0) }) {
                Text("Developer Mac").tag(false)
                Text("Mini-Server").tag(true)
            }
            .pickerStyle(.inline)
        } else {
            Text(node.status)
            Button("Try Again") { node.start() }.disabled(node.problem.isEmpty)
        }
        Divider()
        Button("Copy CLI PATH") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("export PATH=\"$HOME/.ichor/bin:$PATH\"", forType: .string)
        }
        Button("Quit Ichor") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    let node = NodeSupervisor()
    private(set) lazy var portal = Portal(node: node)
    private var openWindow: (() -> Void)?
    private var wanted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: "run.ichor.app")
        guard copies.allSatisfy({ $0 == .current }) else { return NSApp.terminate(nil) }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        UNUserNotificationCenter.current().delegate = self
        node.onReady = { [weak self] in self?.portal.nodeReady() }
        node.onAlert = { [weak self] in self?.notify($0, path: $1) }
        node.linkCLI()
        node.start()
        if !atLogin { show() }
    }

    func applicationWillTerminate(_ notification: Notification) { node.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return false
    }

    func attach(open: @escaping () -> Void) {
        openWindow = open
        if wanted { show() }
    }

    /// Brings the window forward, on a portal path when one is given.
    func show(_ path: String? = nil) {
        wanted = true
        portal.go(path)
        openWindow?()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func notify(_ text: String, path: String) {
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound, content.userInfo) = ("Ichor", text, .default, ["path": path])
        let request = UNNotificationRequest(identifier: "alert", content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            if (try? await center.requestAuthorization(options: [.alert, .sound])) == true { try? await center.add(request) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        show(response.notification.request.content.userInfo["path"] as? String)
    }
}
