import AppKit
import BobClipCore
import SwiftUI
import UniformTypeIdentifiers

/// Source tab inside the standalone Icon Picker.
public enum IconPickerSourceTab: String, CaseIterable, Sendable, Identifiable {
    case iconify = "Iconify"
    case sfSymbols = "SF Symbols"
    case monogram = "Monogram"
    case localFile = "Local File"

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .iconify: return BobClipL10n.shared.string("icon_picker.tab.iconify")
        case .sfSymbols: return BobClipL10n.shared.string("icon_picker.tab.sf_symbols")
        case .monogram: return BobClipL10n.shared.string("icon_picker.tab.monogram")
        case .localFile: return BobClipL10n.shared.string("icon_picker.tab.local_file")
        }
    }
}

/// Observable state backing `IconPickerView`.
@MainActor
public final class IconPickerViewModel: ObservableObject {
    @Published public var selectedTab: IconPickerSourceTab = .sfSymbols

    // Iconify search state
    @Published public var iconifyQuery: String = ""
    @Published public var iconifyResults: [IconifySearchResult] = []
    @Published public var selectedIconifyID: String?
    @Published public var isSearchingIconify: Bool = false
    @Published public var iconifyError: String?

    // SF Symbols browser state
    @Published public var symbolQuery: String = ""
    @Published public var selectedSymbolName: String = "star"

    // Monogram state
    @Published public var monogramText: String = "AB" {
        didSet {
            if monogramText.count > 3 {
                monogramText = String(monogramText.prefix(3))
            }
        }
    }

    // Local file state
    @Published public var localFilePath: String = ""

    // Modifiers
    @Published public var shape: IconShape?
    @Published public var isFilled: Bool = false
    @Published public var isStrikethrough: Bool = false
    @Published public var isMonospaced: Bool = false
    @Published public var preserveColor: Bool = false
    @Published public var preserveAspect: Bool = false
    @Published public var flipHorizontal: Bool = false
    @Published public var flipVertical: Bool = false
    @Published public var rotationDegrees: Double = 0
    @Published public var scale: Double = 1.0
    @Published public var moveX: Double = 0
    @Published public var moveY: Double = 0
    @Published public var colorHex: String = ""

    // Preview & feedback
    @Published public var previewImage: NSImage?
    @Published public var copiedConfirmation: Bool = false

    private let renderer: IconRenderer
    private let searchService: IconifySearchService
    private var previewTask: Task<Void, Never>?

    public static let curatedSFSymbols: [String] = [
        "star", "sparkles", "magnifyingglass", "doc.on.doc", "scissors",
        "doc.on.clipboard", "clipboard", "link", "paperplane", "envelope",
        "folder", "doc.viewfinder", "character.book.closed", "book.closed",
        "textformat.abc.dottedunderline", "textformat.abc", "globe", "terminal",
        "chevron.left.forwardslash.chevron.right", "bolt", "wand.and.stars",
        "highlighter", "pencil", "trash", "square.and.arrow.up", "arrow.down.doc",
        "bookmark", "tag", "flag", "eye", "gearshape", "ellipsis.circle",
        "checkmark.circle", "xmark.circle", "plus.circle", "minus.circle",
        "arrow.clockwise", "arrow.uturn.backward", "list.bullet", "text.alignleft",
        "translate", "quote.bubble", "bubble.left", "bell", "lock", "key"
    ]

    public init(
        initialSpecifier: String? = nil,
        renderer: IconRenderer = IconRenderer(),
        searchService: IconifySearchService = IconifySearchService()
    ) {
        self.renderer = renderer
        self.searchService = searchService
        if let initialSpecifier, let parsed = IconSpecifierParser.parse(initialSpecifier) {
            applyParsedSpecifier(parsed)
        }
        schedulePreviewRefresh()
    }

