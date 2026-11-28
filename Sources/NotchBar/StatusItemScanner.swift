import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

struct NotchGeometry: Equatable, Sendable {
    /// Notch bounds in Cocoa global coordinates (origin bottom-left of primary screen).
    let notchRect: CGRect
    /// Screen frame in Cocoa global coordinates.
    let screenFrame: CGRect
    /// Screen top edge in Quartz global coordinates (origin top-left of primary screen).
    let cgTopY: CGFloat
    /// Menu bar height in points.
    let menuBarHeight: CGFloat
    /// Backing scale factor for Retina capture.
    let scale: CGFloat
    /// Right edge of the notch (left edge of auxiliaryTopRightArea) in X coordinates.
    var notchRightX: CGFloat { notchRect.maxX }
}

struct StatusWindowInfo: Equatable, Sendable {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerName: String
    let windowName: String
    let frame: CGRect // Quartz global coordinates
    let isOnScreen: Bool
}

// NSImage is Sendable on macOS 26 SDK but not macOS 15 SDK; images here are immutable CGImage-backed snapshots.
struct HiddenStatusItem: @unchecked Sendable {
    let window: StatusWindowInfo
    let image: NSImage?
    /// 0-based left-to-right index among all status windows on the same screen with the same windowName.
    let sameNameIndex: Int
    /// 0-based right-to-left index among all status windows on the same screen.
    let indexFromRight: Int
    let displayName: String
}

enum StatusItemLogic {
    static func notchGeometry(
        screenFrame: CGRect,
        auxLeft: CGRect?,
        auxRight: CGRect?,
        safeTop: CGFloat,
        scale: CGFloat,
        primaryScreenHeight: CGFloat
    ) -> NotchGeometry? {
        guard let auxLeft, let auxRight, auxRight.minX > auxLeft.maxX else { return nil }
        let menuBarHeight = max(safeTop, auxRight.height)
        let notchRect = CGRect(
            x: auxLeft.maxX,
            y: auxRight.minY,
            width: auxRight.minX - auxLeft.maxX,
            height: menuBarHeight
        )
        let cgTopY = primaryScreenHeight - screenFrame.maxY
        return NotchGeometry(
            notchRect: notchRect,
            screenFrame: screenFrame,
            cgTopY: cgTopY,
            menuBarHeight: menuBarHeight,
            scale: scale
        )
    }

