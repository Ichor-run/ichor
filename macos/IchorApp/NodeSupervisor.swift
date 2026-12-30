import AppKit
import IOKit.pwr_mgt
import Security
import ServiceManagement

/// The document `GET /shell/state` renders. Blood settles every word, icon and rule in it.
struct ShellState: Decodable, Equatable {
    struct Item: Decodable, Hashable { let title, url: String }
    let icon, pill, title: String
    let lines: [String]
    let menu: [Item]
    let stayAwake: Bool
    let openUrl: String
    let mode: String?
}

/// Runs the bundled Blood node and agent, and applies what the node says to macOS.
@MainActor
final class NodeSupervisor: ObservableObject {
    @Published private(set) var state: ShellState?
    @Published private(set) var problem = ""
    var status: String { problem.isEmpty ? state?.title ?? "Starting Ichor" : problem }
    @Published private(set) var serverMode = SMAppService.mainApp.status == .enabled
    private(set) var base = URL(string: "http://127.0.0.1:8080")!
    private(set) var token = ""
    var onReady: () -> Void = {}
    var onAlert: (_ text: String, _ path: String) -> Void = { _, _ in }

    private let helpers = Bundle.main.bundleURL.appending(path: "Contents/Helpers")
    private let support = URL.applicationSupportDirectory.appending(path: "Ichor")
    private var node: Process?
    private var agent: Process?
    private var poller: Task<Void, Never>?
    private var lastAlert = ""
    private var awake = IOPMAssertionID(0)
    private let session = URLSession(configuration: .ephemeral)

    func start() {
        guard node == nil else { return }
        do {
            token = try Self.ownerToken()
            stopHelpers()
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let port = Self.freePort(preferring: 8080)
            base = URL(string: "http://127.0.0.1:\(port)")!
            let agentToken = Self.randomHex()
            node = try launch("ichor", [
                "ICHOR_LOOPBACK": "1", "PORT": "\(port)", "ICHOR_PUBLIC_URL": base.absoluteString,
                "ICHOR_ADMIN_TOKEN": token, "ICHOR_AGENT_TOKEN": agentToken,
                "ICHOR_DB": support.path + "/ichor.db", "ICHOR_DATA_DIR": support.path + "/data",
                "ICHOR_CACHE_DIR": support.path + "/cache", "ICHOR_IMAGES_DIR": support.path + "/images",
            ]) { self.nodeExited() }
            problem = ""
            startAgent(agentToken)
        } catch {
            problem = "Ichor could not start: \(error.localizedDescription)"
        }
        poller = poller ?? Task {
            while !Task.isCancelled {
                await poll()
                try? await Task.sleep(for: .seconds(state == nil ? 0.5 : 3))
            }
        }
    }

    func stop() {
        guard let poller else { return }
        poller.cancel()
        (agent, node) = (nil, nil)
        stopHelpers()
        keepAwake(false)
    }

    /// Asks Blood to change the mode and says whether it did. The login item follows `/shell/state`.
    func setMode(serverMode on: Bool) async -> Bool {
        _ = try? await session.data(for: request("/onboarding/machine", form: "mode=\(on ? "mini-server" : "developer")"))
        await poll()
        return serverMode == on
    }

    /// Links `~/.ichor/bin/ichor` to the bundled CLI. A real file there is left alone.
    func linkCLI() {
        let files = FileManager.default
        let bin = files.homeDirectoryForCurrentUser.path + "/.ichor/bin", link = bin + "/ichor"
        let cli = helpers.appending(path: "ichor-cli").path
        let current = try? files.destinationOfSymbolicLink(atPath: link)
        guard files.isExecutableFile(atPath: cli), !cli.hasPrefix("/Volumes/"), !cli.contains("/AppTranslocation/"),
              current != cli, current != nil || !files.fileExists(atPath: link) else { return }
        try? files.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try? files.removeItem(atPath: link)
        try? files.createSymbolicLink(atPath: link, withDestinationPath: cli)
    }

