import AppKit
import BobClipCore
import SwiftUI

/// View model for inspecting an extension package's loaded files, metadata, and snippet source.
@MainActor
public final class SourceViewerViewModel: ObservableObject {
    @Published public var package: ExtensionPackageSummary
    @Published public var files: [LoadedPackageFile]
    @Published public var selectedFilePath: String?

    public init(package: ExtensionPackageSummary, files: [LoadedPackageFile] = []) {
        self.package = package
        if files.isEmpty {
            self.files = Self.loadFilesFromDisk(packageURL: package.packageURL)
        } else {
            self.files = files
        }
        self.selectedFilePath = self.files.first(where: { !$0.isDirectory })?.relativePath
    }

    public var selectedFile: LoadedPackageFile? {
        guard let selectedFilePath else { return nil }
        return files.first { $0.relativePath == selectedFilePath }
    }

    public var extensionSnippetSummary: String {
        if let snippetFile = files.first(where: {
            let text = $0.textContent ?? ""
            return text.localizedCaseInsensitiveContains("#bobclip")
                || text.localizedCaseInsensitiveContains("#popclip")
        }), let content = snippetFile.textContent {
            return content
        }

        var lines: [String] = ["#bobclip"]
        lines.append("name: \(package.name)")
        lines.append("identifier: \(package.id)")
        if let version = package.version { lines.append("version: \(version)") }
        if let author = package.author { lines.append("author: \(author)") }
        if let desc = package.description { lines.append("description: \(desc)") }
        if !package.entitlements.isEmpty {
            let ents = package.entitlements.map(\.rawValue).sorted().joined(separator: ", ")
            lines.append("entitlements: [\(ents)]")
        }
        return lines.joined(separator: "\n")
    }

    public func copySelectedOrSnippet() {
        let text = selectedFile?.textContent ?? extensionSnippetSummary
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    public func copySnippetSummary() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(extensionSnippetSummary, forType: .string)
    }

    public func exportPackage() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = package.packageURL.lastPathComponent.isEmpty
            ? "\(package.name).bobclipext"
            : package.packageURL.lastPathComponent
        if panel.runModal() == .OK, let destination = panel.url {
            try? exportFiles(to: destination)
        }
    }

    public func exportFiles(to destinationURL: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        if files.count == 1, !files[0].isDirectory, package.isSnippet {
            try files[0].data.write(to: destinationURL, options: .atomic)
            return
        }
        try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        for file in files {
            let target = destinationURL.appendingPathComponent(file.relativePath)
            if file.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: target, options: .atomic)
            }
        }
    }

    private static func loadFilesFromDisk(packageURL: URL) -> [LoadedPackageFile] {
        let resolvedPackageURL = packageURL.standardizedFileURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedPackageURL.path, isDirectory: &isDir) else {
            return []
        }

        if !isDir.boolValue {
            let data = (try? Data(contentsOf: resolvedPackageURL)) ?? Data()
            return [
                LoadedPackageFile(
                    relativePath: resolvedPackageURL.lastPathComponent,
                    absoluteURL: resolvedPackageURL,
                    data: data,
                    isDirectory: false
                )
            ]
        }

        guard let enumerator = fm.enumerator(at: resolvedPackageURL, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        let basePrefix = resolvedPackageURL.path.hasSuffix("/") ? resolvedPackageURL.path : resolvedPackageURL.path + "/"
        var loaded: [LoadedPackageFile] = []
        for case let fileURL as URL in enumerator {
            let resolvedFile = fileURL.standardizedFileURL.resolvingSymlinksInPath()
            let rel: String
            if resolvedFile.path.hasPrefix(basePrefix) {
                rel = String(resolvedFile.path.dropFirst(basePrefix.count))
            } else {
                rel = resolvedFile.lastPathComponent
            }
            let isDirectory = (try? resolvedFile.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let data = isDirectory ? Data() : ((try? Data(contentsOf: resolvedFile)) ?? Data())
            loaded.append(
                LoadedPackageFile(
                    relativePath: rel,
                    absoluteURL: resolvedFile,
                    data: data,
                    isDirectory: isDirectory
                )
            )
        }
        return loaded.sorted { $0.relativePath < $1.relativePath }
    }
}

/// SwiftUI view displaying an extension's metadata, file tree, and source contents.
public struct SourceViewerView: View {
    @ObservedObject private var viewModel: SourceViewerViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    public init(viewModel: SourceViewerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HSplitView {
                List(viewModel.files.filter { !$0.isDirectory }, id: \.relativePath, selection: $viewModel.selectedFilePath) { file in
                    Label(file.relativePath, systemImage: "doc.text")
                        .tag(file.relativePath)
                }
                .frame(minWidth: 190, idealWidth: 220)

                VStack(alignment: .leading, spacing: 0) {
                    metadataSummaryBox
                    Divider()
                    ScrollView {
                        Text(displayContent)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                }
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 680, minHeight: 460)
    }

    private var displayContent: String {
        if let file = viewModel.selectedFile {
            return file.textContent ?? l10n.format("source.binary_data_format", file.data.count)
        }
        return viewModel.extensionSnippetSummary
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(BobClipL10n.resolveLocalizedName(
                    defaultName: viewModel.package.name,
                    localizedNames: viewModel.package.localizedNames,
                    language: l10n.language
                ))
                    .font(.headline)
                Text(viewModel.package.id)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(l10n.t("source.copy_snippet")) {
                viewModel.copySnippetSummary()
            }
            Button(l10n.t("source.copy_file")) {
                viewModel.copySelectedOrSnippet()
            }
            Button(l10n.t("source.export_package")) {
                viewModel.exportPackage()
            }
        }
        .padding(10)
    }

    private var metadataSummaryBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                if let version = viewModel.package.version {
                    Text(l10n.format("source.version_format", version))
                }
                if let author = viewModel.package.author {
                    Text(l10n.format("source.author_format", author))
                }
                if !viewModel.package.entitlements.isEmpty {
                    let ents = viewModel.package.entitlements.map(\.rawValue).sorted().joined(separator: ", ")
                    Text(l10n.format("source.entitlements_format", ents))
                }
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06))
    }
}
