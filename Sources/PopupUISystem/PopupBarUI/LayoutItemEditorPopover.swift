import AppKit
import BobClipCore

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

        let controller = LayoutItemEditorViewController(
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

        popover.contentViewController = controller
        _ = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let fittingHeight = max(120, ceil(controller.view.fittingSize.height))
        popover.contentSize = NSSize(width: LayoutItemEditorViewController.popoverWidth, height: fittingHeight)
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

@MainActor
private final class ColorSwatchButton: NSButton {
    let colorHex: String
    private let swatchColor: NSColor

    var isSelectedSwatch: Bool = false {
        didSet {
            updateAppearance()
        }
    }

    init(hex: String, target: AnyObject?, action: Selector?) {
        self.colorHex = hex
        self.swatchColor = IconRenderer.nsColor(fromHex: hex) ?? .systemGray
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        self.title = ""
        self.isBordered = false
        self.setButtonType(.momentaryChange)
        self.target = target
        self.action = action
        self.toolTip = hex
        self.wantsLayer = true
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 16)
        ])
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        guard let layer else { return }
        layer.cornerRadius = 8
        layer.masksToBounds = true
        layer.backgroundColor = swatchColor.cgColor
        layer.borderWidth = isSelectedSwatch ? 2 : 0
        layer.borderColor = NSColor.labelColor.cgColor
    }
}

@MainActor
private final class LayoutItemEditorViewController: NSViewController, NSTextFieldDelegate {
    static let popoverWidth: CGFloat = 280

    private static let presetColors: [String] = [
        "#007AFF", "#34C759", "#FF9500", "#FF3B30", "#AF52DE", "#5856D6", "#FF2D55", "#6E6E73"
    ]

    private static let dividerOptions: [(kind: LayoutItemKind, l10nKey: String)] = [
        (.separator, "settings.actions.separator"),
        (.sectionBreak, "settings.actions.section_break"),
        (.pageBreak, "settings.actions.page_break")
    ]

    private static let presentationOptions: [(mode: BobClipCore.PresentationMode, l10nKey: String)] = [
        (.automatic, "settings.general.presentation.automatic"),
        (.iconOnly, "settings.general.presentation.icon_only"),
        (.textOnly, "settings.general.presentation.text_only"),
        (.iconAndText, "settings.general.presentation.icon_and_text")
    ]

    private var titleText: String
    private var selectedKind: LayoutItemKind
    private var selectedPresentation: BobClipCore.PresentationMode
    private var colorHex: String

    private let onApply: @MainActor (String?, BobClipCore.PresentationMode, String?, LayoutItemKind) -> Void
    private let onDuplicate: @MainActor () -> Void
    private let onRemove: @MainActor () -> Void

    private var titleField: NSTextField?
    private var presentationPopUp: NSPopUpButton?
    private var colorHexField: NSTextField?
    private var swatchButtons: [ColorSwatchButton] = []
    private var dividerRadioButtons: [(kind: LayoutItemKind, button: NSButton)] = []

    private var isDividerKind: Bool {
        selectedKind == .separator || selectedKind == .sectionBreak || selectedKind == .pageBreak
    }

