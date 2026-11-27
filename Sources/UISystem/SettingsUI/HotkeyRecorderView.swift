import AppKit
import BobClipCore
import SwiftUI

/// Native SwiftUI `NSViewRepresentable` hotkey capture field reading `NSEvent` key presses.
public struct HotkeyRecorderView: View {
    public let title: String
    @Binding public var shortcut: HotkeyShortcut?
    @State private var isRecording: Bool = false
    @ObservedObject private var l10n = LocalizationStore.shared

    public init(title: String, shortcut: Binding<HotkeyShortcut?>) {
        self.title = title
        self._shortcut = shortcut
    }

    public var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            HotkeyCaptureRepresentable(
                shortcut: $shortcut,
                isRecording: $isRecording,
                typeShortcutLabel: l10n.t("hotkey.type_shortcut"),
                recordShortcutLabel: l10n.t("hotkey.record_shortcut")
            )
            .frame(width: 150, height: 26)

            if shortcut != nil {
                Button {
                    shortcut = nil
                    isRecording = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(l10n.t("hotkey.clear_help"))
            }
        }
    }
}

private struct HotkeyCaptureRepresentable: NSViewRepresentable {
    @Binding var shortcut: HotkeyShortcut?
    @Binding var isRecording: Bool
    let typeShortcutLabel: String
    let recordShortcutLabel: String

    func makeNSView(context: Context) -> HotkeyCaptureNSView {
        let view = HotkeyCaptureNSView()
        view.onRecorded = { captured in
            shortcut = captured
            isRecording = false
        }
        view.onRecordingChanged = { recording in
            isRecording = recording
        }
        view.updateDisplay(
            shortcut: shortcut,
            isRecording: isRecording,
            typeShortcutLabel: typeShortcutLabel,
            recordShortcutLabel: recordShortcutLabel
        )
        return view
    }

    func updateNSView(_ nsView: HotkeyCaptureNSView, context: Context) {
        nsView.onRecorded = { captured in
            shortcut = captured
            isRecording = false
        }
        nsView.onRecordingChanged = { recording in
            isRecording = recording
        }
        nsView.updateDisplay(
            shortcut: shortcut,
            isRecording: isRecording,
            typeShortcutLabel: typeShortcutLabel,
            recordShortcutLabel: recordShortcutLabel
        )
    }
}

@MainActor
private final class HotkeyCaptureNSView: NSView {
    var onRecorded: (@MainActor (HotkeyShortcut) -> Void)?
    var onRecordingChanged: (@MainActor (Bool) -> Void)?

    private let button = NSButton()
    private var isRecording = false
    private var typeShortcutLabel = BobClipL10n.shared.string("hotkey.type_shortcut")
    private var recordShortcutLabel = BobClipL10n.shared.string("hotkey.record_shortcut")
    nonisolated(unsafe) private var keyMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        button.target = self
        button.action = #selector(toggleRecording)
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopMonitoring()
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    func updateDisplay(
        shortcut: HotkeyShortcut?,
        isRecording: Bool,
        typeShortcutLabel: String? = nil,
        recordShortcutLabel: String? = nil
    ) {
        self.isRecording = isRecording
        if let typeShortcutLabel { self.typeShortcutLabel = typeShortcutLabel }
        if let recordShortcutLabel { self.recordShortcutLabel = recordShortcutLabel }
        if isRecording {
            button.title = self.typeShortcutLabel
        } else if let shortcut {
            button.title = shortcut.displayString
        } else {
            button.title = self.recordShortcutLabel
        }
    }

    @objc private func toggleRecording() {
        isRecording.toggle()
        onRecordingChanged?(isRecording)
        if isRecording {
            startMonitoring()
        } else {
            stopMonitoring()
        }
        updateDisplay(shortcut: nil, isRecording: isRecording)
    }

    private func startMonitoring() {
        stopMonitoring()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            if event.keyCode == 53 { // Escape cancels recording
                self.isRecording = false
                self.stopMonitoring()
                self.onRecordingChanged?(false)
                return nil
            }
            let modifiers = Self.modifierFlags(from: event.modifierFlags)
            guard !modifiers.isEmpty else {
                NSSound.beep()
                return nil
            }
            let keyLabel = Self.keyDisplayName(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers)
            let captured = HotkeyShortcut(keyCode: event.keyCode, keyDisplay: keyLabel, modifiers: modifiers)
            self.isRecording = false
            self.stopMonitoring()
            self.onRecorded?(captured)
            return nil
        }
    }

    private func stopMonitoring() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private static func modifierFlags(from nsFlags: NSEvent.ModifierFlags) -> ModifierFlags {
        var flags: ModifierFlags = []
        if nsFlags.contains(.shift) { flags.insert(.shift) }
        if nsFlags.contains(.control) { flags.insert(.control) }
        if nsFlags.contains(.option) { flags.insert(.option) }
        if nsFlags.contains(.command) { flags.insert(.command) }
        return flags
    }

    private static func keyDisplayName(keyCode: UInt16, characters: String?) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36: return "↩"
        case 48: return "⇥"
        case 51: return "⌫"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            let cleaned = characters?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return cleaned.isEmpty ? "#\(keyCode)" : cleaned.uppercased()
        }
    }
}