    /// Filters layer-25 status windows to those belonging to `geometry`'s menu bar, sorted left-to-right.
    static func menuBarWindows(
        from allWindows: [StatusWindowInfo],
        on geometry: NotchGeometry
    ) -> [StatusWindowInfo] {
        let minX = geometry.screenFrame.minX - 10
        let maxX = geometry.screenFrame.maxX + 10
        let minY = geometry.cgTopY - 4
        let maxY = geometry.cgTopY + geometry.menuBarHeight + 8

        return allWindows
            .filter { w in
                w.frame.width > 0 && w.frame.height > 0 &&
                w.frame.minX >= minX && w.frame.maxX <= maxX &&
                w.frame.minY >= minY && w.frame.minY <= maxY
            }
            .sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Returns items hidden behind (or left of) the notch, preserving left-to-right order and indices for AX matching.
    static func hiddenWindows(
        from screenWindows: [StatusWindowInfo],
        notchRightX: CGFloat,
        excludingBundleID: String? = nil,
        excludingPID: pid_t? = nil
    ) -> [(window: StatusWindowInfo, sameNameIndex: Int, indexFromRight: Int)] {
        var nameCounts: [String: Int] = [:]
        var result: [(StatusWindowInfo, Int, Int)] = []
        let total = screenWindows.count

        for (idx, w) in screenWindows.enumerated() {
            let nameIdx = nameCounts[w.windowName, default: 0]
            nameCounts[w.windowName] = nameIdx + 1

            if let excludingPID, w.ownerPID == excludingPID { continue }
            if let excludingBundleID, w.windowName == excludingBundleID { continue }

            if !w.isOnScreen || w.frame.minX < notchRightX {
                let fromRight = total - 1 - idx
                result.append((w, nameIdx, fromRight))
            }
        }
        return result
    }

    /// Picks the best matching AX element center/frame for a hidden status window.
    static func matchAXElementIndex(
        targetWindow: StatusWindowInfo,
        sameNameIndex: Int,
        indexFromRight: Int,
        bundleMatchedFrames: [CGRect],
        allScreenAXFrames: [CGRect]
    ) -> (source: AXMatchSource, index: Int)? {
        // 1. Exact midX match against all AX items (works on primary display where AX coords == window coords).
        let targetMidX = targetWindow.frame.midX
        if let best = allScreenAXFrames.enumerated().min(by: {
            abs($0.element.midX - targetMidX) < abs($1.element.midX - targetMidX)
        }), abs(best.element.midX - targetMidX) <= 10 {
            return (.allItems, best.offset)
        }

        // 2. Bundle-ID match (works on macOS 26 secondary notched displays where windowName is the bundle ID).
        if !bundleMatchedFrames.isEmpty {
            let clamped = min(sameNameIndex, bundleMatchedFrames.count - 1)
            return (.bundleItems, clamped)
        }

        // 3. Fallback: right-to-left order match across all status items.
        if indexFromRight >= 0 && indexFromRight < allScreenAXFrames.count {
            return (.allItems, allScreenAXFrames.count - 1 - indexFromRight)
        }

        return nil
    }

    enum AXMatchSource: Equatable {
        case allItems
        case bundleItems
    }

    /// Returns true if `windowFrame` (Quartz coords) has its center inside `geometry`'s display bounds.
    static func isWindow(_ windowFrame: CGRect, on geometry: NotchGeometry) -> Bool {
        let cgBounds = CGRect(
            x: geometry.screenFrame.minX,
            y: geometry.cgTopY,
            width: geometry.screenFrame.width,
            height: geometry.screenFrame.height
        )
        return cgBounds.contains(CGPoint(x: windowFrame.midX, y: windowFrame.midY))
    }

    static func runSelfCheck() {
        let geo = notchGeometry(
            screenFrame: CGRect(x: -1728, y: -37, width: 1728, height: 1117),
            auxLeft: CGRect(x: -1728, y: 1048, width: 771, height: 32),
            auxRight: CGRect(x: -772, y: 1048, width: 772, height: 32),
            safeTop: 32,
            scale: 2,
            primaryScreenHeight: 1080
        )!
        precondition(geo.notchRect == CGRect(x: -957, y: 1048, width: 185, height: 32))
        precondition(geo.notchRightX == -772 && geo.cgTopY == 0)

        precondition(notchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            auxLeft: nil, auxRight: nil, safeTop: 0, scale: 2, primaryScreenHeight: 1080
        ) == nil)

        let windows = [
            StatusWindowInfo(windowID: 1, ownerPID: 100, ownerName: "Control Center", windowName: "com.superlogical.rex", frame: CGRect(x: -993, y: 0, width: 38, height: 33), isOnScreen: false),
            StatusWindowInfo(windowID: 2, ownerPID: 100, ownerName: "Control Center", windowName: "eu.exelban.Stats", frame: CGRect(x: -915, y: 0, width: 85, height: 33), isOnScreen: false),
            StatusWindowInfo(windowID: 3, ownerPID: 100, ownerName: "Control Center", windowName: "eu.exelban.Stats", frame: CGRect(x: -830, y: 0, width: 85, height: 33), isOnScreen: false),
            StatusWindowInfo(windowID: 4, ownerPID: 999, ownerName: "NotchBar", windowName: "com.notchbar.app", frame: CGRect(x: -780, y: 0, width: 28, height: 33), isOnScreen: false),
            StatusWindowInfo(windowID: 5, ownerPID: 100, ownerName: "Control Center", windowName: "eu.exelban.Stats", frame: CGRect(x: -745, y: 0, width: 85, height: 33), isOnScreen: true),
            StatusWindowInfo(windowID: 6, ownerPID: 100, ownerName: "Control Center", windowName: "Clock", frame: CGRect(x: 1754, y: 0, width: 166, height: 30), isOnScreen: true),
        ]
        let onBar = menuBarWindows(from: windows, on: geo)
        precondition(onBar.map(\.windowID) == [1, 2, 3, 4, 5])

        let hidden = hiddenWindows(from: onBar, notchRightX: geo.notchRightX, excludingBundleID: "com.notchbar.app", excludingPID: 999)
        precondition(hidden.map(\.window.windowID) == [1, 2, 3])
        precondition(hidden.map(\.sameNameIndex) == [0, 0, 1])
        precondition(hidden.map(\.indexFromRight) == [4, 3, 2])

        let primaryWin = StatusWindowInfo(windowID: 10, ownerPID: 100, ownerName: "Control Center", windowName: "GPU", frame: CGRect(x: 1003, y: 0, width: 85, height: 30), isOnScreen: false)
        let primaryMatch = matchAXElementIndex(
            targetWindow: primaryWin, sameNameIndex: 0, indexFromRight: 2,
            bundleMatchedFrames: [],
            allScreenAXFrames: [
                CGRect(x: 932, y: 3, width: 24, height: 24),
                CGRect(x: 1010, y: 3, width: 71, height: 24),
                CGRect(x: 1095, y: 3, width: 71, height: 24),
            ]
        )
        precondition(primaryMatch?.source == .allItems && primaryMatch?.index == 1)

        let secondaryWin = StatusWindowInfo(windowID: 11, ownerPID: 100, ownerName: "Control Center", windowName: "eu.exelban.Stats", frame: CGRect(x: -830, y: 0, width: 85, height: 33), isOnScreen: false)
        let secondaryMatch = matchAXElementIndex(
            targetWindow: secondaryWin, sameNameIndex: 1, indexFromRight: 3,
            bundleMatchedFrames: [
                CGRect(x: 1010, y: 3, width: 71, height: 24),
                CGRect(x: 1095, y: 3, width: 71, height: 24),
            ],
            allScreenAXFrames: [
                CGRect(x: 932, y: 3, width: 24, height: 24),
                CGRect(x: 1010, y: 3, width: 71, height: 24),
                CGRect(x: 1095, y: 3, width: 71, height: 24),
            ]
        )
        precondition(secondaryMatch?.source == .bundleItems && secondaryMatch?.index == 1)
        precondition(isWindow(CGRect(x: -1200, y: 100, width: 800, height: 600), on: geo))
        precondition(!isWindow(CGRect(x: 300, y: 100, width: 800, height: 600), on: geo))
    }
}

