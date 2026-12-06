import AppKit

/// System popover anchors the session list to the bell on any display. Each
/// row keeps its own session ID, even when several conversations share a name.
final class ActivityTray: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let scroll = NSScrollView()
    private let stack = TopAlignedStack()
    private var rows: [SessionActivity] = []
    var openSession: ((String) -> Void)?
    var didClose: (() -> Void)?
    var isShown: Bool { popover.isShown }

    override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let vc = NSViewController()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        stack.orientation = .vertical
        stack.spacing = 1
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)
        scroll.documentView = stack
        vc.view = scroll
        popover.contentViewController = vc
    }

    func toggle(from button: NSButton, activities: [SessionActivity]) {
        if isShown { close(); return }
        guard !activities.isEmpty else { return }
        update(activities)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    func update(_ activities: [SessionActivity]) {
        guard !activities.isEmpty else { rows = []; close(); return }
        guard activities != rows else { return }
        rows = activities
        let offset = scroll.contentView.bounds.origin
        for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
        for row in rows {
            let item = ActivityRow(row, target: self, action: #selector(openRow(_:)))
            stack.addArrangedSubview(item)
        }
        let fullHeight = CGFloat(rows.count * 47 + 9)
        stack.frame = NSRect(x: 0, y: 0, width: 252, height: fullHeight)
        popover.contentSize = NSSize(width: 252, height: min(fullHeight, 244))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, offset.y), max(0, fullHeight - 244))))
    }

    func close() { if popover.isShown { popover.performClose(nil) } }
    func popoverDidClose(_ notification: Notification) { didClose?() }

    @objc private func openRow(_ row: ActivityRow) {
        close()
        openSession?(row.sessionID)
    }
}

private final class TopAlignedStack: NSStackView {
    override var isFlipped: Bool { true }
}

private final class ActivityRow: NSButton {
    let sessionID: String

    init(_ row: SessionActivity, target: AnyObject, action: Selector) {
        sessionID = row.id
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        alignment = .left
        setButtonType(.momentaryChange)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let name = row.name.components(separatedBy: .newlines).joined(separator: " ")
        let caption = NSMutableAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        let color: NSColor
        switch row.kind {
        case .active: color = .systemBlue
        case .waiting: color = .systemOrange
        case .failed: color = .systemRed
        case .done: color = .systemGreen
        }
        caption.append(NSAttributedString(string: "\n" + row.kind.name, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: color]))
        attributedTitle = caption
        toolTip = name
        setAccessibilityLabel(name + "，" + row.kind.name)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 240),
                                     heightAnchor.constraint(equalToConstant: 46)])
    }

    required init?(coder: NSCoder) { fatalError("Use init(_:target:action:)") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