    init(
        initialTitle: String,
        initialKind: LayoutItemKind,
        initialPresentation: BobClipCore.PresentationMode,
        initialColorHex: String,
        onApply: @escaping @MainActor (String?, BobClipCore.PresentationMode, String?, LayoutItemKind) -> Void,
        onDuplicate: @escaping @MainActor () -> Void,
        onRemove: @escaping @MainActor () -> Void
    ) {
        self.titleText = initialTitle
        self.selectedKind = initialKind
        self.selectedPresentation = initialPresentation
        self.colorHex = initialColorHex
        self.onApply = onApply
        self.onDuplicate = onDuplicate
        self.onRemove = onRemove
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let l10n = BobClipL10n.shared
        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.popoverWidth, height: 260))
        container.autoresizingMask = [.width, .height]

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        if isDividerKind {
            let headline = NSTextField(labelWithString: l10n.string("popover.divider_style"))
            headline.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            rootStack.addArrangedSubview(headline)

            let radioStack = NSStackView()
            radioStack.orientation = .vertical
            radioStack.alignment = .leading
            radioStack.spacing = 6
            radioStack.translatesAutoresizingMaskIntoConstraints = false

            for (index, option) in Self.dividerOptions.enumerated() {
                let radio = NSButton(
                    radioButtonWithTitle: l10n.string(option.l10nKey),
                    target: self,
                    action: #selector(dividerRadioChanged(_:))
                )
                radio.tag = index
                radio.state = (selectedKind == option.kind) ? .on : .off
                dividerRadioButtons.append((option.kind, radio))
                radioStack.addArrangedSubview(radio)
            }
            rootStack.addArrangedSubview(radioStack)
        } else {
            let headline = NSTextField(labelWithString: l10n.string("popover.edit_item"))
            headline.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            rootStack.addArrangedSubview(headline)

            let titleField = NSTextField(string: titleText)
            titleField.bezelStyle = .roundedBezel
            titleField.placeholderString = l10n.string("popover.title_placeholder")
            titleField.delegate = self
            titleField.translatesAutoresizingMaskIntoConstraints = false
            self.titleField = titleField
            rootStack.addArrangedSubview(titleField)
            titleField.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

            let displayRow = NSStackView()
            displayRow.orientation = .horizontal
            displayRow.alignment = .centerY
            displayRow.spacing = 8
            displayRow.translatesAutoresizingMaskIntoConstraints = false

            let displayLabel = NSTextField(labelWithString: l10n.string("popover.display"))
            displayLabel.setContentHuggingPriority(.required, for: .horizontal)

            let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
            popUp.target = self
            popUp.action = #selector(presentationChanged(_:))
            for option in Self.presentationOptions {
                popUp.addItem(withTitle: l10n.string(option.l10nKey))
            }
            if let initialIndex = Self.presentationOptions.firstIndex(where: { $0.mode == selectedPresentation }) {
                popUp.selectItem(at: initialIndex)
            }
            self.presentationPopUp = popUp

            displayRow.addArrangedSubview(displayLabel)
            displayRow.addArrangedSubview(popUp)
            rootStack.addArrangedSubview(displayRow)
            displayRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

            let colorSection = NSStackView()
            colorSection.orientation = .vertical
            colorSection.alignment = .leading
            colorSection.spacing = 6
            colorSection.translatesAutoresizingMaskIntoConstraints = false

            let tintLabel = NSTextField(labelWithString: l10n.string("settings.actions.tint_color"))
            tintLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            tintLabel.textColor = .secondaryLabelColor
            colorSection.addArrangedSubview(tintLabel)

            let swatchRow = NSStackView()
            swatchRow.orientation = .horizontal
            swatchRow.alignment = .centerY
            swatchRow.spacing = 6
            swatchRow.translatesAutoresizingMaskIntoConstraints = false

            for hex in Self.presetColors {
                let swatch = ColorSwatchButton(hex: hex, target: self, action: #selector(swatchTapped(_:)))
                swatchButtons.append(swatch)
                swatchRow.addArrangedSubview(swatch)
            }

            let clearButton = NSButton(
                title: l10n.string("common.clear"),
                target: self,
                action: #selector(clearColorTapped)
            )
            clearButton.isBordered = false
            clearButton.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            clearButton.contentTintColor = .secondaryLabelColor
            swatchRow.addArrangedSubview(clearButton)

            colorSection.addArrangedSubview(swatchRow)

            let hexField = NSTextField(string: colorHex)
            hexField.bezelStyle = .roundedBezel
            hexField.placeholderString = "#RRGGBB"
            hexField.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            hexField.delegate = self
            hexField.translatesAutoresizingMaskIntoConstraints = false
            self.colorHexField = hexField
            colorSection.addArrangedSubview(hexField)
            hexField.widthAnchor.constraint(equalTo: colorSection.widthAnchor).isActive = true

            rootStack.addArrangedSubview(colorSection)
            colorSection.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

            refreshSwatchSelection()
        }

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        let footerRow = NSStackView()
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 6
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        let duplicateButton = NSButton(
            title: l10n.string("settings.actions.duplicate"),
            target: self,
            action: #selector(duplicateTapped)
        )
        duplicateButton.bezelStyle = .rounded

        let removeButton = NSButton(
            title: l10n.string("settings.actions.remove"),
            target: self,
            action: #selector(removeTapped)
        )
        removeButton.bezelStyle = .rounded
        removeButton.hasDestructiveAction = true
        removeButton.contentTintColor = .systemRed

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let doneButton = NSButton(
            title: l10n.string("common.done"),
            target: self,
            action: #selector(doneTapped)
        )
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"

        footerRow.addArrangedSubview(duplicateButton)
        footerRow.addArrangedSubview(removeButton)
        footerRow.addArrangedSubview(spacer)
        footerRow.addArrangedSubview(doneButton)
        rootStack.addArrangedSubview(footerRow)
        footerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        container.addSubview(rootStack)
        let preferredContentWidth = rootStack.widthAnchor.constraint(equalToConstant: Self.popoverWidth - 28)
        preferredContentWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredContentWidth,
            rootStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            rootStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
            rootStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            rootStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14)
        ])

        self.view = container
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === titleField {
            titleText = field.stringValue
        } else if field === colorHexField {
            colorHex = field.stringValue
            refreshSwatchSelection()
        }
    }

    @objc private func dividerRadioChanged(_ sender: NSButton) {
        let index = sender.tag
        guard Self.dividerOptions.indices.contains(index) else { return }
        selectedKind = Self.dividerOptions[index].kind
        for entry in dividerRadioButtons {
            entry.button.state = (entry.kind == selectedKind) ? .on : .off
        }
    }

    @objc private func presentationChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard Self.presentationOptions.indices.contains(index) else { return }
        selectedPresentation = Self.presentationOptions[index].mode
    }

    @objc private func swatchTapped(_ sender: ColorSwatchButton) {
        colorHex = sender.colorHex
        colorHexField?.stringValue = colorHex
        refreshSwatchSelection()
    }

    @objc private func clearColorTapped() {
        colorHex = ""
        colorHexField?.stringValue = ""
        refreshSwatchSelection()
    }

    @objc private func duplicateTapped() {
        onDuplicate()
    }

    @objc private func removeTapped() {
        onRemove()
    }

    @objc private func doneTapped() {
        if let titleField {
            titleText = titleField.stringValue
        }
        if let colorHexField {
            colorHex = colorHexField.stringValue
        }
        let trimmedTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedHex = IconSpecifierParser.normalizeHexColor(colorHex)
        onApply(trimmedTitle.isEmpty ? nil : trimmedTitle, selectedPresentation, normalizedHex, selectedKind)
    }

    private func refreshSwatchSelection() {
        let normalized = colorHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for swatch in swatchButtons {
            swatch.isSelectedSwatch = (normalized == swatch.colorHex)
        }
    }
}