enum StatusItemScanner {
    static func findNotchedScreen(preferring preferred: NSScreen? = nil) -> (screen: NSScreen, geometry: NotchGeometry)? {
        guard let primary = NSScreen.screens.first else { return nil }
        let primaryHeight = primary.frame.height

        let ordered = [preferred].compactMap { $0 } + NSScreen.screens.filter { $0 != preferred }
        for screen in ordered {
            if let geo = StatusItemLogic.notchGeometry(
                screenFrame: screen.frame,
                auxLeft: screen.auxiliaryTopLeftArea,
                auxRight: screen.auxiliaryTopRightArea,
                safeTop: screen.safeAreaInsets.top,
                scale: screen.backingScaleFactor,
                primaryScreenHeight: primaryHeight
            ) {
                return (screen, geo)
            }
        }
        return nil
    }

    static func hasScreenRecordingAccess() async -> Bool {
        (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)) != nil
    }

    static func scanHiddenItems(on geometry: NotchGeometry) async -> (items: [HiddenStatusItem], needsScreenRecording: Bool) {
        let rawList = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        let layer25: [StatusWindowInfo] = rawList.compactMap { dict in
            guard (dict[kCGWindowLayer as String] as? Int) == 25,
                  let id = dict[kCGWindowNumber as String] as? CGWindowID,
                  let pid = dict[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }

            let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            let windowName = (dict[kCGWindowName as String] as? String) ?? ""
            let isOnScreen = (dict[kCGWindowIsOnscreen as String] as? Bool) ?? false
            return StatusWindowInfo(
                windowID: id,
                ownerPID: pid,
                ownerName: ownerName,
                windowName: windowName,
                frame: frame,
                isOnScreen: isOnScreen
            )
        }

        let onScreenBar = StatusItemLogic.menuBarWindows(from: layer25, on: geometry)
        let myBundleID = Bundle.main.bundleIdentifier
        let myPID = ProcessInfo.processInfo.processIdentifier
        let hidden = StatusItemLogic.hiddenWindows(
            from: onScreenBar,
            notchRightX: geometry.notchRightX,
            excludingBundleID: myBundleID,
            excludingPID: myPID
        )

        guard !hidden.isEmpty else { return ([], false) }

        guard let images = await captureWindows(hidden.map(\.window), scale: geometry.scale) else {
            return ([], true)
        }

        let items = hidden.map { entry in
            let w = entry.window
            return HiddenStatusItem(
                window: w,
                image: images[w.windowID],
                sameNameIndex: entry.sameNameIndex,
                indexFromRight: entry.indexFromRight,
                displayName: friendlyName(for: w)
            )
        }
        return (items, false)
    }

    private static func captureWindows(_ windows: [StatusWindowInfo], scale: CGFloat) async -> [CGWindowID: NSImage]? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else {
            return nil
        }

        let scByID = Dictionary(uniqueKeysWithValues: content.windows.map { ($0.windowID, $0) })

        var result: [CGWindowID: NSImage] = [:]
        for win in windows {
            guard let scWin = scByID[win.windowID] else { continue }
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            let cfg = SCStreamConfiguration()
            cfg.width = max(1, Int((win.frame.width * scale).rounded()))
            cfg.height = max(1, Int((win.frame.height * scale).rounded()))
            cfg.scalesToFit = false
            cfg.showsCursor = false
            cfg.backgroundColor = .clear
            if let cgImage = try? await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: cfg
            ) {
                result[win.windowID] = NSImage(cgImage: cgImage, size: win.frame.size)
            }
        }
        return result
    }

    private static func friendlyName(for window: StatusWindowInfo) -> String {
        if !window.windowName.isEmpty,
           let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == window.windowName }),
           let localized = app.localizedName {
            return localized
        }
        if !window.windowName.isEmpty && !window.windowName.hasPrefix("Item-") {
            return window.windowName
        }
        return window.ownerName.isEmpty ? "Menu Item" : window.ownerName
    }

    @MainActor
    static func pressItem(_ item: HiddenStatusItem) -> Bool {
        if !AXIsProcessTrusted() {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            let opts = [key: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            return false
        }

        let allAX = collectAXMenuBarItems(bundleIDFilter: nil)
        let bundleAX = item.window.windowName.isEmpty
            ? []
            : collectAXMenuBarItems(bundleIDFilter: item.window.windowName)

        guard let match = StatusItemLogic.matchAXElementIndex(
            targetWindow: item.window,
            sameNameIndex: item.sameNameIndex,
            indexFromRight: item.indexFromRight,
            bundleMatchedFrames: bundleAX.map(\.frame),
            allScreenAXFrames: allAX.map(\.frame)
        ) else {
            return false
        }

        let element: AXUIElement
        switch match.source {
        case .allItems:
            element = allAX[match.index].element
        case .bundleItems:
            element = bundleAX[match.index].element
        }

        let err = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return err == .success
    }

    private struct AXMenuItemEntry {
        let element: AXUIElement
        let frame: CGRect
    }

    private static func collectAXMenuBarItems(bundleIDFilter: String?) -> [AXMenuItemEntry] {
        var items: [AXMenuItemEntry] = []
        let myPID = ProcessInfo.processInfo.processIdentifier

        for app in NSWorkspace.shared.runningApplications {
            if app.processIdentifier == myPID { continue }
            if let bundleIDFilter, app.bundleIdentifier != bundleIDFilter { continue }

            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            // Prevent a hung app from blocking the click handler.
            AXUIElementSetMessagingTimeout(axApp, 0.5)

            var extrasRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef) == .success,
                  let extras = extrasRef
            else { continue }

            var childrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(extras as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                  let children = childrenRef as? [AXUIElement]
            else { continue }

            for child in children {
                var posRef: CFTypeRef?
                var sizeRef: CFTypeRef?
                AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &posRef)
                AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef)
                var pos = CGPoint.zero
                var size = CGSize.zero
                if let p = posRef { AXValueGetValue(p as! AXValue, .cgPoint, &pos) }
                if let s = sizeRef { AXValueGetValue(s as! AXValue, .cgSize, &size) }
                guard size.width > 0 && size.height > 0 else { continue }
                items.append(AXMenuItemEntry(element: child, frame: CGRect(origin: pos, size: size)))
            }
        }

        return items.sorted { $0.frame.minX < $1.frame.minX }
    }
}
