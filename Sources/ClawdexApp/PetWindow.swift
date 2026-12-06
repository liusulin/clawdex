import AppKit
import QuartzCore

/// Floating, draggable, all-spaces NSPanel that hosts the sprite layer.
///
/// The panel intercepts mouse events on the cell rectangle so the user can
/// grab the pet and drag it. While dragging, the displayed row is forced to
/// `running-right` / `running-left` based on horizontal motion direction;
/// the daemon-commanded row is restored on mouse-up.
final class PetWindow: NSPanel {
    private let spriteLayer = CALayer()
    private var atlasImage: CGImage?
    private var atlasRows = AnimationConstants.rows

    /// Row last requested by the state machine (the "intended" state).
    private var commandedRow: AnimationRow = .idle
    /// Row currently being rendered. Diverges from `commandedRow` while dragging.
    private var displayedRow: AnimationRow = .idle
    private var frameIdx: Int = 0
    private var frameTimer: Timer?

    private var isDragging = false
    var onDoubleClick: (() -> Void)?
    var onBell: ((NSButton) -> Void)?
    private let bell = NSButton()
    private var bellExpanded = false
    private var bellCount = -1
    private var bellAnchorWidth: CGFloat = 0

    @objc private func showActivity() { onBell?(bell) }

    func setBell(count: Int, expanded: Bool) {
        guard count != bellCount || expanded != bellExpanded || bellAnchorWidth != frame.width else { return }
        bellCount = count
        bellAnchorWidth = frame.width
        bell.isHidden = count == 0
        let countLabel = count > 1 ? String(count) : ""
        if bellExpanded != expanded || bell.image == nil {
            bell.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "bell.fill",
                                 accessibilityDescription: nil)
            bellExpanded = expanded
        }
        if bell.title != countLabel { bell.title = countLabel }
        let width: CGFloat = count > 1 ? max(38, bell.fittingSize.width) : 26
        bell.frame = NSRect(x: max(0, frame.width - width), y: 0, width: width, height: 24)
        bell.toolTip = expanded ? "收起会话列表" : "查看会话（" + String(count) + "）"
        bell.setAccessibilityLabel(bell.toolTip)
    }

    /// On-screen scale. 0.5 → pixel-perfect on Retina (1 source px = 1 native px).
    /// 1.0 → 2× pixel-doubled (still crisp via nearest-neighbor + contentsScale).
    init(scale: CGFloat) {
        let size = NSSize(width: AnimationConstants.cellWidth * scale,
                          height: AnimationConstants.cellHeight * scale)
        let frame = NSRect(origin: .zero, size: size)
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        // Mouse events are accepted so the cell rectangle is grabbable.
        // (Click-through outside the cell is preserved by the small footprint.)
        ignoresMouseEvents = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let origin = NSPoint(x: visible.maxX - size.width - 24,
                                 y: visible.minY + 24)
            setFrameOrigin(origin)
        }

        let host = PetView(frame: frame)
        host.petWindow = self
        host.toolTip = "双击打开 Claude Code，右键调整大小和显示内容"
        host.wantsLayer = true
        host.layer?.addSublayer(spriteLayer)
        contentView = host
        bell.bezelStyle = .rounded
        bell.controlSize = .small
        bell.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        bell.imagePosition = .imageLeading
        bell.target = self
        bell.action = #selector(showActivity)
        bell.isHidden = true
        host.addSubview(bell)

        spriteLayer.frame = frame
        spriteLayer.magnificationFilter = .nearest    // pixel-art crisp
        spriteLayer.minificationFilter = .nearest
        spriteLayer.contentsGravity = .resize         // we control the crop via contentsRect

        // Match the screen's native pixel density so nearest-neighbor doesn't
        // get blurred by the compositor's bilinear final scale.
        let backing = NSScreen.main?.backingScaleFactor ?? 2.0
        host.layer?.contentsScale = backing
        spriteLayer.contentsScale = backing
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func resizePet(to scale: CGFloat) {
        let size = NSSize(width: AnimationConstants.cellWidth * scale,
                          height: AnimationConstants.cellHeight * scale)
        guard frame.size != size else { return }
        let visible = screen?.visibleFrame ?? frame
        let x = max(visible.minX, min(frame.maxX - size.width, visible.maxX - size.width))
        let y = max(visible.minY, min(frame.minY, visible.maxY - size.height))
        setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.frame = NSRect(origin: .zero, size: size)
        CATransaction.commit()
    }

    // MARK: - Pet loading

    /// Returns false (and keeps the current pet) if the atlas can't be read.
    @discardableResult
    func loadPet(_ pet: (PetManifest, URL)) -> Bool {
        guard let img = NSImage(contentsOf: pet.1),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            NSLog("clawdex: failed to load atlas for \(pet.0.id) at \(pet.1.path)")
            return false
        }
        atlasImage = cg
        atlasRows = AnimationConstants.atlasRows(width: cg.width, height: cg.height)
        NSLog("clawdex: showing pet '\(pet.0.id)' (\(cg.width)x\(cg.height), \(AnimationConstants.columns)x\(atlasRows) grid)")
        spriteLayer.contents = cg
        applyFrame()
        return true
    }

    // MARK: - Row control

    /// Called by the state machine. Records the commanded row, but only
    /// applies it visually if we're not in the middle of a drag.
    func setRow(_ row: AnimationRow) {
        commandedRow = row
        if !isDragging {
            applyDisplayedRow(row)
        }
    }

    /// Called by the drag handler. Forces a running-direction row for the
    /// duration of the drag, ignoring whatever the state machine wants.
    func dragStarted() {
        isDragging = true
    }

    func dragMoved(stepDx: CGFloat) {
        guard isDragging else { return }
        // Hysteresis: ignore micro-jitter under 1 point.
        if abs(stepDx) < 1.0 { return }
        let row: AnimationRow = stepDx >= 0 ? .runningRight : .runningLeft
        applyDisplayedRow(row)
    }

    func dragEnded() {
        isDragging = false
        applyDisplayedRow(commandedRow)
    }

    private func applyDisplayedRow(_ row: AnimationRow) {
        guard row != displayedRow else { return }
        displayedRow = row
        frameIdx = 0
        applyFrame()
        scheduleNextFrame()
    }

    private func scheduleNextFrame() {
        frameTimer?.invalidate()
        let durations = displayedRow.frameDurationsMs
        let durMs = durations[frameIdx % durations.count]
        frameTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(durMs) / 1000.0,
                                          repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.frameIdx = (self.frameIdx + 1) % self.displayedRow.frameCount
            self.applyFrame()
            self.scheduleNextFrame()
        }
    }

    private func applyFrame() {
        guard atlasImage != nil else { return }
        let cw = 1.0 / CGFloat(AnimationConstants.columns)
        let ch = 1.0 / CGFloat(atlasRows)
        let col = CGFloat(frameIdx)
        let row = CGFloat(displayedRow.rawValue)
        let x = col * cw
        // CALayer unit-coords origin is bottom-left; spec rows are numbered top-down.
        let y = 1.0 - (row + 1) * ch
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.contentsRect = CGRect(x: x, y: y, width: cw, height: ch)
        CATransaction.commit()
    }

    // MARK: - Visibility

    func wake() { orderFrontRegardless() }
    func tuck() { orderOut(nil) }
}

