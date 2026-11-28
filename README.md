# NotchBar

A minimal macOS utility that attaches a subtle dropdown tab (`⌄`) directly beneath the MacBook notch to reveal and click menu bar items hidden behind it. Never appears on external monitors without a notch.

## Install

### Homebrew (macOS 15+, Apple Silicon)

```bash
brew install --cask --no-quarantine maxpaulus43/tap/notch-bar
```

*(Uses `--no-quarantine` because releases are not yet Apple-notarized.)*

### Build from source

Requires macOS 15+ and Swift 6 (Xcode Command Line Tools).

```bash
./scripts/bundle.sh
open build/NotchBar.app
```

## Usage

- **Left-click** the small `⌄` tab under the notch to toggle the hidden items bar (Escape or clicking outside closes it).
- **Right-click** the tab for **Permissions…**, **Launch at Login**, and **Quit NotchBar**.

## Permissions

On first launch, a setup window guides you through granting:
- **Screen Recording** — captures the live icons of hidden menu bar items via ScreenCaptureKit.
- **Accessibility** — forwards clicks to hidden menu bar items via `AXExtrasMenuBar` (`AXPress`).

If you rebuild `NotchBar.app` with an ad-hoc signature, reset stale permissions with:

```bash
tccutil reset All com.notchbar.app
```
