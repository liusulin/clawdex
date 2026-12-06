import AppKit
import Foundation

// clawdex daemon entry point. Brings up:
//   - an NSApplication (no menu bar — we set LSUIElement-equivalent at runtime).
//   - a floating PetWindow.
//   - a Unix socket listener at ~/.clawdex/sock.
//   - a state machine that translates incoming events to (row, frame) ticks.

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: PetWindow!
    private var server: SocketServer!
    private var machine: StateMachine!

    private let preferences = DisplayPreferences(defaults: UserDefaults(suiteName: "dev.clawdex.appearance")!)
    private let tray = ActivityTray()
    private let sessionIndex = DesktopSessionIndex()
    private var titles: [String: String] = [:]
    private var nextIndexRefresh = Date.distantPast
    private var readingIndex = false
    private var activities: [SessionActivity] = []
    private var previewUntil = Date.distantPast
    private var progress = ProgressTracker()
    private var bubble: ProgressBubble!
    private var refreshTimer: Timer?

    private func refreshBubble() {
        let now = Date()
        var content = progress.content(at: now)
        activities = progress.activities(titles: titles)
        if content != nil, let id = progress.lastSessionID {
            content?.sessionName = activities.first(where: { $0.id == id })?.name ?? ""
        }
        if content != nil || tray.isShown { updateSessionTitles(at: now) }
        if content == nil && now < previewUntil {
            content = BubbleContent(kind: .active, title: "预览 · 正在读取文件", time: "已用 3 秒",
                                    detail: "这里会显示 Claude 最新的文字更新。", sessionName: "示例会话")
        }
        if !window.isVisible || preferences.fields.isEmpty { tray.close() }
        if tray.isShown { tray.update(activities) }
        window.setBell(count: preferences.fields.isEmpty ? 0 : activities.count, expanded: tray.isShown)
        bubble.present(tray.isShown ? nil : content, beside: window, preferences: preferences)
    }

    private func updateSessionTitles(at now: Date) {
        guard !readingIndex, now >= nextIndexRefresh else { return }
        readingIndex = true
        nextIndexRefresh = now.addingTimeInterval(4)
        let index = sessionIndex
        DispatchQueue.global(qos: .utility).async {
            var names: [String: String] = [:]
            for record in index.records() {
                guard let id = record.cliSessionId, names[id] == nil, let raw = record.title else { continue }
                let name = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !name.isEmpty { names[id] = name }
            }
            DispatchQueue.main.async { [weak self] in
                self?.titles = names
                self?.readingIndex = false
                self?.refreshBubble()
            }
        }
    }

    private func openSession(_ id: String?) {
        ClaudeCodeWindow.open(session: id)
        if let id = id { progress.opened(id) }
        refreshBubble()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide from Dock & Cmd-Tab. LSUIElement set programmatically since we ship
        // a single binary without an Info.plist app bundle.
        NSApp.setActivationPolicy(.accessory)

        window = PetWindow(scale: preferences.petSize.petScale)
        bubble = ProgressBubble()
        window.onDoubleClick = { [weak self] in
            self?.openSession(self?.progress.lastSessionID)
        }
        window.onBell = { [weak self] button in
            guard let self = self else { return }
            self.tray.toggle(from: button, activities: self.activities)
            self.refreshBubble()
        }
        tray.openSession = { [weak self] id in self?.openSession(id) }
        tray.didClose = { [weak self] in self?.refreshBubble() }
        preferences.didChange = { [weak self] in
            guard let self = self else { return }
            self.window.resizePet(to: self.preferences.petSize.petScale)
            self.window.contentView?.menu = self.preferences.menu()
            self.previewUntil = Date().addingTimeInterval(4)
            self.refreshBubble()
        }
        preferences.preview = { [weak self] in
            self?.previewUntil = Date().addingTimeInterval(4)
            self?.refreshBubble()
        }
        window.contentView?.menu = preferences.menu()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.refreshBubble()
        }
        refreshTimer?.tolerance = 0.08

        // Pick first available pet. If user prefers a specific one, ClawdexCLI
        // can send a "select" event over the socket later.
        let pets = PetLibrary.discover()
        if let first = pets.first {
            window.loadPet(first)
            NSLog("clawdex: loaded pet '\(first.0.displayName)' from \(first.1.deletingLastPathComponent().path)")
        } else {
            NSLog("clawdex: no pets found in ~/.codex/pets or ~/.clawdex/pets — install one with `npx petdex install <name>` or use the hatch-pet skill.")
        }

        machine = StateMachine { [weak self] row in
            guard let self = self else { return }
            self.window.setRow(self.progress.activeToolRow ?? row)
        }

        let sockPath = ProcessInfo.processInfo.environment["CLAWDEX_SOCK"]
            ?? (NSHomeDirectory() + "/.clawdex/sock")
        server = SocketServer(path: sockPath) { [weak self] line in
            self?.handleSocketLine(line)
        }
        do {
            try server.start()
            NSLog("clawdex: listening on \(sockPath)")
        } catch {
            NSLog("clawdex: failed to bind socket \(sockPath): \(error)")
        }

        window.wake()
        // Hello on first launch — routed through the state machine so it
        // properly returns to idle after the wave cycle. Direct setRow calls
        // would bypass the machine and leave us stuck.
        handleSocketLine(#"{"event":"startup","tool":"","row":3,"mode":"transient","ttl":0,"ts":0}"#)
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        server?.stop()
    }

    /// CLI commands are sent as JSON over the same socket as hook events. We
    /// dispatch known control verbs here, and forward everything else to the
    /// state machine.
    private func handleSocketLine(_ line: String) {
        if let data = line.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let verb = obj["control"] as? String {
            DispatchQueue.main.async { [weak self] in
                switch verb {
                case "wake": self?.window.wake()
                case "tuck": self?.window.tuck()
                case "select":
                    if let id = obj["id"] as? String {
                        let pets = PetLibrary.discover()
                        if let match = pets.first(where: { $0.0.id == id }) {
                            self?.window.loadPet(match)
                        }
                    }
                default: break
                }
                self?.refreshBubble()
            }
            return
        }
        guard let data = line.data(using: .utf8),
              let event = try? JSONDecoder().decode(HookEvent.self, from: data) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.progress.accept(event, now: Date())
            self.refreshBubble()
            if event.session == nil || event.session == self.progress.lastSessionID {
                self.machine.apply(event)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
