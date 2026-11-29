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
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )

        updateTriggerPlacement()
        checkOnboardingOnLaunch()
    }

    @objc private func screensChanged() {
        if isOpen { barPanel.dismiss() }
        updateTriggerPlacement()
    }

    @objc private func spaceChanged() {
        if isOpen { barPanel.dismiss() }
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

        // Match native macOS menu-bar behavior: if another monitor is focused,
        // first click focuses the notched monitor and second click opens the bar.
        if NSScreen.screens.count > 1 && !isNotchedDisplayFocused(geometry) {
            focusNotchedDisplay(geometry)
            return
        }

        isOpen = true
        triggerPanel.isBarOpen = true

        Task { @MainActor [weak self] in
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

    private func isNotchedDisplayFocused(_ geometry: NotchGeometry) -> Bool {
        guard let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return true }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let frontWin = list.first(where: {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == frontPID &&
            ($0[kCGWindowLayer as String] as? Int) == 0
        }),
              let boundsDict = frontWin[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: boundsDict)
        else { return true }
        return StatusItemLogic.isWindow(frame, on: geometry)
    }

    private func focusNotchedDisplay(_ geometry: NotchGeometry) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []

        // Activate the topmost regular window already on the notched display (zero cursor movement).
        for win in list {
            guard (win[kCGWindowLayer as String] as? Int) == 0,
                  let pid = win[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  let boundsDict = win[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict),
                  frame.width > 50, frame.height > 50,
                  StatusItemLogic.isWindow(frame, on: geometry)
            else { continue }

            if pid == NSWorkspace.shared.frontmostApplication?.processIdentifier {
                raiseAXWindow(pid: pid, matching: frame)
            } else {
                NSRunningApplication(processIdentifier: pid)?.activate()
            }
            return
        }

        // Fallback if the notched display has no open windows: click empty menu bar space once.
        let original = CGEvent(source: nil)?.location
        let point = CGPoint(x: geometry.notchRect.minX - 4, y: geometry.cgTopY + 6)
        if let src = CGEventSource(stateID: .hidSystemState),
           let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
           let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            if let original {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) {
                    CGWarpMouseCursorPosition(original)
                    CGAssociateMouseAndMouseCursorPosition(1)
                }
            }
        }
    }

    private func raiseAXWindow(pid: pid_t, matching target: CGRect) {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.5)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement]
        else { return }

        for axWin in windows {
            var posRef: CFTypeRef?
            AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &posRef)
            var pos = CGPoint.zero
            if let p = posRef { AXValueGetValue(p as! AXValue, .cgPoint, &pos) }
            if abs(pos.x - target.minX) < 10 && abs(pos.y - target.minY) < 10 {
                AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
                return
            }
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
