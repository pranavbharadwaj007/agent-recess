import AppKit
import Foundation
import Network
import WebKit

// MARK: - Local Static HTTP Server (Loopback-only, zero CORS issues for Vite ES modules)

final class LocalWebServer: @unchecked Sendable {
    private var listener: NWListener?
    private let rootDir: URL
    private let queue = DispatchQueue(label: "com.agentrecess.webserver")
    private(set) var port: UInt16 = 47831

    init(rootDir: URL) {
        self.rootDir = rootDir
    }

    func start(preferredPort: UInt16 = 47831, completion: @escaping @Sendable (UInt16?) -> Void) {
        let tryPort: (UInt16, Bool) -> Void = { [weak self] targetPort, allowFallback in
            guard let self else { completion(nil); return }
            guard let nwPort = NWEndpoint.Port(rawValue: targetPort) else {
                completion(nil)
                return
            }
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
            do {
                let listener = try NWListener(using: params)
                self.listener = listener
                listener.newConnectionHandler = { [weak self] conn in
                    self?.handle(conn)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.port = listener.port?.rawValue ?? targetPort
                        completion(self.port)
                    case .failed:
                        listener.cancel()
                        if allowFallback {
                            self.startEphemeral(completion: completion)
                        } else {
                            completion(nil)
                        }
                    default:
                        break
                    }
                }
                listener.start(queue: self.queue)
            } catch {
                if allowFallback {
                    self.startEphemeral(completion: completion)
                } else {
                    completion(nil)
                }
            }
        }
        tryPort(preferredPort, true)
    }

    private func startEphemeral(completion: @escaping @Sendable (UInt16?) -> Void) {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
            let listener = try NWListener(using: params)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.port = listener.port?.rawValue ?? 0
                    completion(self.port)
                case .failed:
                    completion(nil)
                default:
                    break
                }
            }
            listener.start(queue: self.queue)
        } catch {
            completion(nil)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, error in
            guard let self, let data, error == nil,
                  let req = String(data: data, encoding: .utf8),
                  let firstLine = req.split(separator: "\r\n", maxSplits: 1).first
            else {
                conn.cancel()
                return
            }

            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                conn.cancel()
                return
            }
            var reqPath = String(parts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
            if reqPath == "/" || reqPath.isEmpty {
                reqPath = "/index.html"
            }

            // Prevent directory traversal
            let rel = reqPath.hasPrefix("/") ? String(reqPath.dropFirst()) : reqPath
            let candidate = self.rootDir.appendingPathComponent(rel).standardizedFileURL
            let base = self.rootDir.standardizedFileURL.path
            guard candidate.path.hasPrefix(base), FileManager.default.fileExists(atPath: candidate.path),
                  let body = try? Data(contentsOf: candidate)
            else {
                let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 9\r\nConnection: close\r\n\r\nNot Found"
                conn.send(content: Data(notFound.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }

            let mime = Self.mimeType(for: candidate.pathExtension.lowercased())
            let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            var response = Data(header.utf8)
            response.append(body)
            conn.send(content: response, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "woff2": return "font/woff2"
        case "ico": return "image/x-icon"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Codex State Monitor (watches ~/.agent-arcade/state.json + ~/.codex/sessions)

@MainActor
final class CodexMonitor {
    var onStateChange: ((String, String) -> Void)?

    private var timer: Timer?
    private let stateFile: URL
    private let codexSessionsRoot: URL
    private var lastStateUpdatedAt: Double = 0
    private var lastStateRaw: String = ""
    private var activeCodexFile: String?
    private var codexFileSizes: [String: UInt64] = [:]
    private var cachedSessionFiles: [String] = []
    private var lastEnumTime: Date = .distantPast
    private var currentStatus: String = "waiting"
    private let launchDate = Date()

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        stateFile = home.appendingPathComponent(".agent-arcade/state.json")
        codexSessionsRoot = home.appendingPathComponent(".codex/sessions")
        snapshotInitialState()
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func snapshotInitialState() {
        if let data = try? Data(contentsOf: stateFile),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            lastStateUpdatedAt = (json["updatedAt"] as? Double) ?? 0
            lastStateRaw = (json["state"] as? String) ?? ""
        }
        // Record sizes of recent Codex session JSONL files so we don't pop on stale turns
        for fp in recentCodexFiles() {
            if let attr = try? FileManager.default.attributesOfItem(atPath: fp),
               let size = attr[.size] as? UInt64 {
                codexFileSizes[fp] = size
            }
        }
    }

    private func poll() {
        pollStateFile()
        pollCodexSessions()
    }

    private func pollStateFile() {
        guard let data = try? Data(contentsOf: stateFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = json["state"] as? String
        else { return }

        let updatedAt = (json["updatedAt"] as? Double) ?? 0
        let task = (json["task"] as? String) ?? defaultLabel(for: state)

        // React only when updatedAt advances OR state changes from a fresh write
        guard updatedAt > lastStateUpdatedAt || (updatedAt == 0 && state != lastStateRaw) else {
            return
        }
        lastStateUpdatedAt = updatedAt
        lastStateRaw = state

        if state == "working" || state == "completed" || state == "waiting" {
            emit(state: state, taskLabel: task)
        }
    }

    private func recentCodexFiles() -> [String] {
        // Refresh full recursive list every 2 seconds so resumed old threads AND brand-new threads are caught
        if Date().timeIntervalSince(lastEnumTime) < 2.0 && !cachedSessionFiles.isEmpty {
            return cachedSessionFiles
        }
        lastEnumTime = Date()
        var result: [String] = []
        let fm = FileManager.default
        if let enumerator = fm.enumerator(
            at: codexSessionsRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                result.append(url.path)
            }
        }
        cachedSessionFiles = result
        return result
    }

    private func pollCodexSessions() {
        let fm = FileManager.default
        var files = recentCodexFiles()
        if let active = activeCodexFile, !files.contains(active) {
            files.append(active)
        }

        for fp in files {
            guard let attr = try? fm.attributesOfItem(atPath: fp),
                  let mtime = attr[.modificationDate] as? Date,
                  let size = attr[.size] as? UInt64,
                  size > 0
            else { continue }

            let isActive = (activeCodexFile == fp)
            let prevSize = codexFileSizes[fp]
            let grew = prevSize != nil && size != prevSize!
            let isFresh = mtime > launchDate && Date().timeIntervalSince(mtime) < 10.0

            if !isActive && !grew && !isFresh {
                continue
            }

            guard let entry = readLastJSONLine(at: fp, fileSize: size) else { continue }
            codexFileSizes[fp] = size

            let topType = entry["type"] as? String
            let payloadType = (entry["payload"] as? [String: Any])?["type"] as? String
            let isDone = topType == "event_msg" && (payloadType == "task_complete" || payloadType == "turn_aborted")

            if isDone {
                if isActive && currentStatus == "working" {
                    activeCodexFile = nil
                    emit(state: "completed", taskLabel: "Codex finished thinking!")
                }
            } else if grew || isFresh {
                activeCodexFile = fp
                if currentStatus != "working" {
                    emit(state: "working", taskLabel: "Codex is thinking…")
                }
            }
        }
    }

    private func readLastJSONLine(at path: String, fileSize: UInt64) -> [String: Any]? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let readLen: UInt64 = min(fileSize, 16384)
        try? fh.seek(toOffset: fileSize - readLen)
        guard let data = try? fh.read(upToCount: Int(readLen)),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard let last = lines.last,
              let lineData = last.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
        else { return nil }
        return obj
    }

    private func defaultLabel(for state: String) -> String {
        switch state {
        case "working": return "Codex is thinking…"
        case "completed": return "Codex finished thinking!"
        default: return "Waiting for Codex"
        }
    }

    private func emit(state: String, taskLabel: String) {
        if currentStatus == state && state != "working" { return }
        currentStatus = state
        onStateChange?(state, taskLabel)
    }
}

// MARK: - App Delegate (Floating NSPanel + Menu Bar Icon + WKWebView Bridge)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var statusItem: NSStatusItem!
    private var autoPopMenuItem: NSMenuItem!
    private var statusMenuItem: NSMenuItem!
    private var panel: NSPanel!
    private var webView: WKWebView!
    private var server: LocalWebServer!
    private let monitor = CodexMonitor()
    private var autoPopEnabled = true
    private var webReady = false
    private var pendingEvent: (String, String)?

    private let progressDefaultsKey = "AgentRecessOverlayProgressV1"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMenuBar()
        setupPanel()
        startLocalServerAndLoad()
        setupMonitor()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        server?.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hidePanel()
        return false
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            if let img = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: "AgentRecess") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "AR"
            }
            btn.toolTip = "AgentRecess — Codex Floating Overlay"
        }

        let menu = NSMenu()
        statusMenuItem = NSMenuItem(title: "Status: Waiting for Codex", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        let toggleItem = NSMenuItem(title: "Show / Hide Overlay", action: #selector(togglePanel), keyEquivalent: "r")
        toggleItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(toggleItem)

        autoPopMenuItem = NSMenuItem(title: "Auto-Pop on Codex Prompt", action: #selector(toggleAutoPop), keyEquivalent: "")
        autoPopMenuItem.state = .on
        menu.addItem(autoPopMenuItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Simulate: Codex Thinking", action: #selector(simWorking), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Simulate: Results Ready", action: #selector(simCompleted), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit AgentRecess", action: #selector(quitApp), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func setupPanel() {
        let contentController = WKUserContentController()
        contentController.add(self, name: "agentRecess")

        // Inject acquireVsCodeApi() shim BEFORE React mounts — zero edits to webview-ui!
        let savedJSON = (UserDefaults.standard.string(forKey: progressDefaultsKey) ?? "null")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let shimSource = """
        (function() {
          const initialState = (function() {
            try { return JSON.parse('\(savedJSON)'); } catch { return null; }
          })();
          let stateCache = initialState || {};
          window.acquireVsCodeApi = function() {
            return {
              postMessage: function(msg) {
                try {
                  window.webkit.messageHandlers.agentRecess.postMessage(msg);
                } catch (e) {}
              },
              getState: function() { return stateCache; },
              setState: function(next) { stateCache = next; }
            };
          };
        })();
        """
        let userScript = WKUserScript(source: shimSource, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        contentController.addUserScript(userScript)

        let config = WKWebViewConfiguration()
        config.userContentController = contentController

        let width: CGFloat = 540
        let height: CGFloat = 760
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = screenFrame.maxX - width - 20
        let originY = screenFrame.midY - (height / 2)
        let frame = NSRect(x: originX, y: originY, width: width, height: height)

        panel = NSPanel(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "AgentRecess — Codex"
        panel.delegate = self
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = NSColor(calibratedRed: 0.043, green: 0.047, blue: 0.063, alpha: 1.0)
        panel.minSize = NSSize(width: 420, height: 560)
        panel.appearance = NSAppearance(named: .darkAqua)

        webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        panel.contentView = webView
    }

    private func resolveWebRoot() -> URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) {
            return bundled
        }
        // Dev fallback: relative to desktop-overlay/build
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return cwd.appendingPathComponent("../webview-ui/dist").standardizedFileURL
    }

    private func startLocalServerAndLoad() {
        let root = resolveWebRoot()
        server = LocalWebServer(rootDir: root)
        server.start(preferredPort: 47831) { [weak self] port in
            Task { @MainActor in
                guard let self, let port,
                      let url = URL(string: "http://127.0.0.1:\(port)/")
                else { return }
                self.webView.load(URLRequest(url: url))
            }
        }
    }

    private func setupMonitor() {
        monitor.onStateChange = { [weak self] status, taskLabel in
            guard let self else { return }
            self.handleAgentState(status: status, taskLabel: taskLabel)
        }
        monitor.start()
    }

    private func handleAgentState(status: String, taskLabel: String) {
        switch status {
        case "working":
            statusMenuItem.title = "Status: \(taskLabel)"
            if autoPopEnabled {
                showPanel()
            }
        case "completed":
            statusMenuItem.title = "Status: Results ready!"
            if panel.isVisible {
                panel.makeKeyAndOrderFront(nil)
            }
        default:
            statusMenuItem.title = "Status: Waiting for Codex"
        }
        sendAgentStateToWeb(status: status, taskLabel: taskLabel)
    }

    private func sendAgentStateToWeb(status: String, taskLabel: String) {
        guard webReady else {
            pendingEvent = (status, taskLabel)
            return
        }
        let payload: [String: Any] = [
            "type": "agentState",
            "status": status,
            "taskLabel": taskLabel,
            "startedAt": status == "working" ? Date().timeIntervalSince1970 * 1000 : NSNull(),
            "completedAt": status == "completed" ? Date().timeIntervalSince1970 * 1000 : NSNull(),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: data, encoding: .utf8)
        else { return }
        webView.evaluateJavaScript("window.postMessage(\(jsonStr), '*');", completionHandler: nil)
    }

    private func showPanel() {
        if !panel.isVisible {
            if let screen = NSScreen.main?.visibleFrame {
                let targetX = screen.maxX - panel.frame.width - 20
                let targetY = screen.midY - (panel.frame.height / 2)
                panel.setFrameOrigin(NSPoint(x: targetX, y: targetY))
            }
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                panel.animator().alphaValue = 1
            }
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.panel.orderOut(nil)
                self?.panel.alphaValue = 1
            }
        })
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "ready" {
            self.webReady = true
            if let pending = self.pendingEvent {
                self.pendingEvent = nil
                self.sendAgentStateToWeb(status: pending.0, taskLabel: pending.1)
            }
        } else if type == "requestDismiss" {
            self.hidePanel()
        } else if type == "saveProgress", let progress = body["progress"] {
            let wrapped: [String: Any] = ["progress": progress]
            if let data = try? JSONSerialization.data(withJSONObject: wrapped),
               let str = String(data: data, encoding: .utf8) {
                UserDefaults.standard.set(str, forKey: self.progressDefaultsKey)
            }
        } else if type == "simulateAgent", let st = body["status"] as? String {
            if st == "working" {
                self.statusMenuItem.title = "Status: Codex is thinking…"
            } else if st == "completed" {
                self.statusMenuItem.title = "Status: Results ready!"
            } else {
                self.statusMenuItem.title = "Status: Waiting for Codex"
            }
        }
    }

    // MARK: - Menu Actions

    @objc private func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    @objc private func toggleAutoPop() {
        autoPopEnabled.toggle()
        autoPopMenuItem.state = autoPopEnabled ? .on : .off
    }

    @objc private func simWorking() {
        handleAgentState(status: "working", taskLabel: "Codex is thinking…")
    }

    @objc private func simCompleted() {
        showPanel()
        handleAgentState(status: "completed", taskLabel: "Codex finished thinking!")
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - Entry Point

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
