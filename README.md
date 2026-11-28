# NotchBar

A minimal macOS menu bar app that adds a dropdown arrow (`⌄`) to open a floating bar directly below the MacBook notch showing menu bar items hidden behind it.

## Build & Run

Requires macOS 15+ and Swift 6 (Xcode Command Line Tools).

```bash
./scripts/bundle.sh
open build/NotchBar.app
```

- **Left-click** `⌄` to toggle the bar below the notch (Escape or clicking outside closes it).
- **Right-click** `⌄` to quit.
- **⌘-drag** `⌄` to reposition it in the menu bar.

## Permissions

- **Screen Recording** — captures the live icons of hidden menu bar items via ScreenCaptureKit.
- **Accessibility** — forwards clicks to hidden menu bar items via `AXExtrasMenuBar` (`AXPress`).

If you rebuild `NotchBar.app` (ad-hoc signed), reset stale permissions with:

```bash
tccutil reset All com.notchbar.app
```
