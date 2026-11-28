import AppKit
import ApplicationServices
import CoreGraphics
import ServiceManagement

@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private let screenStatus = NSImageView()
    private let screenButton = NSButton(title: "Grant", target: nil, action: nil)
    private let axStatus = NSImageView()
    private let axButton = NSButton(title: "Grant", target: nil, action: nil)
    private let loginCheckbox = NSButton(checkboxWithTitle: "Launch at Login", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)

    private var pollTimer: Timer?
    private var hasScreen = false
    private var hasAX = false
    private var hasRequestedScreenRecording = false

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 248),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "NotchBar Setup"
        win.level = .floating
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        win.delegate = self
        buildUI(in: win)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func showAndPoll() {
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshStatus()
        startPolling()
    }

    func windowWillClose(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func buildUI(in win: NSWindow) {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 18, right: 22)
        root.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 44),
            iconView.heightAnchor.constraint(equalToConstant: 44),
        ])

        let titleLabel = NSTextField(labelWithString: "NotchBar")
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        header.addArrangedSubview(iconView)
        header.addArrangedSubview(titleLabel)
        root.addArrangedSubview(header)

        screenButton.target = self
        screenButton.action = #selector(grantScreenRecording)
        screenButton.bezelStyle = .rounded
        screenButton.controlSize = .small

        axButton.target = self
        axButton.action = #selector(grantAccessibility)
        axButton.bezelStyle = .rounded
        axButton.controlSize = .small

        let screenRow = makePermissionRow(title: "Screen Recording", statusView: screenStatus, button: screenButton)
        let axRow = makePermissionRow(title: "Accessibility", statusView: axStatus, button: axButton)
        root.addArrangedSubview(screenRow)
        root.addArrangedSubview(axRow)
        screenRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -44).isActive = true
        axRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -44).isActive = true

        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLaunchAtLogin)
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        root.addArrangedSubview(loginCheckbox)

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        doneButton.target = self
        doneButton.action = #selector(closeSetup)
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(doneButton)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -44).isActive = true

        let content = NSView()
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        win.contentView = content
    }

    private func makePermissionRow(title: String, statusView: NSImageView, button: NSButton) -> NSStackView {
        statusView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusView.widthAnchor.constraint(equalToConstant: 18),
            statusView.heightAnchor.constraint(equalToConstant: 18),
        ])

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .medium)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [statusView, label, spacer, button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStatus()
            }
        }
    }

    private func refreshStatus() {
        let prevAX = hasAX
        let prevScreen = hasScreen
        hasAX = AXIsProcessTrusted()
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off

        if CGPreflightScreenCaptureAccess() {
            hasScreen = true
            applyStatusUI()
            if (!prevAX && hasAX) || (!prevScreen && hasScreen) {
                bringToFront()
            }
            return
        }

        // Only probe ScreenCaptureKit after the user explicitly clicked Grant (and after
        // they leave System Settings), so we never pop macOS's prompt prematurely.
        let settingsFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
        if hasRequestedScreenRecording && !settingsFrontmost {
            Task { @MainActor [weak self] in
                let screenOK = await StatusItemScanner.hasScreenRecordingAccess()
                guard let self else { return }
                let gained = !self.hasScreen && screenOK
                self.hasScreen = screenOK
                self.applyStatusUI()
                if gained || (!prevAX && self.hasAX) {
                    self.bringToFront()
                }
            }
        } else {
            applyStatusUI()
            if !prevAX && hasAX {
                bringToFront()
            }
        }
    }

    private func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func applyStatusUI() {
        setStatusIcon(screenStatus, granted: hasScreen)
        screenButton.isHidden = hasScreen

        setStatusIcon(axStatus, granted: hasAX)
        axButton.isHidden = hasAX

        doneButton.title = (hasScreen && hasAX) ? "Done" : "Close"
    }

    private func setStatusIcon(_ view: NSImageView, granted: Bool) {
        let name = granted ? "checkmark.circle.fill" : "circle.dashed"
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: granted ? "Granted" : "Required")
        view.contentTintColor = granted ? .systemGreen : .secondaryLabelColor
    }

    @objc private func grantScreenRecording() {
        hasRequestedScreenRecording = true
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func grantAccessibility() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if loginCheckbox.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
    }

    @objc private func closeSetup() {
        close()
    }
}
