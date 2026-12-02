import AppKit
import BobClipCore
import SwiftUI

/// Root SwiftUI Settings view containing General, Actions, Apps & Rules, and About panes.
public struct SettingsView: View {
    @ObservedObject private var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $viewModel.selectedPane) { pane in
                Label(paneTitle(pane), systemImage: pane.symbolName)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 185, max: 210)
        } detail: {
            Group {
                switch viewModel.selectedPane {
                case .general:
                    GeneralSettingsPane(viewModel: viewModel)
                case .actions:
                    ActionsSettingsPane(viewModel: viewModel)
                case .app:
                    AppsRulesSettingsPane(viewModel: viewModel)
                case .about:
                    AboutSettingsPane(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 780, minHeight: 520)
        .onChange(of: viewModel.selectedPane) { newPane in
            if newPane == .general {
                viewModel.refreshAccessibilityStatus()
            }
        }
    }

    private func paneTitle(_ pane: SettingsPane) -> String {
        switch pane {
        case .general: return l10n.t("settings.pane.general")
        case .actions: return l10n.t("settings.pane.actions")
        case .app: return l10n.t("settings.pane.app")
        case .about: return l10n.t("settings.pane.about")
        }
    }
}

// MARK: - General Pane

internal struct AccessibilityPermissionRowView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("settings.general.accessibility"))
                    Text(viewModel.isAccessibilityTrusted
                        ? l10n.t("settings.general.accessibility_granted")
                        : l10n.t("settings.general.accessibility_required"))
                        .font(.caption)
                        .foregroundColor(viewModel.isAccessibilityTrusted ? .green : .orange)
                }
                Spacer()
                Button(l10n.t("settings.general.refresh")) {
                    viewModel.refreshAccessibilityStatus()
                }
                Button(l10n.t("settings.general.open_system_settings")) {
                    viewModel.openAccessibilitySystemSettings()
                }
            }

            if !viewModel.isAccessibilityTrusted {
                HStack(alignment: .center, spacing: 12) {
                    if viewModel.accessibilityResetFailed {
                        Text(l10n.t("settings.general.accessibility_reset_failed"))
                            .font(.caption2)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if viewModel.isAdHocSigned {
                        Text(l10n.t("settings.general.accessibility_adhoc_hint"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(l10n.t("settings.general.reset_accessibility")) {
                        Task {
                            await viewModel.resetAccessibilityPermissionAndOpenSettings()
                        }
                    }
                    .controlSize(.small)
                    .disabled(viewModel.isResettingAccessibilityPermission)
                }
            }
        }
    }
}

private struct GeneralSettingsPane: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        Form {
            Section(l10n.t("settings.general.section.application")) {
                Toggle(l10n.t("settings.general.enable_bobclip"), isOn: $viewModel.isEnabled)
                Toggle(l10n.t("settings.general.show_menu_bar"), isOn: $viewModel.showMenuBarIcon)
                Toggle(l10n.t("settings.general.start_at_login"), isOn: $viewModel.launchAtLogin)

                Picker(l10n.t("settings.general.language"), selection: $viewModel.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.pickerLabel(in: l10n.language)).tag(lang)
                    }
                }

                AccessibilityPermissionRowView(viewModel: viewModel)
            }

            Section(l10n.t("settings.general.section.shortcuts")) {
                HotkeyRecorderView(title: l10n.t("settings.general.shortcut.appear"), shortcut: $viewModel.appearHotkey)
                HotkeyRecorderView(title: l10n.t("settings.general.shortcut.popup_again"), shortcut: $viewModel.popupAgainHotkey)
            }

            Section(l10n.t("settings.general.section.appearance")) {
                Picker(l10n.t("settings.general.position"), selection: $viewModel.popupPosition) {
                    Text(l10n.t("settings.general.position.above")).tag(PopupPosition.above)
                    Text(l10n.t("settings.general.position.below")).tag(PopupPosition.below)
                }

                Picker(l10n.t("settings.general.theme"), selection: $viewModel.popupTheme) {
                    Text(l10n.t("settings.general.theme.auto")).tag(PopupTheme.auto)
                    Text(l10n.t("settings.general.theme.auto_inverse")).tag(PopupTheme.autoInverse)
                    Text(l10n.t("settings.general.theme.light")).tag(PopupTheme.light)
                    Text(l10n.t("settings.general.theme.dark")).tag(PopupTheme.dark)
                }

                Picker(l10n.t("settings.general.size"), selection: $viewModel.popupSize) {
                    Text(l10n.t("settings.general.size.small")).tag(PopupSize.small)
                    Text(l10n.t("settings.general.size.normal")).tag(PopupSize.normal)
                    Text(l10n.t("settings.general.size.large")).tag(PopupSize.large)
                    Text(l10n.t("settings.general.size.extra_large")).tag(PopupSize.extraLarge)
                }

                Picker(l10n.t("settings.general.item_labels"), selection: $viewModel.presentationMode) {
                    Text(l10n.t("settings.general.presentation.automatic")).tag(BobClipCore.PresentationMode.automatic)
                    Text(l10n.t("settings.general.presentation.icon_only")).tag(BobClipCore.PresentationMode.iconOnly)
                    Text(l10n.t("settings.general.presentation.text_only")).tag(BobClipCore.PresentationMode.textOnly)
                    Text(l10n.t("settings.general.presentation.icon_and_text")).tag(BobClipCore.PresentationMode.iconAndText)
                }
            }

            Section(l10n.t("settings.general.section.triggers")) {
                Toggle(l10n.t("settings.general.trigger.drag"), isOn: $viewModel.dragTriggerEnabled)
                Toggle(l10n.t("settings.general.trigger.double_click"), isOn: $viewModel.doubleClickTriggerEnabled)
                Toggle(l10n.t("settings.general.trigger.shift_click"), isOn: $viewModel.shiftClickTriggerEnabled)
                Toggle(l10n.t("settings.general.trigger.hold"), isOn: $viewModel.holdTriggerEnabled)
                Toggle(l10n.t("settings.general.trigger.address_bar"), isOn: $viewModel.addressBarTriggerEnabled)
            }

            if viewModel.onOpenDebugConsole != nil {
                Section(l10n.t("settings.general.section.diagnostics")) {
                    Button(l10n.t("settings.general.open_debug_console")) {
                        viewModel.onOpenDebugConsole?()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Actions Pane

private struct ActionsSettingsPane: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared
    @State private var showNewDividerMenu = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbarHeader
                Divider()
                List(selection: $viewModel.selectedItemID) {
                    ForEach(viewModel.layoutItems) { item in
                        LayoutTreeRow(item: item, level: 0, viewModel: viewModel)
                    }
                    .onMove { source, destination in
                        viewModel.moveRootItems(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.inset)
            }
            .frame(width: 260)

            Divider()

            detailInspector
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $viewModel.showSnippetInstallSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text(l10n.t("settings.actions.snippet_sheet_title"))
                    .font(.headline)
                TextEditor(text: $viewModel.pendingSnippetText)
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 440, minHeight: 200)
                    .border(Color.secondary.opacity(0.25))
                HStack {
                    Spacer()
                    Button(l10n.t("common.cancel")) {
                        viewModel.showSnippetInstallSheet = false
                    }
                    Button(l10n.t("common.install")) {
                        viewModel.submitSnippetInstall()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
    }

    private var toolbarHeader: some View {
        HStack(spacing: 6) {
            Button {
                _ = viewModel.createFolder()
            } label: {
                Label(l10n.t("settings.actions.folder"), systemImage: "folder.badge.plus")
                    .labelStyle(.iconOnly)
            }
            .help(l10n.t("settings.actions.folder"))

            Menu {
                Button(l10n.t("settings.actions.separator")) { _ = viewModel.insertDivider(kind: .separator) }
                Button(l10n.t("settings.actions.section_break")) { _ = viewModel.insertDivider(kind: .sectionBreak) }
                Button(l10n.t("settings.actions.page_break")) { _ = viewModel.insertDivider(kind: .pageBreak) }
            } label: {
                Label(l10n.t("settings.actions.divider"), systemImage: "minus")
                    .labelStyle(.iconOnly)
            }
            .help(l10n.t("settings.actions.divider"))

            Menu {
                Button(l10n.t("settings.actions.install_from_file")) {
                    viewModel.installExtensionFromPanel()
                }
                Button(l10n.t("settings.actions.install_from_snippet")) {
                    viewModel.showSnippetInstallSheet = true
                }
            } label: {
                Label(l10n.t("settings.actions.install"), systemImage: "plus")
                    .labelStyle(.iconOnly)
            }
            .help(l10n.t("settings.actions.install"))

            Spacer()

            if let selected = viewModel.selectedItemID {
                Button {
                    _ = viewModel.moveItem(id: selected, direction: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .help(l10n.t("settings.actions.move_up"))

                Button {
                    _ = viewModel.moveItem(id: selected, direction: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .help(l10n.t("settings.actions.move_down"))
            }
        }
        .padding(8)
    }

    @ViewBuilder
    private var detailInspector: some View {
        if let item = viewModel.selectedItem() {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ItemEditorSection(item: item, viewModel: viewModel)

                    if let pkg = viewModel.packageForItem(item) {
                        Divider()
                        ExtensionMetadataSection(item: item, package: pkg, viewModel: viewModel)
                    }
                }
                .padding()
            }
        } else {
            Text(l10n.t("settings.actions.empty_selection"))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct LayoutTreeRow: View {
    let item: LayoutItemModel
    let level: Int
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    private var displayTitle: String {
        switch item.kind {
        case .separator: return l10n.t("settings.actions.row.separator")
        case .sectionBreak: return l10n.t("settings.actions.row.section_break")
        case .pageBreak: return l10n.t("settings.actions.row.page_break")
        case .action, .folder:
            let pkg = viewModel.packageForItem(item)
            if let custom = item.customTitle, !custom.isEmpty, custom != pkg?.name {
                return custom
            }
            if let pkg {
                return BobClipL10n.resolveLocalizedName(
                    defaultName: pkg.name,
                    localizedNames: pkg.localizedNames,
                    language: l10n.language
                )
            }
            return item.canonical
        }
    }

    var body: some View {
        Group {
            HStack(spacing: 8) {
                if level > 0 {
                    Spacer().frame(width: CGFloat(level) * 16)
                }
                Toggle("", isOn: Binding(
                    get: { item.enabled },
                    set: { _ in viewModel.toggleItemEnabled(id: item.id) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)

                LayoutItemIconView(
                    item: item,
                    viewModel: viewModel,
                    pointSize: 15,
                    dimWhenDisabled: true
                )

                Text(displayTitle)
                    .foregroundColor(item.enabled ? .primary : .secondary)
                    .lineLimit(1)

                Spacer()
            }
            .tag(item.id)

            if item.kind == .folder {
                ForEach(item.children.sorted { $0.sortKey < $1.sortKey }) { child in
                    LayoutTreeRow(item: child, level: level + 1, viewModel: viewModel)
                }
            }
        }
    }
}

private struct LayoutItemIconView: View {
    let item: LayoutItemModel
    @ObservedObject var viewModel: SettingsViewModel
    var pointSize: CGFloat = 16
    var dimWhenDisabled: Bool = true

    @State private var asyncImage: NSImage?

    private var effectiveSpecifier: IconSpecifier? {
        viewModel.effectiveIcon(for: item)
    }

    private var tintColorHex: String? {
        item.options["colorHex"]?.stringValue
    }

    private var isDimmed: Bool {
        dimWhenDisabled && !item.enabled
    }

    private var plainSystemSymbolName: String? {
        guard tintColorHex == nil,
              case .symbol(let name, let modifiers) = effectiveSpecifier,
              modifiers == IconModifier(),
              !IconRenderer.isCustomRenderedSymbol(name),
              NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil else {
            return nil
        }
        return name
    }

    private var asyncTaskKey: String {
        let specKey = effectiveSpecifier.map { IconSpecifierParser.format($0) } ?? "none"
        let pkgKey = viewModel.packageForItem(item)?.id ?? ""
        let fileCount = viewModel.filesByExtensionID[pkgKey]?.count ?? 0
        return "\(item.id.uuidString)|\(specKey)|\(tintColorHex ?? "")|\(fileCount)|\(Int(pointSize))"
    }

    var body: some View {
        let boxSize = pointSize + 2
        Group {
            if let symbolName = plainSystemSymbolName {
                Image(systemName: symbolName)
                    .font(.system(size: max(11, pointSize - 1), weight: .regular))
                    .foregroundColor(isDimmed ? .secondary : .primary)
            } else if let immediate = viewModel.renderImmediateItemIcon(for: item, pointSize: pointSize) {
                renderedNSImageView(immediate)
            } else if let asyncImage {
                renderedNSImageView(asyncImage)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: max(11, pointSize - 1), weight: .regular))
                    .foregroundColor(isDimmed ? .secondary : .primary)
            }
        }
        .frame(width: boxSize, height: boxSize)
        .task(id: asyncTaskKey) {
            if plainSystemSymbolName != nil
                || viewModel.renderImmediateItemIcon(for: item, pointSize: pointSize) != nil {
                asyncImage = nil
                return
            }
            asyncImage = await viewModel.renderAsyncItemIcon(for: item, pointSize: pointSize)
        }
    }

    @ViewBuilder
    private func renderedNSImageView(_ image: NSImage) -> some View {
        if image.isTemplate {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundColor(isDimmed ? .secondary : .primary)
        } else {
            Image(nsImage: image)
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .opacity(isDimmed ? 0.55 : 1.0)
        }
    }
}

private struct ItemEditorSection: View {
    let item: LayoutItemModel
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    private var isDivider: Bool {
        item.kind == .separator || item.kind == .sectionBreak || item.kind == .pageBreak
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isDivider ? l10n.t("settings.actions.kind.divider") : (item.kind == .folder ? l10n.t("settings.actions.kind.folder") : l10n.t("settings.actions.kind.action")))
                    .font(.headline)
                Spacer()
                Button(l10n.t("settings.actions.duplicate")) {
                    _ = viewModel.duplicateItem(id: item.id)
                }
                Button(l10n.t("settings.actions.remove"), role: .destructive) {
                    viewModel.deleteItem(id: item.id)
                }
            }

            if isDivider {
                Picker(l10n.t("settings.actions.style"), selection: Binding(
                    get: { item.kind },
                    set: { viewModel.updateItem(id: item.id, title: nil, kind: $0) }
                )) {
                    Text(l10n.t("settings.actions.separator")).tag(LayoutItemKind.separator)
                    Text(l10n.t("settings.actions.section_break")).tag(LayoutItemKind.sectionBreak)
                    Text(l10n.t("settings.actions.page_break")).tag(LayoutItemKind.pageBreak)
                }
            } else {
                TextField(
                    l10n.t("settings.actions.custom_title"),
                    text: Binding(
                        get: { item.customTitle ?? "" },
                        set: { viewModel.setItemCustomTitle(id: item.id, title: $0) }
                    )
                )
                .textFieldStyle(.roundedBorder)

                Picker(l10n.t("settings.actions.presentation"), selection: Binding(
                    get: { item.presentation },
                    set: { viewModel.updateItem(id: item.id, title: item.customTitle, presentation: $0) }
                )) {
                    Text(l10n.t("settings.general.presentation.automatic")).tag(BobClipCore.PresentationMode.automatic)
                    Text(l10n.t("settings.general.presentation.icon_only")).tag(BobClipCore.PresentationMode.iconOnly)
                    Text(l10n.t("settings.general.presentation.text_only")).tag(BobClipCore.PresentationMode.textOnly)
                    Text(l10n.t("settings.general.presentation.icon_and_text")).tag(BobClipCore.PresentationMode.iconAndText)
                }

                HStack {
                    Text(l10n.t("settings.actions.tint_color"))
                    TextField(
                        "#RRGGBB",
                        text: Binding(
                            get: { item.options["colorHex"]?.stringValue ?? "" },
                            set: { viewModel.setItemColorHex(id: item.id, colorHex: $0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: 110)

                    LayoutItemIconView(
                        item: item,
                        viewModel: viewModel,
                        pointSize: 18,
                        dimWhenDisabled: false
                    )

                    Button(l10n.t("settings.actions.pick_icon")) {
                        if let onOpen = viewModel.onOpenIconPicker {
                            onOpen(item.id)
                        } else {
                            let initial = viewModel.effectiveIcon(for: item).map {
                                IconSpecifierParser.format(
                                    ParsedIconSpecifier(
                                        specifier: $0,
                                        extra: IconExtraModifiers(colorHex: item.options["colorHex"]?.stringValue)
                                    )
                                )
                            }
                            IconPickerWindowController.shared.showIconPicker(initialSpecifier: initial) { parsed in
                                viewModel.updateItem(
                                    id: item.id,
                                    title: item.customTitle,
                                    colorHex: parsed.extra.colorHex,
                                    customIcon: parsed.specifier
                                )
                            }
                        }
                    }

                    if viewModel.hasCustomIconOverride(for: item) {
                        Button(l10n.t("common.clear")) {
                            viewModel.clearItemCustomIcon(id: item.id)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}

private struct ExtensionMetadataSection: View {
    let item: LayoutItemModel
    let package: ExtensionPackageSummary
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(BobClipL10n.resolveLocalizedName(
                        defaultName: package.name,
                        localizedNames: package.localizedNames,
                        language: l10n.language
                    ))
                        .font(.title3.weight(.semibold))
                    if let desc = package.description, !desc.isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                Button(l10n.t("settings.actions.view_source")) {
                    viewModel.triggerViewSource(for: item)
                }
            }

            if !package.options.isEmpty {
                Text(l10n.t("settings.actions.options"))
                    .font(.headline)

                ForEach(package.options) { option in
                    if viewModel.isOptionVisible(option, extensionId: package.id) {
                        ExtensionOptionControlRow(
                            extensionId: package.id,
                            option: option,
                            viewModel: viewModel
                        )
                        .padding(.leading, option.inset ? 16 : 0)
                    }
                }
            }
        }
    }
}

private struct ExtensionOptionControlRow: View {
    let extensionId: String
    let option: ExtensionOptionDefinition
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch option.type {
            case .heading:
                Text(option.label)
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)

            case .boolean:
                Toggle(option.label, isOn: Binding(
                    get: {
                        viewModel.optionValue(extensionId: extensionId, optionId: option.id, default: option.defaultValue)?.boolValue ?? false
                    },
                    set: { newValue in
                        viewModel.setOptionValue(.bool(newValue), extensionId: extensionId, optionId: option.id)
                    }
                ))

            case .string:
                Text(option.label).font(.caption.weight(.medium))
                TextField(option.label, text: Binding(
                    get: {
                        viewModel.optionValue(extensionId: extensionId, optionId: option.id, default: option.defaultValue)?.stringValue ?? ""
                    },
                    set: { newValue in
                        viewModel.setOptionValue(.string(newValue), extensionId: extensionId, optionId: option.id)
                    }
                ))
                .textFieldStyle(.roundedBorder)

            case .secret:
                let revealed = viewModel.isSecretVisible(extensionId: extensionId, optionId: option.id)
                Text(option.label).font(.caption.weight(.medium))
                HStack {
                    if revealed {
                        TextField(option.label, text: secretBinding)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField(option.label, text: secretBinding)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button(revealed ? l10n.t("settings.actions.secret.hide") : l10n.t("settings.actions.secret.show")) {
                        viewModel.toggleSecretVisibility(extensionId: extensionId, optionId: option.id)
                    }
                }

            case .multiple:
                Picker(option.label, selection: Binding(
                    get: {
                        viewModel.optionValue(extensionId: extensionId, optionId: option.id, default: option.defaultValue)?.stringValue
                            ?? option.values.first
                            ?? ""
                    },
                    set: { newValue in
                        viewModel.setOptionValue(.string(newValue), extensionId: extensionId, optionId: option.id)
                    }
                )) {
                    ForEach(option.values, id: \.self) { val in
                        Text(option.valueLabels[val] ?? val).tag(val)
                    }
                }

            case .integer:
                let current = viewModel.optionValue(extensionId: extensionId, optionId: option.id, default: option.defaultValue)?.intValue ?? 0
                HStack {
                    Text(option.label)
                    Spacer()
                    TextField(
                        "",
                        value: Binding(
                            get: { current },
                            set: { viewModel.setOptionValue(.int($0), extensionId: extensionId, optionId: option.id) }
                        ),
                        format: .number
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    Stepper("", value: Binding(
                        get: { current },
                        set: { viewModel.setOptionValue(.int($0), extensionId: extensionId, optionId: option.id) }
                    ))
                    .labelsHidden()
                }
            }

            if let desc = option.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var secretBinding: Binding<String> {
        Binding(
            get: {
                viewModel.optionValue(extensionId: extensionId, optionId: option.id, default: option.defaultValue)?.stringValue ?? ""
            },
            set: { newValue in
                viewModel.setOptionValue(.string(newValue), extensionId: extensionId, optionId: option.id)
            }
        )
    }
}

// MARK: - Apps & Rules Pane

private struct AppsRulesSettingsPane: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared
    @State private var newBundleId: String = ""
    @State private var newWebsitePattern: String = ""
    @State private var showRunningAppsPicker = false

    var body: some View {
        Form {
            Section(l10n.t("settings.apps.section.mode")) {
                Picker(l10n.t("settings.apps.mode"), selection: $viewModel.appRuleMode) {
                    Text(l10n.t("settings.apps.mode.exclude")).tag(AppRuleMode.exclude)
                    Text(l10n.t("settings.apps.mode.include_only")).tag(AppRuleMode.includeOnly)
                }
                .pickerStyle(.radioGroup)
            }

            Section(l10n.t("settings.apps.section.app_rules")) {
                HStack {
                    TextField(l10n.t("settings.apps.bundle_placeholder"), text: $newBundleId)
                        .textFieldStyle(.roundedBorder)
                    Button(l10n.t("settings.apps.add")) {
                        viewModel.addAppRule(bundleIdentifier: newBundleId)
                        newBundleId = ""
                    }
                    Button(l10n.t("settings.apps.running_apps")) {
                        viewModel.refreshRunningApps()
                        showRunningAppsPicker = true
                    }
                    .popover(isPresented: $showRunningAppsPicker) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l10n.t("settings.apps.select_running_app"))
                                .font(.headline)
                            List(viewModel.runningApps) { app in
                                Button {
                                    viewModel.addAppRule(bundleIdentifier: app.bundleIdentifier, displayName: app.localizedName)
                                    showRunningAppsPicker = false
                                } label: {
                                    HStack {
                                        Text(app.localizedName)
                                        Spacer()
                                        Text(app.bundleIdentifier)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(width: 340, height: 240)
                        }
                        .padding(10)
                    }
                }

                ForEach(viewModel.appRules) { rule in
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { rule.isEnabled },
                            set: { _ in viewModel.toggleAppRule(id: rule.id) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)

                        VStack(alignment: .leading) {
                            Text(rule.displayName ?? rule.bundleIdentifier)
                            Text(rule.bundleIdentifier)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            viewModel.removeAppRule(id: rule.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Section(l10n.t("settings.apps.section.website_rules")) {
                HStack {
                    TextField(l10n.t("settings.apps.website_placeholder"), text: $newWebsitePattern)
                        .textFieldStyle(.roundedBorder)
                    Button(l10n.t("settings.apps.add")) {
                        viewModel.addWebsiteRule(pattern: newWebsitePattern)
                        newWebsitePattern = ""
                    }
                }

                ForEach(viewModel.websiteRules) { rule in
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { rule.isEnabled },
                            set: { _ in viewModel.toggleWebsiteRule(id: rule.id) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)

                        Text(rule.pattern)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            viewModel.removeWebsiteRule(id: rule.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - About Pane

internal struct AboutSettingsPane: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    init(viewModel: SettingsViewModel = SettingsViewModel()) {
        self.viewModel = viewModel
    }

    private var displayedVersion: String {
        viewModel.hostMetadata?.version ?? AppInfo.version
    }

    private var displayedBuildNumber: String {
        viewModel.hostMetadata?.buildNumber ?? AppInfo.buildNumber
    }

    private var displayedBuildSummary: String {
        viewModel.hostMetadata?.buildSummaryString ?? AppInfo.buildSummaryString
    }

    private var appIconImage: NSImage {
        if let named = NSImage(named: "AppIcon") ?? NSImage(named: "BobClip") {
            return named
        }
        if let icnsURL = Bundle.main.url(forResource: "BobClip", withExtension: "icns")
            ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let fileImage = NSImage(contentsOf: icnsURL) {
            return fileImage
        }
        return NSApplication.shared.applicationIconImage
    }

    private var updateAlertPresented: Binding<Bool> {
        Binding(
            get: { viewModel.aboutUpdateAlert != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.aboutUpdateAlert = nil
                }
            }
        )
    }

    private var updateAlertTitle: String {
        switch viewModel.aboutUpdateAlert {
        case .upToDate:
            return l10n.format("update.alert.up_to_date_title_format", AppInfo.appName)
        case .failed:
            return l10n.t("update.alert.error_title")
        case .none:
            return ""
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            Image(nsImage: appIconImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)

            Text(AppInfo.appName)
                .font(.system(size: 22, weight: .bold))
                .padding(.top, 16)

            Text(l10n.format("settings.about.version_format", displayedVersion, displayedBuildNumber))
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .padding(.top, 10)
                .textSelection(.enabled)

            Text(displayedBuildSummary)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .padding(.top, 6)
                .textSelection(.enabled)

            VStack(alignment: .center, spacing: 8) {
                Button {
                    viewModel.checkForUpdates()
                } label: {
                    if viewModel.isCheckingForUpdates {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(l10n.t("settings.about.checking_updates"))
                        }
                    } else {
                        Text(l10n.t("settings.about.check_for_updates"))
                    }
                }
                .disabled(viewModel.isCheckingForUpdates)

                if let availableVersion = viewModel.availableUpdateVersion, !availableVersion.isEmpty {
                    Button(l10n.format("settings.about.update_available_format", availableVersion)) {
                        viewModel.onOpenSoftwareUpdate?()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                } else if viewModel.didConfirmUpToDate {
                    Text(l10n.t("settings.about.up_to_date_status"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Toggle(
                    l10n.t("settings.about.auto_update_toggle"),
                    isOn: $viewModel.automaticallyInstallUpdates
                )
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
            .padding(.top, 18)

            VStack(alignment: .center, spacing: 8) {
                HStack(spacing: 4) {
                    Text(l10n.t("settings.about.website_label"))
                        .font(.system(size: 13))
                    Link(AppInfo.websiteURLString, destination: AppInfo.websiteURL)
                        .font(.system(size: 13))
                }
                HStack(spacing: 4) {
                    Text(l10n.t("settings.about.github_label"))
                        .font(.system(size: 13))
                    Link(AppInfo.githubURLString, destination: AppInfo.githubURL)
                        .font(.system(size: 13))
                }
            }
            .padding(.top, 18)

            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert(
            updateAlertTitle,
            isPresented: updateAlertPresented,
            presenting: viewModel.aboutUpdateAlert
        ) { alert in
            switch alert {
            case .upToDate:
                Button(l10n.t("update.alert.ok"), role: .cancel) {}
            case .failed(_, let releaseURL):
                Button(l10n.t("update.button.open_release_page")) {
                    NSWorkspace.shared.open(releaseURL)
                }
                Button(l10n.t("update.alert.ok"), role: .cancel) {}
            }
        } message: { alert in
            switch alert {
            case .upToDate(let version):
                Text(l10n.format("update.alert.up_to_date_message_format", AppInfo.appName, version))
            case .failed(let message, _):
                Text(message)
            }
        }
    }
}
