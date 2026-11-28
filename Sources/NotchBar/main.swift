import AppKit
import ApplicationServices
import CoreGraphics
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var triggerPanel: NotchTriggerPanel!
    private let barPanel = NotchBarPanel()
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
        guard let (_, geometry) = StatusItemScanner.findNotchedScreen() else { return }
        currentGeometry = geometry
        triggerPanel.attach(to: geometry)

        let multiDisplay = NSScreen.screens.count > 1 && AXIsProcessTrusted()
        if multiDisplay {
            focusNotchedMenuBar(on: geometry)
        }

        isOpen = true
        triggerPanel.isBarOpen = true

        Task { @MainActor [weak self] in
            if multiDisplay {
                // Give WindowServer a moment to switch the active menu bar to the notched display.
                try? await Task.sleep(for: .milliseconds(120))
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
                }
            )
        }
    }

    /// Clicks the empty menu bar strip just left of the notch so macOS moves active menu-bar
    /// focus to the notched display, then restores the pointer via the same event queue (FIFO)
    /// to avoid CGWarpMouseCursorPosition's 250ms mouse-freeze suppression interval.
    private func focusNotchedMenuBar(on geometry: NotchGeometry) {
        let original = CGEvent(source: nil)?.location
        let point = CGPoint(x: geometry.notchRect.minX - 4, y: geometry.cgTopY + 6)
        guard let src = CGEventSource(stateID: .hidSystemState) else { return }
        src.localEventsSuppressionInterval = 0

        guard let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { return }

        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        if let original,
           let restore = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: original, mouseButton: .left) {
            restore.post(tap: .cghidEventTap)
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