    /// A signed request to the node. A form makes it a POST.
    func request(_ path: String, form: String? = nil) -> URLRequest {
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: 3)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let form else { return request }
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.utf8)
        return request
    }

    private func poll() async {
        guard let node, node.isRunning,
              let (body, response) = try? await session.data(for: request("/shell/state")),
              (response as? HTTPURLResponse)?.statusCode == 200, self.node === node else { return }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let next = try? decoder.decode(ShellState.self, from: body), next.icon != "starting" else { return }
        let first = state == nil
        if state != next { state = next }
        keepAwake(next.stayAwake)
        // Without a mode, an idle node that stays awake is a Mini-Server.
        if let mode = next.mode { followMode(mode == "mini-server") } else if next.pill.isEmpty { followMode(next.stayAwake) }
        let alert = next.icon == "attention" ? next.title : ""
        if !alert.isEmpty && alert != lastAlert { onAlert(alert, next.menu.first?.url ?? next.openUrl) }
        lastAlert = alert
        if first { onReady() }
    }

    private func followMode(_ on: Bool) {
        guard on != serverMode else { return }
        serverMode = on
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        if on && SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    private func keepAwake(_ on: Bool) {
        guard on != (awake != 0) else { return }
        if on {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Ichor is working" as CFString, &awake)
        } else {
            IOPMAssertionRelease(awake)
            awake = 0
        }
    }

    private func launch(_ name: String, _ env: [String: String], onExit: @escaping @MainActor () -> Void) throws -> Process {
        let process = Process()
        process.executableURL = helpers.appending(path: name)
        process.currentDirectoryURL = support
        let path = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        process.environment = ProcessInfo.processInfo.environment.merging(path) { $1 }.merging(env) { $1 }
        let file = support.appending(path: "\(name).log")
        try Data().write(to: file)
        let log = try FileHandle(forWritingTo: file)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, log, log)
        process.terminationHandler = { _ in Task { @MainActor in onExit() } }
        try process.run()
        let pids = UserDefaults.standard.array(forKey: "helperPids") as? [Int] ?? []
        UserDefaults.standard.set(pids + [Int(process.processIdentifier)], forKey: "helperPids")
        return process
    }

    private func startAgent(_ agentToken: String) {
        agent = try? launch("ichor-agent", [
            "ICHOR_PORTAL_URL": base.absoluteString, "ICHOR_AGENT_TOKEN": agentToken, "ICHOR_ADMIN_TOKEN": "",
            "ICHOR_AGENT_PORT": "\(Self.freePort(preferring: 9410))", "ICHOR_NODE_NAME": "This Mac",
            "ICHOR_AGENT_STATE_DIR": support.appending(path: "agent").path,
            "ICHOR_MEM_GB": "\(ProcessInfo.processInfo.physicalMemory >> 30)",
        ]) { [owner = node] in
            self.after(seconds: 10) { if let owner, self.node === owner { self.startAgent(agentToken) } }
        }
    }

    private func after(seconds: Int, _ work: @escaping @MainActor () -> Void) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            work()
        }
    }

    private func nodeExited() {
        guard node != nil else { return }
        (node, agent, state) = (nil, nil, nil)
        keepAwake(false)
        problem = "Ichor stopped. Restarting."
        after(seconds: 3) { self.start() }
    }

    /// Stops every helper this app started, also ones a crashed or force-quit run left behind,
    /// so two nodes never share one database.
    private func stopHelpers() {
        let ours = (UserDefaults.standard.array(forKey: "helperPids") as? [Int] ?? []).map { pid_t($0) }.filter { pid in
            var path = [CChar](repeating: 0, count: 4096)
            return proc_pidpath(pid, &path, 4096) > 0 && String(cString: path).contains(".app/Contents/Helpers/ichor")
        }
        ours.forEach { kill($0, SIGTERM) }
        for _ in 0..<60 where ours.contains(where: { kill($0, 0) == 0 }) { usleep(50_000) }
        ours.forEach { kill($0, SIGKILL) }
        UserDefaults.standard.removeObject(forKey: "helperPids")
    }

    /// The preferred port when nothing answers on it, else a random high one.
    private static func freePort(preferring port: UInt16) -> UInt16 {
        let others = (0..<20).map { _ in UInt16.random(in: 49152...65535) }
        return ([port] + others).first { candidate in
            var address = sockaddr_in()
            (address.sin_family, address.sin_port) = (sa_family_t(AF_INET), candidate.bigEndian)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let probe = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(probe) }
            return withUnsafeBytes(of: &address) { raw in
                connect(probe, raw.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(raw.count)) != 0
            }
        } ?? port
    }

    private static func randomHex() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// The owner token from the Keychain, made on first launch. Any other failure stops the start,
    /// because a node without a token would let every local process in.
    private static func ownerToken() throws -> String {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "run.ichor.app", kSecAttrAccount: "owner-token",
        ]
        var found: CFTypeRef?
        var status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if let data = found as? Data, data.count == 64 { return String(decoding: data, as: UTF8.self) }
        if status == errSecItemNotFound {
            let token = randomHex()
            let added: [CFString: Any] = [kSecValueData: Data(token.utf8), kSecAttrLabel: "Ichor owner token"]
            status = SecItemAdd(item.merging(added) { $1 } as CFDictionary, nil)
            if status == errSecSuccess { return token }
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status == errSecSuccess ? errSecDecode : status))
    }
}