    public var filteredSFSymbols: [String] {
        let query = symbolQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return Self.curatedSFSymbols }
        return Self.curatedSFSymbols.filter { $0.lowercased().contains(query) }
    }

    public func renderImmediateSymbolPreview(named symbolName: String, pointSize: CGFloat = 22) -> NSImage? {
        renderer.renderImmediateNSImage(
            ParsedIconSpecifier(specifier: .symbol(name: symbolName)),
            pointSize: pointSize
        )
    }

    public var currentParsedSpecifier: ParsedIconSpecifier {
        let modifiers = IconModifier(
            shape: shape,
            isFilled: isFilled,
            preserveColor: preserveColor,
            isMonochrome: false,
            flipHorizontal: flipHorizontal,
            flipVertical: flipVertical,
            rotationDegrees: rotationDegrees == 0 ? nil : rotationDegrees,
            scale: abs(scale - 1.0) < 0.001 ? nil : scale
        )
        let extra = IconExtraModifiers(
            isStrikethrough: isStrikethrough,
            isMonospaced: isMonospaced,
            preserveAspect: preserveAspect,
            moveX: moveX,
            moveY: moveY,
            colorHex: IconSpecifierParser.normalizeHexColor(colorHex)
        )

        let specifier: IconSpecifier
        switch selectedTab {
        case .iconify:
            let iconId = selectedIconifyID ?? "mdi:star"
            specifier = .iconify(name: iconId, modifiers: modifiers)
        case .sfSymbols:
            let symbol = selectedSymbolName.isEmpty ? "star" : selectedSymbolName
            specifier = .symbol(name: symbol, modifiers: modifiers)
        case .monogram:
            let mono = monogramText.isEmpty ? "A" : String(monogramText.prefix(3))
            specifier = .text(mono, modifiers: modifiers)
        case .localFile:
            let path = localFilePath.isEmpty ? "icon.svg" : localFilePath
            specifier = .localFile(path: path, modifiers: modifiers)
        }
        return ParsedIconSpecifier(specifier: specifier, extra: extra)
    }

    public var specifierString: String {
        currentParsedSpecifier.canonicalString
    }

    public func applyParsedSpecifier(_ parsed: ParsedIconSpecifier) {
        switch parsed.specifier {
        case .iconify(let name, _):
            selectedTab = .iconify
            selectedIconifyID = name
        case .symbol(let name, _):
            selectedTab = .sfSymbols
            selectedSymbolName = name
        case .text(let value, _):
            selectedTab = .monogram
            monogramText = String(value.prefix(3))
        case .localFile(let path, _):
            selectedTab = .localFile
            localFilePath = path
        case .bundle(let path, _):
            selectedTab = .sfSymbols
            selectedSymbolName = path
        case .dataURI, .http:
            selectedTab = .sfSymbols
        }

        let mods = parsed.modifiers
        shape = mods.shape
        isFilled = mods.isFilled
        preserveColor = mods.preserveColor
        flipHorizontal = mods.flipHorizontal
        flipVertical = mods.flipVertical
        rotationDegrees = mods.rotationDegrees ?? 0
        scale = mods.scale ?? 1.0

        isStrikethrough = parsed.extra.isStrikethrough
        isMonospaced = parsed.extra.isMonospaced
        preserveAspect = parsed.extra.preserveAspect
        moveX = parsed.extra.moveX
        moveY = parsed.extra.moveY
        colorHex = parsed.extra.colorHex ?? ""
        schedulePreviewRefresh()
    }

    public func searchIconify() async {
        let query = iconifyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            iconifyResults = []
            iconifyError = nil
            return
        }
        isSearchingIconify = true
        iconifyError = nil
        do {
            let results = try await searchService.search(query: query)
            iconifyResults = results
            if selectedIconifyID == nil {
                selectedIconifyID = results.first?.id
            }
        } catch {
            iconifyError = error.localizedDescription
        }
        isSearchingIconify = false
        schedulePreviewRefresh()
    }

    public func pickLocalFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.svg, .png, .pdf]
        if panel.runModal() == .OK, let url = panel.url {
            localFilePath = url.lastPathComponent
            selectedTab = .localFile
            schedulePreviewRefresh(baseURL: url.deletingLastPathComponent())
        }
    }

    public func copySpecifierToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(specifierString, forType: .string)
        copiedConfirmation = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            self?.copiedConfirmation = false
        }
    }

    public func schedulePreviewRefresh(baseURL: URL? = nil) {
        previewTask?.cancel()
        let parsed = currentParsedSpecifier
        previewTask = Task { [weak self, renderer] in
            guard let self else { return }
            let rendered = try? await renderer.renderNSImage(
                parsed,
                pointSize: 56,
                scaleFactor: 2.0,
                packageBaseURLOverride: baseURL
            )
            if !Task.isCancelled {
                self.previewImage = rendered
            }
        }
    }

    public func resetModifiers() {
        shape = nil
        isFilled = false
        isStrikethrough = false
        isMonospaced = false
        preserveColor = false
        preserveAspect = false
        flipHorizontal = false
        flipVertical = false
        rotationDegrees = 0
        scale = 1.0
        moveX = 0
        moveY = 0
        colorHex = ""
        schedulePreviewRefresh()
    }
}

