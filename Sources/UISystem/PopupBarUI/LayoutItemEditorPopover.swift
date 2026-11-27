import AppKit
import BobClipCore
import SwiftUI

/// Inline popover editor for customizing a popup bar item's title, color, presentation, or divider style.
@MainActor
public final class LayoutItemEditorPopover: NSObject, NSPopoverDelegate {
    public struct Callbacks: Sendable {
        public var onUpdate: @MainActor @Sendable (_ title: String?, _ presentation: BobClipCore.PresentationMode, _ colorHex: String?, _ kind: LayoutItemKind) -> Void
        public var onDuplicate: @MainActor @Sendable () -> Void
        public var onRemove: @MainActor @Sendable () -> Void

        public init(
            onUpdate: @escaping @MainActor @Sendable (_ title: String?, _ presentation: BobClipCore.PresentationMode, _ colorHex: String?, _ kind: LayoutItemKind) -> Void,
            onDuplicate: @escaping @MainActor @Sendable () -> Void,
            onRemove: @escaping @MainActor @Sendable () -> Void
        ) {
            self.onUpdate = onUpdate
            self.onDuplicate = onDuplicate
            self.onRemove = onRemove
        }
    }

    private var popover: NSPopover?
    public var onClose: (@MainActor @Sendable () -> Void)?

    public var isShown: Bool {
        popover?.isShown ?? false
    }

    public var popoverWindow: NSWindow? {
        popover?.contentViewController?.view.window
    }

    public override init() {
        super.init()
    }

    public func show(
        for item: LayoutItemModel,
        defaultTitle: String? = nil,
        relativeTo positioningRect: NSRect,
        of positioningView: NSView,
        preferredEdge: NSRectEdge = .maxY,
        callbacks: Callbacks
    ) {
        close()

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let view = LayoutItemEditorView(
            initialTitle: item.customTitle ?? defaultTitle ?? item.canonical,
            initialKind: item.kind,
            initialPresentation: item.presentation,
            initialColorHex: item.options["colorHex"]?.stringValue ?? "",
            onApply: { [weak popover] title, presentation, colorHex, kind in
                callbacks.onUpdate(title, presentation, colorHex, kind)
                popover?.close()
            },
            onDuplicate: { [weak popover] in
                callbacks.onDuplicate()
                popover?.close()
            },
            onRemove: { [weak popover] in
                callbacks.onRemove()
                popover?.close()
            }
        )

        popover.contentViewController = NSHostingController(rootView: view)
        popover.contentSize = NSSize(width: 280, height: 260)
        popover.show(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge)
        self.popover = popover
    }

    public func close() {
        popover?.close()
        popover = nil
    }

    public func popoverDidClose(_ notification: Notification) {
        popover = nil
        onClose?()
    }
}

private struct LayoutItemEditorView: View {
    @State private var title: String
    @State private var kind: LayoutItemKind
    @State private var presentation: BobClipCore.PresentationMode
    @State private var colorHex: String
    @ObservedObject private var l10n = LocalizationStore.shared

    let onApply: (String?, BobClipCore.PresentationMode, String?, LayoutItemKind) -> Void
    let onDuplicate: () -> Void
    let onRemove: () -> Void

    private static let presetColors: [String] = [
        "#007AFF", "#34C759", "#FF9500", "#FF3B30", "#AF52DE", "#5856D6", "#FF2D55", "#6E6E73"
    ]

    init(
        initialTitle: String,
        initialKind: LayoutItemKind,
        initialPresentation: BobClipCore.PresentationMode,
        initialColorHex: String,
        onApply: @escaping (String?, BobClipCore.PresentationMode, String?, LayoutItemKind) -> Void,
        onDuplicate: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) {
        _title = State(initialValue: initialTitle)
        _kind = State(initialValue: initialKind)
        _presentation = State(initialValue: initialPresentation)
        _colorHex = State(initialValue: initialColorHex)
        self.onApply = onApply
        self.onDuplicate = onDuplicate
        self.onRemove = onRemove
    }

    private var isDividerKind: Bool {
        kind == .separator || kind == .sectionBreak || kind == .pageBreak
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isDividerKind {
                Text(l10n.t("popover.divider_style"))
                    .font(.headline)

                Picker(l10n.t("popover.divider_style"), selection: $kind) {
                    Text(l10n.t("settings.actions.separator")).tag(LayoutItemKind.separator)
                    Text(l10n.t("settings.actions.section_break")).tag(LayoutItemKind.sectionBreak)
                    Text(l10n.t("settings.actions.page_break")).tag(LayoutItemKind.pageBreak)
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
            } else {
                Text(l10n.t("popover.edit_item"))
                    .font(.headline)

                TextField(l10n.t("popover.title_placeholder"), text: $title)
                    .textFieldStyle(.roundedBorder)

                Picker(l10n.t("popover.display"), selection: $presentation) {
                    Text(l10n.t("settings.general.presentation.automatic")).tag(BobClipCore.PresentationMode.automatic)
                    Text(l10n.t("settings.general.presentation.icon_only")).tag(BobClipCore.PresentationMode.iconOnly)
                    Text(l10n.t("settings.general.presentation.text_only")).tag(BobClipCore.PresentationMode.textOnly)
                    Text(l10n.t("settings.general.presentation.icon_and_text")).tag(BobClipCore.PresentationMode.iconAndText)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t("settings.actions.tint_color"))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        ForEach(Self.presetColors, id: \.self) { hex in
                            Button {
                                colorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(nsColor: IconRenderer.nsColor(fromHex: hex) ?? .gray))
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.primary, lineWidth: colorHex.uppercased() == hex ? 2 : 0)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        Button(l10n.t("common.clear")) {
                            colorHex = ""
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    }

                    TextField("#RRGGBB", text: $colorHex)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                }
            }

            Divider()

            HStack {
                Button(l10n.t("settings.actions.duplicate")) {
                    onDuplicate()
                }
                Button(l10n.t("settings.actions.remove"), role: .destructive) {
                    onRemove()
                }
                Spacer()
                Button(l10n.t("common.done")) {
                    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let normalizedHex = IconSpecifierParser.normalizeHexColor(colorHex)
                    onApply(trimmedTitle.isEmpty ? nil : trimmedTitle, presentation, normalizedHex, kind)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 280)
    }
}
