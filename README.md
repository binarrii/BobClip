# BobClip

**English** | [简体中文](docs/readmes/README.zh-Hans.md) | [繁體中文](docs/readmes/README.zh-Hant.md) | [Español](docs/readmes/README.es.md)

> **BobClip** is a free, open-source alternative to **PopClip** for macOS — a lightweight native text-selection popup bar and extension runner built with Swift 6 (`macOS 13.5+`, AppKit + SwiftUI + JavaScriptCore + CoreData).

<a href="https://ko-fi.com/angelasimmons"><picture><source media="(prefers-color-scheme: dark)" srcset="https://storage.ko-fi.com/cdn/kofi3.png?v=3"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=3" height="36" alt="Buy Me a Coffee at ko-fi.com"></picture></a>

<p align="center">
  <a href="https://bobclip.skyviiew.com/">
    <img src="docs/assets/builtin-actions-demo.gif" width="840" alt="BobClip Built-in Actions Demo">
  </a>
  <br>
  <sub>All 8 built-in actions, NextAI Translator &amp; modifier shortcuts in action — <a href="https://bobclip.skyviiew.com/">watch the 60fps interactive showcase on bobclip.skyviiew.com ↗</a></sub>
</p>

## Key Features

- **Native Selection Popup Bar**: Automatically displays a floating action bar above or below selected text across macOS apps (supporting double-click word selection, drag selection, Shift+click, press-and-hold, and browser address bar triggers).
- **Built-in Essential Actions**: Ships out of the box with Copy (hold Shift for plain text), Cut, Paste, Dictionary Lookup, Open Link, Reveal in Finder, Web Search, and Spelling check, plus the bundled **NextAI Translator** extension.
- **Extensible Action Runtime**: Runs JavaScript / TypeScript, Shell scripts, AppleScript, Shortcuts, URL templates, and macOS Services, with inline `#bobclip` snippet detection and visual action customization.
- **Multilingual & Highly Customizable**: Full UI localization in English, Español, 简体中文, and 繁體中文, with configurable themes, popup sizes, corner radius, global hotkeys, and per-app / per-website exclusion or inclusion rules.
- **Safe Non-Blocking Event Monitoring**: Prefers pure asynchronous non-blocking `NSEvent` global monitors without installing blocking input taps, tears down privileged monitors immediately if permissions are revoked, and provides live permission status sync plus one-click permission reset.

## Installation

Download the latest Universal DMG (`BobClip-1.2.4-universal.dmg`, Apple silicon & Intel, `macOS 13.5+`) from [GitHub Releases](https://github.com/binarrii/BobClip/releases/latest) or the official website at [bobclip.skyviiew.com](https://bobclip.skyviiew.com/).

1. Open the downloaded `.dmg` and drag **BobClip** to **Applications**.
2. Grant **Accessibility** permission in **System Settings → Privacy & Security → Accessibility** when prompted.
3. GitHub releases use ad-hoc signing without Apple notarization. If macOS blocks first launch, open **System Settings → Privacy & Security → Open Anyway** ([Apple guidance](https://support.apple.com/102445)).

## Module Architecture

BobClip is structured into decoupled Swift 6 modules built against shared protocols and models in `BobClipCore`:

```text
                  ┌─────────────────────┐
                  │       BobClip       │  (.app bundle / SPM entry)
                  └──────────┬──────────┘
                             │
                  ┌──────────▼──────────┐
                  │      AppShell       │  (Coordinator, wiring, lifecycle)
                  └─┬───┬──────┬─────┬──┘
        ┌───────────┘   │      │     └───────────┐
        ▼               ▼      ▼                 ▼
┌───────────────┐ ┌──────────┐ ┌──────────┐ ┌──────────────────┐
│SelectionEngine│ │Extensions│ │ UISystem │ │ PlatformServices │
│               │ │ Runtime  │ │          │ │                  │
└───────┬───────┘ └────┬─────┘ └────┬─────┘ └────────┬─────────┘
        └──────────────┴─────┬──────┴────────────────┘
                             ▼
                  ┌─────────────────────┐
                  │     BobClipCore     │  (Models, protocols, utilities)
                  └─────────────────────┘
```

### Helper Binaries

- **`BobClipScriptRunner.xpc`** (`com.bobclip.app.script-runner`): Out-of-process XPC service inside `Contents/XPCServices/` for executing AppleScripts, shell scripts, and Shortcuts.
- **`BobClipEventMonitor`**: Standalone low-latency input event monitoring helper binary inside `Contents/MacOS/Helper/`.

## Building & Testing

### Swift Package Manager

```bash
swift build
swift test
swift test --filter BobClipCoreTests
```

### XcodeGen & Xcode

```bash
xcodegen generate
xcodebuild -project BobClip.xcodeproj -scheme BobClip -configuration Release CODE_SIGNING_ALLOWED=NO build
# Or build the universal (arm64 + x86_64) ad-hoc signed Release app bundle:
./Scripts/build-release.sh
```

## License & Notes

Licensed under the [MIT + NO CLAUDE License (`MITNC-1.0`)](LICENSE) (`SPDX-License-Identifier: LicenseRef-MITNC-1.0`).

BobClip is written from the ground up using public macOS SDK documentation and native platform APIs.
