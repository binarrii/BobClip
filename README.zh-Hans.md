# BobClip

[English](README.md) | **简体中文** | [繁體中文](README.zh-Hant.md) | [Español](README.es.md)

> **BobClip** 是 macOS 平台上 **PopClip** 的免费开源平替，基于 Swift 6 原生构建的轻量划词弹出栏与扩展动作工具（`macOS 13.5+`、AppKit + SwiftUI + JavaScriptCore + CoreData）。

<a href="https://ko-fi.com/angelasimmons"><picture><source media="(prefers-color-scheme: dark)" srcset="https://storage.ko-fi.com/cdn/kofi3.png?v=3"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=3" height="36" alt="Buy Me a Coffee at ko-fi.com"></picture></a>

## 主要特性

- **原生划词弹出栏**：选中文本后自动在选区上方/下方弹出浮动工具栏（支持双击选词、拖拽划词、Shift+点击、长按以及浏览器地址栏等触发手势）。
- **内置常用动作**：开箱提供拷贝（含 Shift 纯文本拷贝）、剪切、粘贴、词典查词、打开链接、在访达中显示、网页搜索与拼写检查，并内置 **NextAI Translator** 划词翻译扩展。
- **可扩展动作引擎**：支持 JavaScript / TypeScript、Shell 脚本、AppleScript、快捷指令（Shortcuts）以及 URL / Service 动作；支持 `#bobclip` 等代码片段一键安装与可视化编辑。
- **多语言与高度可定制**：支持简体中文、繁体中文（香港/台湾）、English、Español，提供外观主题、尺寸、圆角、全局快捷键、应用与网站黑白名单规则。
- **安全与权限防护**：优先使用纯异步非阻塞的 `NSEvent` 全局监听，不创建阻塞式事件挂钩；权限撤销时自动清理并降级监听，同时支持权限状态实时同步与一键重置授权。

## 模块架构

BobClip 采用分层 Swift 6 模块化架构，各子系统通过 `BobClipCore` 中的协议与数据模型解耦：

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

### 辅助进程

- **`BobClipScriptRunner.xpc`**（`com.bobclip.app.script-runner`）：位于 `Contents/XPCServices/`，用于在独立 XPC 进程中执行 AppleScript、Shell 脚本与快捷指令。
- **`BobClipEventMonitor`**：位于 `Contents/MacOS/Helper/`，独立的低延迟输入事件监听辅助进程。

## 构建与测试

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

## 开源许可与说明

BobClip 基于公开的 macOS SDK 文档与原生技术规范从零编写。
