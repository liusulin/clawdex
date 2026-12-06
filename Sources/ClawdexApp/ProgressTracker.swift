import Foundation

struct HookEvent: Decodable {
    let event: String
    let session: String?
    let call: String?
    let tool: String?
    let label: String?
    let text: String?
    let row: Int?
    let mode: String?
    let ttl: Int?
    var project: String? = nil
    var sessionTitle: String? = nil
}

struct BubbleContent: Equatable {
    enum Kind: Int {
        case waiting, failed, done, active

        var name: String {
            switch self {
            case .waiting: return "等你回应"
            case .failed: return "遇到问题"
            case .done: return "已完成"
            case .active: return "运行中"
            }
        }
    }
    let kind: Kind
    let title: String
    let time: String
    let detail: String
    var sessionName = ""
}

struct SessionActivity: Equatable {
    let id: String
    let name: String
    let kind: BubbleContent.Kind
}

struct ProgressTracker {
    private struct Operation {
        let id: String
        let title: String
        let row: Int
        let start: Date
    }

    private struct Session {
        let start: Date
        var touched: Date
        var project = ""
        var hookTitle = ""
        var opening = false
        var title = "Claude 正在思考"
        var detail = ""
        var kind = BubbleContent.Kind.active
        var tools: [Operation] = []
        var lastToolDuration: TimeInterval?
        var finished: Date?
        var waiting = false

        init(now: Date) { start = now; touched = now }
    }

    private var sessions: [String: Session] = [:]
    private var focus: String?
    private(set) var lastSessionID: String?

    var activeToolRow: AnimationRow? {
        guard let id = focus, let s = sessions[id], !s.waiting, let op = s.tools.last else { return nil }
        return AnimationRow(rawValue: op.row)
    }

    mutating func accept(_ e: HookEvent, now: Date) {
        let id = e.session ?? "local"
        if e.event == "SessionEnd" {
            // Stop normally precedes SessionEnd. Keep its short completion message.
            if sessions[id]?.finished == nil { sessions.removeValue(forKey: id) }
            return
        }
        if e.event == "SubagentStop" || e.event == "heartbeat" ||
            e.tool == "mcp__ccd_turn__wrap_up" { return }
        var s = sessions[id] ?? Session(now: now)
        if s.finished != nil && !s.opening && !["SessionStart", "UserPromptSubmit"].contains(e.event) { return }
        if s.opening {
            s.opening = false
            s.finished = nil
        }
        let project = e.project ?? s.project
        let hookTitle = e.sessionTitle ?? s.hookTitle
        switch e.event {
        case "SessionStart", "UserPromptSubmit":
            s = Session(now: now)
            if e.event == "SessionStart" {
                s.opening = true
                s.title = "Claude Code 会话已开启"
                s.finished = now
            }
            focus = id
        case "MessageDisplay":
            guard let text = e.text, !text.isEmpty else { return }
            s.detail = text
            if s.tools.isEmpty {
                s.waiting = false
                s.kind = .active
                s.title = "Claude 正在回复"
                s.lastToolDuration = nil
            }
        case "PreToolUse":
            let key = e.call ?? e.tool ?? "tool"
            s.waiting = ["AskUserQuestion", "ExitPlanMode"].contains(e.tool ?? "")
            s.kind = s.waiting ? .waiting : .active
            if s.waiting { s.title = "等待你回应" }
            s.lastToolDuration = nil
            if !s.tools.contains(where: { $0.id == key }) {
                s.tools.append(Operation(id: key, title: e.label ?? "正在调用工具", row: e.row ?? 7, start: now))
            }
        case "PostToolUse", "PostToolUseFailure":
            let key = e.call ?? e.tool ?? "tool"
            guard let index = s.tools.firstIndex(where: { $0.id == key }) else { return }
            let finished = s.tools.remove(at: index)
            s.waiting = false
            s.lastToolDuration = now.timeIntervalSince(finished.start)
            s.kind = e.event == "PostToolUseFailure" ? .failed : .active
            s.title = e.event == "PostToolUseFailure" ? "操作失败" : "操作已完成"
        case "Notification", "PermissionRequest":
            s.waiting = true
            s.kind = .waiting
            s.title = "Claude 正在等待"
            if let text = e.text, !text.isEmpty { s.detail = text }
        case "PreCompact":
            s.title = "正在整理上下文"
        case "Stop", "StopFailure":
            s.tools.removeAll()
            s.waiting = false
            s.lastToolDuration = nil
            s.finished = now
            s.kind = e.event == "Stop" ? .done : .failed
            s.title = e.event == "Stop" ? "本轮已完成" : "本轮已中断"
            if let text = e.text, !text.isEmpty { s.detail = text }
        default: return
        }
        s.project = project
        s.hookTitle = hookTitle
        s.touched = now
        sessions[id] = s
        if focus.flatMap({ sessions[$0] })?.finished != nil || focus == nil { focus = id }
    }

    private func ordered(_ ids: [String]) -> [String] {
        ids.sorted { left, right in
            guard let a = sessions[left], let b = sessions[right] else { return left < right }
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            if a.opening != b.opening { return !a.opening }
            if a.touched != b.touched { return a.touched > b.touched }
            return left < right
        }
    }

    func activities(titles: [String: String]) -> [SessionActivity] {
        let values = ordered(Array(sessions.keys)).compactMap { id -> SessionActivity? in
            guard let s = sessions[id] else { return nil }
            let title = [titles[id] ?? "", s.hookTitle].first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let name = title ?? ((s.project.isEmpty ? "Claude Code" : s.project) + " · " + id.prefix(8))
            return SessionActivity(id: id, name: name, kind: s.kind)
        }
        let counts = Dictionary(grouping: values, by: { $0.name })
        return values.map { row in
            guard (counts[row.name]?.count ?? 0) > 1 else { return row }
            return SessionActivity(id: row.id, name: row.name + " · " + row.id.prefix(8), kind: row.kind)
        }
    }

    mutating func opened(_ id: String) {
        if sessions[id]?.finished != nil { sessions.removeValue(forKey: id) }
        lastSessionID = id
    }

    mutating func content(at now: Date) -> BubbleContent? {
        sessions = sessions.filter { _, s in
            if s.opening { return now.timeIntervalSince(s.start) < 9 }
            return now.timeIntervalSince(s.touched) < 24 * 3600
        }
        // Completed activities remain in the bell tray, but stop taking the
        // floating bubble away from running work after its completion notice.
        let recent = sessions.keys.filter { id in
            guard let end = sessions[id]?.finished else { return true }
            return now.timeIntervalSince(end) < 9
        }
        focus = ordered(Array(recent)).first
        guard let id = focus, let s = sessions[id] else { return nil }
        lastSessionID = id
        let op = s.tools.last
        let title = (s.waiting ? nil : op?.title) ?? s.title
        let duration = op.map { now.timeIntervalSince($0.start) } ?? s.lastToolDuration ??
            (s.finished ?? now).timeIntervalSince(s.start)
        let seconds = max(0, Int(duration))
        let time = seconds < 60 ? "\(seconds) 秒" : "\(seconds / 60) 分 \(seconds % 60) 秒"
        let fixed = s.finished != nil || (op == nil && s.lastToolDuration != nil)
        return BubbleContent(kind: s.waiting ? .waiting : (op != nil ? .active : s.kind),
                             title: title, time: (fixed ? "用时 " : "已用 ") + time, detail: s.detail)
    }
}
