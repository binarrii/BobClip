# BobClip

[English](README.md) | [简体中文](README.zh-Hans.md) | **繁體中文** | [Español](README.es.md)

> **BobClip** 是 macOS 平台上 **PopClip** 的免費開源替代方案，基於 Swift 6 原生建構的輕量劃詞彈出列與擴展動作工具（`macOS 13.5+`、AppKit + SwiftUI + JavaScriptCore + CoreData）。

<a href="https://ko-fi.com/angelasimmons"><picture><source media="(prefers-color-scheme: dark)" srcset="https://storage.ko-fi.com/cdn/kofi3.png?v=3"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=3" height="36" alt="Buy Me a Coffee at ko-fi.com"></picture></a>

## 主要特色

- **原生劃詞彈出列**：選取文字後自動於選區上方或下方彈出浮動工具列（支援雙擊選字、拖曳選取、Shift+點按、長按及瀏覽器網址列等觸發手勢）。
- **內建常用動作**：開箱即提供拷貝（按住 Shift 可拷貝純文字）、剪下、貼上、辭典查詢、開啟連結、在 Finder 中顯示、網頁搜尋與拼字檢查，並內建 **NextAI Translator** 劃詞翻譯擴展。
- **可擴展動作引擎**：支援 JavaScript / TypeScript、Shell 指令碼、AppleScript、捷徑（Shortcuts）以及 URL / 系統服務動作；支援 `#bobclip` 等程式碼片段一鍵安裝與視覺化調整。
- **多語言與高度自訂**：介面完整支援繁體中文（香港／台灣）、簡體中文、English 及 Español，並提供主題外觀、尺寸、圓角、全域快捷鍵，以及應用程式與網站黑白名單規則。
- **安全與權限防護**：優先使用純非同步非阻塞的 `NSEvent` 全域監聽，不建立阻塞式事件掛鉤；當系統權限遭撤銷時立即清理並降級監聽，同時支援權限狀態即時同步與一鍵重設授權。

## 模組架構

BobClip 採用分層式 Swift 6 模組化架構，各子系統透過 `BobClipCore` 的協定與資料模型解耦：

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

### 輔助處理程序

- **`BobClipScriptRunner.xpc`**（`com.bobclip.app.script-runner`）：位於 `Contents/XPCServices/`，負責在獨立 XPC 程序中執行 AppleScript、Shell 指令碼與捷徑。
- **`BobClipEventMonitor`**：位於 `Contents/MacOS/Helper/`，獨立的低延遲輸入事件監聽輔助程式。

## 建置與測試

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
```

## 開源授權與說明

BobClip 依據公開的 macOS SDK 文件與原生系統 API 從零編寫。