/// SwiftUI view for browsing, customizing, previewing, and copying BobClip icon specifiers.
public struct IconPickerView: View {
    @ObservedObject private var viewModel: IconPickerViewModel
    @ObservedObject private var l10n = LocalizationStore.shared
    private let onSelect: ((ParsedIconSpecifier) -> Void)?

    public init(
        viewModel: IconPickerViewModel,
        onSelect: ((ParsedIconSpecifier) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: 0) {
            sourceColumn
                .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            inspectorColumn
                .frame(width: 280)
                .frame(maxHeight: .infinity)
        }
        .frame(minWidth: 660, minHeight: 480)
        .onChange(of: viewModel.selectedTab) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.selectedSymbolName) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.selectedIconifyID) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.monogramText) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.shape) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.isFilled) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.isStrikethrough) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.isMonospaced) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.preserveColor) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.preserveAspect) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.flipHorizontal) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.flipVertical) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.rotationDegrees) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.scale) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.moveX) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.moveY) { _ in viewModel.schedulePreviewRefresh() }
        .onChange(of: viewModel.colorHex) { _ in viewModel.schedulePreviewRefresh() }
    }

    private var sourceColumn: some View {
        VStack(spacing: 12) {
            Picker(l10n.t("icon_picker.source"), selection: $viewModel.selectedTab) {
                ForEach(IconPickerSourceTab.allCases) { tab in
                    Text(tab.localizedTitle).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding([.top, .horizontal])

            switch viewModel.selectedTab {
            case .iconify:
                iconifyTab
            case .sfSymbols:
                sfSymbolsTab
            case .monogram:
                monogramTab
            case .localFile:
                localFileTab
            }
        }
    }

    private var iconifyTab: some View {
        VStack(spacing: 10) {
            HStack {
                TextField(l10n.t("icon_picker.iconify.placeholder"), text: $viewModel.iconifyQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await viewModel.searchIconify() }
                    }
                Button(l10n.t("common.search")) {
                    Task { await viewModel.searchIconify() }
                }
                .disabled(viewModel.isSearchingIconify)
            }
            .padding(.horizontal)

            if viewModel.isSearchingIconify {
                ProgressView(l10n.t("icon_picker.iconify.searching"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.iconifyError {
                Text(error)
                    .foregroundColor(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.iconifyResults.isEmpty {
                Text(l10n.t("icon_picker.iconify.empty"))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(viewModel.iconifyResults) { result in
                            Button {
                                viewModel.selectedIconifyID = result.id
                            } label: {
                                VStack(spacing: 4) {
                                    Text(result.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Text(result.prefix)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(viewModel.selectedIconifyID == result.id ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private var sfSymbolsTab: some View {
        VStack(spacing: 10) {
            TextField(l10n.t("icon_picker.symbols.placeholder"), text: $viewModel.symbolQuery)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 8)], spacing: 8) {
                    ForEach(viewModel.filteredSFSymbols, id: \.self) { symbolName in
                        Button {
                            viewModel.selectedSymbolName = symbolName
                        } label: {
                            VStack(spacing: 4) {
                                if IconRenderer.isCustomRenderedSymbol(symbolName),
                                   let customImage = viewModel.renderImmediateSymbolPreview(named: symbolName, pointSize: 22) {
                                    Image(nsImage: customImage)
                                        .renderingMode(.template)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 22, height: 22)
                                        .frame(height: 26)
                                } else {
                                    Image(systemName: symbolName)
                                        .font(.system(size: 20))
                                        .frame(height: 26)
                                }
                                Text(symbolName)
                                    .font(.system(size: 9))
                                    .lineLimit(1)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(viewModel.selectedSymbolName == symbolName ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08))
                            )
                        }
                        .buttonStyle(.plain)
                        .help(symbolName)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var monogramTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("icon_picker.monogram.prompt"))
                .font(.headline)
            TextField(l10n.t("icon_picker.monogram.placeholder"), text: $viewModel.monogramText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 160)
            Toggle(l10n.t("icon_picker.monogram.monospaced"), isOn: $viewModel.isMonospaced)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var localFileTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("icon_picker.local.prompt"))
                .font(.headline)
            HStack {
                TextField(l10n.t("icon_picker.local.placeholder"), text: $viewModel.localFilePath)
                    .textFieldStyle(.roundedBorder)
                Button(l10n.t("icon_picker.local.choose_file")) {
                    viewModel.pickLocalFile()
                }
            }
            Text(l10n.t("icon_picker.local.note"))
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inspectorColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Spacer()
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.secondary.opacity(0.1))
                            .frame(width: 84, height: 84)
                        if let preview = viewModel.previewImage {
                            Image(nsImage: preview)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 56, height: 56)
                        } else {
                            Image(systemName: "photo")
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                }

                Group {
                    Text(l10n.t("icon_picker.modifier.shape"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Picker(l10n.t("icon_picker.modifier.shape"), selection: $viewModel.shape) {
                        Text(l10n.t("icon_picker.modifier.shape_none")).tag(IconShape?.none)
                        ForEach(IconShape.allCases, id: \.self) { shape in
                            Text(shapeDisplayName(shape)).tag(IconShape?.some(shape))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                Group {
                    Toggle(l10n.t("icon_picker.modifier.filled"), isOn: $viewModel.isFilled)
                    Toggle(l10n.t("icon_picker.modifier.strikethrough"), isOn: $viewModel.isStrikethrough)
                    Toggle(l10n.t("icon_picker.modifier.monospaced"), isOn: $viewModel.isMonospaced)
                    Toggle(l10n.t("icon_picker.modifier.preserve_color"), isOn: $viewModel.preserveColor)
                    Toggle(l10n.t("icon_picker.modifier.preserve_aspect"), isOn: $viewModel.preserveAspect)
                    HStack {
                        Toggle(l10n.t("icon_picker.modifier.flip_x"), isOn: $viewModel.flipHorizontal)
                        Toggle(l10n.t("icon_picker.modifier.flip_y"), isOn: $viewModel.flipVertical)
                    }
                }
                .toggleStyle(.checkbox)

                Group {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.format("icon_picker.modifier.rotate_format", Int(viewModel.rotationDegrees)))
                            .font(.caption)
                        Slider(value: $viewModel.rotationDegrees, in: -180...180, step: 15)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.format("icon_picker.modifier.scale_format", viewModel.scale))
                            .font(.caption)
                        Slider(value: $viewModel.scale, in: 0.4...2.0, step: 0.05)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.format("icon_picker.modifier.move_format", viewModel.moveX, viewModel.moveY))
                            .font(.caption)
                        HStack {
                            Slider(value: $viewModel.moveX, in: -0.5...0.5, step: 0.05)
                            Slider(value: $viewModel.moveY, in: -0.5...0.5, step: 0.05)
                        }
                    }
                    HStack {
                        Text(l10n.t("icon_picker.modifier.tint"))
                            .font(.caption)
                        TextField("#RRGGBB", text: $viewModel.colorHex)
                            .textFieldStyle(.roundedBorder)
                        if !viewModel.colorHex.isEmpty {
                            Button(l10n.t("common.clear")) {
                                viewModel.colorHex = ""
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                Divider()

                Text(viewModel.specifierString)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))

                HStack {
                    Button(viewModel.copiedConfirmation ? l10n.t("icon_picker.copied") : l10n.t("icon_picker.copy_specifier")) {
                        viewModel.copySpecifierToPasteboard()
                    }
                    .buttonStyle(.borderedProminent)

                    if let onSelect {
                        Button(l10n.t("common.use")) {
                            onSelect(viewModel.currentParsedSpecifier)
                        }
                    }

                    Spacer()

                    Button(l10n.t("common.reset")) {
                        viewModel.resetModifiers()
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding()
        }
    }

    private func shapeDisplayName(_ shape: IconShape) -> String {
        switch shape {
        case .circle: return l10n.t("icon_picker.modifier.shape_circle")
        case .square: return l10n.t("icon_picker.modifier.shape_square")
        case .search: return l10n.t("icon_picker.modifier.shape_search")
        }
    }
}
