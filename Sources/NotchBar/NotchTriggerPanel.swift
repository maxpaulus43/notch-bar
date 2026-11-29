import AppKit

@MainActor
final class NotchTriggerPanel: NSPanel {
    private let tabView = NotchTabView()

    var isBarOpen: Bool = false {
        didSet { tabView.isOpen = isBarOpen }
    }

    init(onToggle: @escaping () -> Void, onContextMenu: @escaping (NSEvent, NSView) -> Void) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 32, height: 12),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .statusBar
        // Omit .fullScreenAuxiliary so the tab stays hidden in fullscreen Spaces.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false

        tabView.onToggle = onToggle
        tabView.onContextMenu = onContextMenu
        contentView = tabView
    }

    /// Bottom Y coordinate of the tab in Cocoa global coordinates (used to position the bar right below it).
    var bottomY: CGFloat { frame.minY }

    func attach(to geometry: NotchGeometry) {
        let width: CGFloat = 32
        let height: CGFloat = 12
        let x = (geometry.notchRect.midX - width / 2).rounded()
        // Overlap 1pt into the notch bottom so there is no hairline gap.
        let y = (geometry.notchRect.minY - height + 1).rounded()
        setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        orderFrontRegardless()
    }
}

@MainActor
private final class NotchTabView: NSView {
    var onToggle: (() -> Void)?
    var onContextMenu: ((NSEvent, NSView) -> Void)?
    var isOpen: Bool = false {
        didSet { needsDisplay = true }
    }

    private var isHovered = false {
        didSet { needsDisplay = true }
    }
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "Show hidden menu bar items (right-click for options)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onToggle?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu?(event, self)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r: CGFloat = 6
        let b = bounds
        let path = NSBezierPath()
        // Flat top flush with the notch, softly rounded bottom corners.
        path.move(to: NSPoint(x: b.minX, y: b.maxY))
        path.line(to: NSPoint(x: b.maxX, y: b.maxY))
        path.line(to: NSPoint(x: b.maxX, y: b.minY + r))
        path.appendArc(withCenter: NSPoint(x: b.maxX - r, y: b.minY + r), radius: r, startAngle: 0, endAngle: 270, clockwise: true)
        path.line(to: NSPoint(x: b.minX + r, y: b.minY))
        path.appendArc(withCenter: NSPoint(x: b.minX + r, y: b.minY + r), radius: r, startAngle: 270, endAngle: 180, clockwise: true)
        path.close()

        let bgAlpha: CGFloat = (isHovered || isOpen) ? 0.94 : 0.72
        NSColor.black.withAlphaComponent(bgAlpha).setFill()
        path.fill()

        // Crisp 7x3.5 chevron centered in the tab.
        let chevron = NSBezierPath()
        let cx = b.midX
        let cy = b.midY - 0.5
        let dx: CGFloat = 3.5
        let dy: CGFloat = 1.8
        if isOpen {
            chevron.move(to: NSPoint(x: cx - dx, y: cy - dy))
            chevron.line(to: NSPoint(x: cx, y: cy + dy))
            chevron.line(to: NSPoint(x: cx + dx, y: cy - dy))
        } else {
            chevron.move(to: NSPoint(x: cx - dx, y: cy + dy))
            chevron.line(to: NSPoint(x: cx, y: cy - dy))
            chevron.line(to: NSPoint(x: cx + dx, y: cy + dy))
        }
        chevron.lineWidth = 1.4
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round

        let fgAlpha: CGFloat = (isHovered || isOpen) ? 0.95 : 0.45
        NSColor.white.withAlphaComponent(fgAlpha).setStroke()
        chevron.stroke()
    }
}
