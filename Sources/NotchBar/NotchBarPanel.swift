import AppKit
import CoreGraphics

@MainActor
final class NotchBarPanel: NSPanel {
    private let effectView = NSVisualEffectView()
    private let stackView = NSStackView()
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var localKeyMonitor: Any?
    private weak var triggerWindow: NSWindow?
    private var onDismiss: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 38),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 10
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 4
        stackView.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        stackView.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: effectView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])

        contentView = effectView
    }

    func show(
        items: [HiddenStatusItem],
        below geometry: NotchGeometry,
        anchorBottomY: CGFloat,
        triggerWindow: NSWindow?,
        needsScreenRecording: Bool,
        onSelect: @escaping (HiddenStatusItem) -> Void,
        onRequestScreenRecording: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.triggerWindow = triggerWindow
        self.onDismiss = onDismiss
        rebuildContent(
            items: items,
            needsScreenRecording: needsScreenRecording,
            onSelect: onSelect,
            onRequestScreenRecording: onRequestScreenRecording
        )

        let fitting = stackView.fittingSize
        let width = max(geometry.notchRect.width, fitting.width)
        let height = max(36, fitting.height)

        var x = geometry.notchRect.midX - width / 2
        let minX = geometry.screenFrame.minX + 8
        let maxX = geometry.screenFrame.maxX - width - 8
        x = min(max(x, minX), maxX)
        let y = anchorBottomY - height - 4

        setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded()), display: true)
        orderFrontRegardless()
        installMonitors()
    }

    func dismiss() {
        removeMonitors()
        orderOut(nil)
        let callback = onDismiss
        onDismiss = nil
        callback?()
    }

    private func rebuildContent(
        items: [HiddenStatusItem],
        needsScreenRecording: Bool,
        onSelect: @escaping (HiddenStatusItem) -> Void,
        onRequestScreenRecording: @escaping () -> Void
    ) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if needsScreenRecording {
            let btn = NSButton(title: "Grant Screen Recording", target: nil, action: nil)
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.action = #selector(ActionTarget.fire)
            let target = ActionTarget(onRequestScreenRecording)
            btn.target = target
            objc_setAssociatedObject(btn, &ActionTarget.assocKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            stackView.addArrangedSubview(btn)
            return
        }

        if items.isEmpty {
            let label = NSTextField(labelWithString: "No hidden items")
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = .secondaryLabelColor
            stackView.addArrangedSubview(label)
            return
        }

        for item in items {
            let button = NotchBarItemButton(item: item) { [weak self] in
                self?.dismiss()
                onSelect(item)
            }
            stackView.addArrangedSubview(button)
        }
    }

    private func installMonitors() {
        removeMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.dismiss()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window != self && event.window != self.triggerWindow {
                self.dismiss()
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.dismiss()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }
}

@MainActor
private final class NotchBarItemButton: NSButton {
    private let onClick: () -> Void
    private var tracking: NSTrackingArea?

    init(item: HiddenStatusItem, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)

        isBordered = false
        title = ""
        toolTip = item.displayName
        wantsLayer = true
        layer?.cornerRadius = 6
        target = self
        action = #selector(handleClick)

        if let img = item.image {
            image = img
            imageScaling = .scaleProportionallyDown
            widthAnchor.constraint(equalToConstant: max(28, item.window.frame.width)).isActive = true
            heightAnchor.constraint(equalToConstant: max(26, item.window.frame.height)).isActive = true
        } else {
            title = String(item.displayName.prefix(12))
            font = .systemFont(ofSize: 11, weight: .medium)
            contentTintColor = .labelColor
            heightAnchor.constraint(equalToConstant: 26).isActive = true
        }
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
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    @objc private func handleClick() {
        onClick()
    }
}

private final class ActionTarget: NSObject {
    nonisolated(unsafe) static var assocKey: UInt8 = 0
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func fire() { block() }
}
