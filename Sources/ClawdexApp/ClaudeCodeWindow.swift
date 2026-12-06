import AppKit

/// The desktop index pairs a hook's CLI ID with the title and link shown in
/// Claude. Reuse decoded headers until the corresponding file changes.
final class DesktopSessionIndex {
    struct Record: Decodable {
        let sessionId: String
        let cliSessionId: String?
        let title: String?
        let isArchived: Bool?
        let lastActivityAt: Double?
        var link: URL { URL(string: "claude://claude.ai/epitaxy/")!.appendingPathComponent(sessionId) }
    }

    static let location = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    private struct Entry {
        let modified: Date?
        let size: Int?
        let record: Record?
    }
    private var cache: [URL: Entry] = [:]
    let root: URL
    init(root: URL = DesktopSessionIndex.location) { self.root = root }

    func records() -> [Record] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        func children(_ dir: URL, _ metadata: [URLResourceKey]? = nil) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: metadata,
                                                         options: .skipsHiddenFiles)) ?? []
        }
        var next: [URL: Entry] = [:]
        for user in children(root) where UUID(uuidString: user.lastPathComponent) != nil {
            for org in children(user) where UUID(uuidString: org.lastPathComponent) != nil {
                for file in children(org, keys) where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("local_") {
                    guard let values = try? file.resourceValues(forKeys: Set(keys)) else { continue }
                    if let old = cache[file], old.modified == values.contentModificationDate, old.size == values.fileSize {
                        next[file] = old
                        continue
                    }
                    guard let data = try? Data(contentsOf: file),
                          let record = try? JSONDecoder().decode(Record.self, from: data),
                          record.sessionId == file.deletingPathExtension().lastPathComponent,
                          UUID(uuidString: String(record.sessionId.dropFirst(6))) != nil else { continue }
                    next[file] = Entry(modified: values.contentModificationDate, size: values.fileSize,
                                       record: record.isArchived == true ? nil : record)
                }
            }
        }
        cache = next
        return next.values.compactMap { $0.record }.sorted {
            ($0.lastActivityAt ?? 0) > ($1.lastActivityAt ?? 0)
        }
    }
}

enum ClaudeCodeWindow {
    static func destination(for cliID: String?, index: URL) -> URL {
        let records = DesktopSessionIndex(root: index).records()
        let match = cliID.map { id in records.first { $0.cliSessionId == id } } ?? records.first
        return match?.link ?? URL(string: "claude://code/new")!
    }

    static func open(session: String?) {
        let index = DesktopSessionIndex.location
        DispatchQueue.global(qos: .userInitiated).async {
            let url = destination(for: session, index: index)
            DispatchQueue.main.async {
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
                else { NSSound.beep(); return }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, error in
                    if error != nil {
                        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                    }
                }
            }
        }
    }
}