/// Content view that turns mouse-down + drag into window-move events,
/// and feeds direction info back to the PetWindow so the sprite animates.
final class PetView: NSView {
    weak var petWindow: PetWindow?

    private var initialMouseLocation: NSPoint?
    private var initialWindowOrigin: NSPoint?
    private var lastMouseLocation: NSPoint?
    private var wantsOpenOnMouseUp = false

    /// Accept clicks even when the pet's window isn't key (it never is —
    /// it's a non-activating panel).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        wantsOpenOnMouseUp = false
        if event.modifierFlags.contains(.control), let menu = menu {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        guard let window = self.window else { return }
        wantsOpenOnMouseUp = event.clickCount == 2
        initialMouseLocation = NSEvent.mouseLocation
        initialWindowOrigin = window.frame.origin
        lastMouseLocation = NSEvent.mouseLocation
        petWindow?.dragStarted()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = self.window,
              let initialMouse = initialMouseLocation,
              let initialOrigin = initialWindowOrigin,
              let last = lastMouseLocation else { return }
        let current = NSEvent.mouseLocation

        // Move the window with the cursor.
        let dx = current.x - initialMouse.x
        let dy = current.y - initialMouse.y
        if hypot(dx, dy) > 3 { wantsOpenOnMouseUp = false }
        window.setFrameOrigin(NSPoint(x: initialOrigin.x + dx, y: initialOrigin.y + dy))

        // Tell the pet which direction we're going right now.
        petWindow?.dragMoved(stepDx: current.x - last.x)
        lastMouseLocation = current
    }

    override func mouseUp(with event: NSEvent) {
        initialMouseLocation = nil
        initialWindowOrigin = nil
        lastMouseLocation = nil
        petWindow?.dragEnded()
        if wantsOpenOnMouseUp { petWindow?.onDoubleClick?() }
        wantsOpenOnMouseUp = false
    }
}
