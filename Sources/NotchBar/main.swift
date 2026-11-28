import AppKit
import ApplicationServices
import CoreGraphics
import ServiceManagement

@MainActor
private final class ScreenFocusWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        // Intentionally omit .canJoinAllSpaces and .nonactivatingPanel so making this window key
        // switches macOS's active Space/menu bar to the notched display.
    }

    func focus(screen: NSScreen) {
        setFrameOrigin(NSPoint(x: screen.frame.midX, y: screen.frame.midY))
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var triggerPanel: NotchTriggerPanel!
    private let barPanel = NotchBarPanel()
    private let focusWindow = ScreenFocusWindow()
    private lazy var onboarding = OnboardingWindowController()
    private var currentGeometry: NotchGeometry?
    private var isOpen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        triggerPanel = NotchTriggerPanel(
            onToggle: { [weak self] in self?.toggleBar() },
            onContextMenu: { [weak self] event, view in self?.showContextMenu(event: event, view: view) }
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        updateTriggerPlacement()
        checkOnboardingOnLaunch()
    }

    @objc private func screensChanged() {
        if isOpen { barPanel.dismiss() }
        updateTriggerPlacement()
    }

    private func updateTriggerPlacement() {
        if let (_, geometry) = StatusItemScanner.findNotchedScreen() {
            currentGeometry = geometry
            triggerPanel.attach(to: geometry)
        } else {
            currentGeometry = nil
            triggerPanel.orderOut(nil)
        }
    }

    private func checkOnboardingOnLaunch() {
        // Use CGPreflightScreenCaptureAccess() here so launch never triggers macOS's
        // Screen Recording system dialog before the user clicks Grant.
        let screenOK = CGPreflightScreenCaptureAccess()
        let axOK = AXIsProcessTrusted()
        if !screenOK || !axOK {
            onboarding.showAndPoll()
        }
    }

    private func toggleBar() {
        if isOpen {
            barPanel.dismiss()
            return
        }
        guard let (screen, geometry) = StatusItemScanner.findNotchedScreen() else { return }
        currentGeometry = geometry
        triggerPanel.attach(to: geometry)

        let needsDisplayFocus = (NSScreen.main != screen)
        if needsDisplayFocus {
            focusWindow.focus(screen: screen)
        }

        isOpen = true
        triggerPanel.isBarOpen = true

        Task { @MainActor [weak self] in
            if needsDisplayFocus {
                // Give WindowServer a moment to un-dim the notched display's menu bar before capturing.
                try? await Task.sleep(for: .milliseconds(100))
            }
            let scan = await StatusItemScanner.scanHiddenItems(on: geometry)
            guard let self, self.isOpen else { return }
            self.barPanel.show(
                items: scan.items,
                below: geometry,
                anchorBottomY: self.triggerPanel.bottomY,
                triggerWindow: self.triggerPanel,
                needsScreenRecording: scan.needsScreenRecording,
                onSelect: { [weak self] item in
                    if !StatusItemScanner.pressItem(item) && !AXIsProcessTrusted() {
                        self?.onboarding.showAndPoll()
                    }
                },
                onRequestScreenRecording: { [weak self] in
                    self?.barPanel.dismiss()
                    self?.onboarding.showAndPoll()
                },
                onDismiss: { [weak self] in
                    self?.isOpen = false
                    self?.triggerPanel.isBarOpen = false
                    self?.focusWindow.orderOut(nil)
                }
            )
        }
    }

    private func showContextMenu(event: NSEvent, view: NSView) {
        if isOpen { barPanel.dismiss() }

        let menu = NSMenu()
        let perms = NSMenuItem(title: "Permissions…", action: #selector(openOnboarding), keyEquivalent: "")
        perms.target = self
        menu.addItem(perms)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit NotchBar", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func openOnboarding() {
        onboarding.showAndPoll()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {}
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

if CommandLine.arguments.contains("--self-test") {
    StatusItemLogic.runSelfCheck()
    print("NotchBar self-check passed.")
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
