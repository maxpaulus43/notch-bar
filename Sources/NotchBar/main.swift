import AppKit
import CoreGraphics

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let panel = NotchBarPanel()
    private var isOpen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Place the arrow near the right edge by default so a full notched menu bar doesn't hide it on launch.
        UserDefaults.standard.register(defaults: [
            "NSStatusItem Preferred Position NotchBarToggle": 260.0
        ])

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "NotchBarToggle"

        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "Show menu bar items hidden behind the notch"
        updateIcon()
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showContextMenu()
            return
        }

        if isOpen {
            panel.dismiss()
        } else {
            openBar()
        }
    }

    private func openBar() {
        let preferredScreen = statusItem.button?.window?.screen
        guard let (_, geometry) = StatusItemScanner.findNotchedScreen(preferring: preferredScreen) else {
            showNoNotchAlert()
            return
        }

        isOpen = true
        updateIcon()

        Task { @MainActor [weak self] in
            let scan = await StatusItemScanner.scanHiddenItems(on: geometry)
            guard let self, self.isOpen else { return }
            self.panel.show(
                items: scan.items,
                below: geometry,
                needsScreenRecording: scan.needsScreenRecording,
                onSelect: { item in
                    _ = StatusItemScanner.pressItem(item)
                },
                onRequestScreenRecording: { [weak self] in
                    self?.panel.dismiss()
                    CGRequestScreenCaptureAccess()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                },
                onDismiss: { [weak self] in
                    self?.isOpen = false
                    self?.updateIcon()
                }
            )
        }
    }

    private func updateIcon() {
        let symbol = isOpen ? "chevron.up" : "chevron.down"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "NotchBar")?.withSymbolConfiguration(cfg)
        img?.isTemplate = true
        statusItem.button?.image = img
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quit NotchBar", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func showNoNotchAlert() {
        let alert = NSAlert()
        alert.messageText = "No notched display found"
        alert.informativeText = "NotchBar shows menu bar items hidden behind a MacBook notch."
        alert.runModal()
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
