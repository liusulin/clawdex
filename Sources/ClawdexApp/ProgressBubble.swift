import AppKit

/// Separate click-through panel keeps the draggable pet's hit area unchanged.
final class ProgressBubble: NSPanel {
    private let session = NSTextField(labelWithString: "")
    private let headline = NSTextField(labelWithString: "")
    private let elapsed = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let dot = NSView()
    private var previous: BubbleContent?
    private var previousSize: OverlaySize?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 290, height: 40),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let backdrop = NSVisualEffectView()
        backdrop.material = .popover
        backdrop.state = .active
        backdrop.blendingMode = .behindWindow
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 13
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true
        contentView = backdrop
        session.lineBreakMode = .byTruncatingTail
        session.cell?.usesSingleLineMode = true
        headline.lineBreakMode = .byTruncatingTail
        headline.cell?.usesSingleLineMode = true
        elapsed.textColor = .secondaryLabelColor
        elapsed.alignment = .right
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byTruncatingTail
        dot.wantsLayer = true
        for view in [dot, session, headline, elapsed, detail] { backdrop.addSubview(view) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present(_ content: BubbleContent?, beside pet: NSWindow, preferences: DisplayPreferences) {
        let fields = preferences.fields
        let value = content.map {
            BubbleContent(kind: $0.kind, title: fields.contains(.operation) ? $0.title : "",
                          time: fields.contains(.duration) ? $0.time : "",
                          detail: fields.contains(.message) ? $0.detail : "",
                          sessionName: fields.contains(.session) ? $0.sessionName : "")
        }
        guard pet.isVisible, let value = value,
              !value.sessionName.isEmpty || !value.title.isEmpty || !value.time.isEmpty || !value.detail.isEmpty else {
            if isVisible { orderOut(nil) }
            previous = nil
            return
        }
        if previous != value || previousSize != preferences.bubbleSize {
            layout(value, size: preferences.bubbleSize)
            previous = value
            previousSize = preferences.bubbleSize
        }
        let visible = (pet.screen ?? NSScreen.main)?.visibleFrame ?? pet.frame
        var y = pet.frame.maxY + 2
        if y + frame.height > visible.maxY { y = pet.frame.minY - frame.height - 2 }
        let x = max(visible.minX + 4, min(pet.frame.maxX - frame.width, visible.maxX - frame.width - 4))
        let origin = NSPoint(x: x, y: max(visible.minY + 4, y))
        if frame.origin != origin { setFrameOrigin(origin) }
        if !isVisible { orderFrontRegardless() }
    }

    private func layout(_ value: BubbleContent, size: OverlaySize) {
        let scale = size.bubbleScale
        let hasSession = !value.sessionName.isEmpty
        session.font = .systemFont(ofSize: max(12, 14 * scale), weight: .semibold)
        session.stringValue = value.sessionName
        session.isHidden = !hasSession
        headline.font = .systemFont(ofSize: max(11, 13 * scale), weight: hasSession ? .regular : .semibold)
        elapsed.font = .monospacedDigitSystemFont(ofSize: max(10, 11 * scale), weight: .regular)
        detail.font = .systemFont(ofSize: max(11, 12 * scale))
        headline.stringValue = value.title
        elapsed.stringValue = value.time
        detail.stringValue = value.detail
        title = [value.sessionName, value.title, value.time, value.detail].filter { !$0.isEmpty }.joined(separator: " · ")
        let color: NSColor
        switch value.kind {
        case .active: color = .systemBlue
        case .waiting: color = .systemOrange
        case .done: color = .systemGreen
        case .failed: color = .systemRed
        }
        dot.layer?.backgroundColor = color.cgColor
        let inset = ceil(13 * scale)
        let gap = ceil(5 * scale)
        let diameter = ceil(6 * scale)
        let labelX = inset + diameter + gap
        let hasHeader = !value.title.isEmpty || !value.time.isEmpty
        let hasDetail = !value.detail.isEmpty
        let headerHeight = hasHeader ? ceil(max(headline.intrinsicContentSize.height,
                                               elapsed.intrinsicContentSize.height)) : 0
        let clockWidth = value.time.isEmpty ? 0 : ceil(elapsed.intrinsicContentSize.width + 2)
        let maxWidth = ceil(290 * scale)
        let clockOnly = !hasSession && !hasDetail && value.title.isEmpty
        let width = clockOnly ? min(maxWidth, labelX + clockWidth + inset) : maxWidth
        let bodyX = hasSession || hasHeader ? inset : labelX
        let bodyWidth = width - bodyX - inset
        let bodyHeight = hasDetail ? min(ceil((detail.font?.pointSize ?? 12) * 3.1),
            ceil(detail.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: bodyWidth, height: 100)).height ?? 16)) : 0
        let paddingY = ceil(9 * scale)
        let nameHeight = hasSession ? ceil(session.intrinsicContentSize.height) : 0
        let nameBand = nameHeight + (hasSession && (hasHeader || hasDetail) ? gap : 0)
        let height = nameBand + 2 * paddingY + headerHeight + (hasHeader && hasDetail ? gap : 0) + bodyHeight
        setContentSize(NSSize(width: width, height: height))
        let nameY = height - paddingY - nameHeight
        session.frame = NSRect(x: labelX, y: nameY, width: width - inset - labelX, height: nameHeight)
        let headerY = height - nameBand - paddingY - headerHeight
        let dotY = hasSession ? nameY + (nameHeight - diameter) / 2 : hasHeader ? headerY + (headerHeight - diameter) / 2 : height - paddingY - diameter - 3
        dot.frame = NSRect(x: inset, y: dotY, width: diameter, height: diameter)
        dot.layer?.cornerRadius = diameter / 2
        elapsed.frame = NSRect(x: width - inset - clockWidth, y: headerY, width: clockWidth, height: headerHeight)
        let titleEnd = clockWidth > 0 ? elapsed.frame.minX - gap : width - inset
        let headlineX = hasSession ? inset : labelX
        headline.frame = NSRect(x: headlineX, y: headerY, width: max(0, titleEnd - headlineX), height: headerHeight)
        detail.frame = NSRect(x: bodyX, y: paddingY, width: bodyWidth, height: bodyHeight)
        headline.isHidden = value.title.isEmpty
        elapsed.isHidden = value.time.isEmpty
        detail.isHidden = !hasDetail
    }
}
