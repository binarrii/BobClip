import BobClipCore
import Foundation

/// Loads extension bundles, archives, configs, and snippets from disk or raw data.
public struct ExtensionPackageLoader: Sendable {
    public let signatureVerifier: ExtensionSignatureVerifier

    public init(signatureVerifier: ExtensionSignatureVerifier = ExtensionSignatureVerifier()) {
        self.signatureVerifier = signatureVerifier
    }

    /// Loads an extension from a filesystem URL (bundle, archive, plist config, or text snippet).
    public func loadExtension(at url: URL) throws -> ParsedExtensionPackage {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ExtensionParserError.fileReadFailed("Path does not exist: \(url.path)")
        }

        if isDirectory.boolValue {
            let files = try readDirectoryFiles(at: url)
            return try ExtensionParser.parseBundle(
                files: files,
                packageURL: url,
                format: .directory,
                signatureVerifier: signatureVerifier
            )
        }

        let ext = url.pathExtension.lowercased()
        let data = try Data(contentsOf: url)

        switch ext {
        case "popclipextz", "bobclipextz", "zip":
            return try ExtensionParser.parseZipArchive(
                data: data,
                archiveURL: url,
                signatureVerifier: signatureVerifier
            )
        case "bobclipconfig", "popclipconfig", "plist":
            return try ExtensionParser.parsePropertyListConfig(
                data: data,
                sourceURL: url,
                files: [LoadedPackageFile(relativePath: url.lastPathComponent, absoluteURL: url, data: data)],
                signatureVerifier: signatureVerifier
            )
        case "bobcliptxt", "popcliptxt", "txt", "js", "ts", "applescript", "sh", "zsh", "yaml", "yml", "json":
            guard let text = String(data: data, encoding: .utf8) else {
                throw ExtensionParserError.fileReadFailed("Unable to decode UTF-8 text from \(url.lastPathComponent)")
            }
            return try ExtensionParser.parseSnippet(text, sourceURL: url)
        default:
            // Try ZIP signature PK\x03\x04 first, then snippet, then config
            if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
                return try ExtensionParser.parseZipArchive(
                    data: data,
                    archiveURL: url,
                    signatureVerifier: signatureVerifier
                )
            }
            if let text = String(data: data, encoding: .utf8) {
                if let snippet = try? ExtensionParser.parseSnippet(text, sourceURL: url) {
                    return snippet
                }
            }
            return try ExtensionParser.parsePropertyListConfig(
                data: data,
                sourceURL: url,
                files: [LoadedPackageFile(relativePath: url.lastPathComponent, absoluteURL: url, data: data)],
                signatureVerifier: signatureVerifier
            )
        }
    }

    /// Loads an extension from raw ZIP extension archive bytes (e.g. received from `bobclip://install-zip`).
    public func loadExtension(fromArchiveData data: Data, archiveName: String = "Extension.bobclipextz") throws -> ParsedExtensionPackage {
        let tempArchiveURL = FileManager.default.temporaryDirectory.appendingPathComponent(archiveName)
        return try ExtensionParser.parseZipArchive(
            data: data,
            archiveURL: tempArchiveURL,
            signatureVerifier: signatureVerifier
        )
    }

    /// Extracts an extension archive into an isolated destination directory (e.g. Application Support/Extensions).
    public func installArchive(
        data: Data,
        destinationDirectory: URL,
        packageName: String
    ) throws -> (installedURL: URL, package: ParsedExtensionPackage) {
        let parsed = try loadExtension(fromArchiveData: data, archiveName: packageName)
        let folderName = packageName.hasSuffix(".popclipext") || packageName.hasSuffix(".bobclipext")
            ? packageName
            : "\(parsed.summary.id).bobclipext"
        let targetDir = destinationDirectory.appendingPathComponent(folderName, isDirectory: true)

        let fm = FileManager.default
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        for file in parsed.files where !file.relativePath.isEmpty {
            let destFile = targetDir.appendingPathComponent(file.relativePath, isDirectory: file.isDirectory)
            if file.isDirectory {
                try fm.createDirectory(at: destFile, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: destFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: destFile, options: .atomic)
            }
        }

        let reloaded = try loadExtension(at: targetDir)
        return (targetDir, reloaded)
    }

    /// Discovers and loads all valid extensions in a directory.
    public func loadExtensions(in directoryURL: URL) -> [ParsedExtensionPackage] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let supportedExtensions: Set<String> = [
            "bobclipext", "popclipext",
            "bobclipextz", "popclipextz",
            "bobcliptxt", "popcliptxt",
            "bobclipconfig", "popclipconfig"
        ]
        return children.compactMap { url in
            guard supportedExtensions.contains(url.pathExtension.lowercased()) else {
                return nil
            }
            return try? loadExtension(at: url)
        }
    }

    private func readDirectoryFiles(at rootURL: URL) throws -> [LoadedPackageFile] {
        let fm = FileManager.default
        let standardizedRoot = rootURL.standardizedFileURL
        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            throw ExtensionParserError.fileReadFailed("Could not enumerate directory \(rootURL.path)")
        }

        var files: [LoadedPackageFile] = []
        let rootPrefix = standardizedRoot.path.hasSuffix("/") ? standardizedRoot.path : standardizedRoot.path + "/"

        while let itemURL = enumerator.nextObject() as? URL {
            let stdItem = itemURL.standardizedFileURL
            guard stdItem.path.hasPrefix(rootPrefix) else { continue }
            let relative = String(stdItem.path.dropFirst(rootPrefix.count))
            if relative.isEmpty || relative == ".DS_Store" || relative.hasPrefix("__MACOSX") {
                continue
            }
            let values = try stdItem.resourceValues(forKeys: [.isDirectoryKey])
            let isDir = values.isDirectory ?? false
            let data = isDir ? Data() : try Data(contentsOf: stdItem)
            files.append(LoadedPackageFile(
                relativePath: relative,
                absoluteURL: stdItem,
                data: data,
                isDirectory: isDir
            ))
        }
        return files
    }
}
