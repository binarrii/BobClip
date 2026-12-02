import AppKit
import BobClipCore
import CoreServices
import Foundation

// MARK: - Dictionary Services

public protocol DictionaryLookupProviding: Sendable {
    func hasDefinition(for term: String) -> Bool
    func definition(for term: String) -> String?
}

/// CoreServices Dictionary Services implementation (`DCSCopyTextDefinition`).
public struct CoreServicesDictionaryLookup: DictionaryLookupProviding, Sendable {
    public init() {}

    public func hasDefinition(for term: String) -> Bool {
        definition(for: term) != nil
    }

    public func definition(for term: String) -> String? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = CFRange(location: 0, length: (trimmed as NSString).length)
        guard let unmanaged = DCSCopyTextDefinition(nil, trimmed as CFString, range) else {
            return nil
        }
        let result = unmanaged.takeRetainedValue() as String
        return result.isEmpty ? nil : result
    }
}

// MARK: - Spell Checking

public struct SpellCheckResult: Codable, Sendable, Equatable, Hashable {
    public var word: String
    public var location: Int
    public var length: Int
    public var language: String
    public var guesses: [String]

    public init(word: String, location: Int, length: Int, language: String, guesses: [String]) {
        self.word = word
        self.location = location
        self.length = length
        self.language = language
        self.guesses = guesses
    }
}

public protocol SpellChecking: Sendable {
    func preferredLanguages() async -> [String]
    func checkFirstMisspelling(in text: String, language: String) async -> SpellCheckResult?
    func localizedLanguageName(for code: String) -> String
}

/// AppKit `NSSpellChecker` adapter supporting dual-language spellcheck and guesses.
public struct NSSpellCheckerAdapter: SpellChecking, Sendable {
    public init() {}

    public func preferredLanguages() async -> [String] {
        await MainActor.run {
            let checker = NSSpellChecker.shared
            let preferred = checker.userPreferredLanguages
            if !preferred.isEmpty {
                return preferred
            }
            return [checker.language()]
        }
    }

    public func checkFirstMisspelling(in text: String, language: String) async -> SpellCheckResult? {
        await MainActor.run {
            let checker = NSSpellChecker.shared
            let nsString = text as NSString
            let fullRange = NSRange(location: 0, length: nsString.length)
            let misspelledRange = checker.checkSpelling(
                of: text,
                startingAt: 0,
                language: language,
                wrap: false,
                inSpellDocumentWithTag: 0,
                wordCount: nil
            )
            guard misspelledRange.location != NSNotFound,
                  misspelledRange.length > 0,
                  NSMaxRange(misspelledRange) <= fullRange.length else {
                return nil
            }
            let word = nsString.substring(with: misspelledRange)
            let guesses = checker.guesses(
                forWordRange: misspelledRange,
                in: text,
                language: language,
                inSpellDocumentWithTag: 0
            ) ?? []
            return SpellCheckResult(
                word: word,
                location: misspelledRange.location,
                length: misspelledRange.length,
                language: language,
                guesses: guesses
            )
        }
    }

    public func localizedLanguageName(for code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)
            ?? Locale.current.localizedString(forIdentifier: code)
            ?? code
    }
}

// MARK: - macOS Services

public protocol ServicePerforming: Sendable {
    func performService(named serviceName: String, inputText: String) async throws -> Bool
}

public struct MacOSServicePerformer: ServicePerforming, Sendable {
    public init() {}

    public func performService(named serviceName: String, inputText: String) async throws -> Bool {
        await MainActor.run {
            let pasteboard = NSPasteboard.withUniqueName()
            pasteboard.clearContents()
            pasteboard.setString(inputText, forType: .string)
            return NSPerformService(serviceName, pasteboard)
        }
    }
}

// MARK: - Finder File Reveal & Sharing

public protocol FileRevealing: Sendable {
    func revealFile(at url: URL) async throws
    func fileExists(atPath path: String) -> Bool
}

public extension FileRevealing {
    func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
}

public struct MacOSFileRevealer: FileRevealing, Sendable {
    public init() {}

    public func revealFile(at url: URL) async throws {
        await MainActor.run {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

public protocol SharePresenting: Sendable {
    func share(items: [String]) async throws
}

public struct MacOSSharePresenter: SharePresenting, Sendable {
    public init() {}

    public func share(items: [String]) async throws {
        await MainActor.run {
            let picker = NSSharingServicePicker(items: items)
            if let window = NSApp?.keyWindow ?? NSApp?.mainWindow,
               let contentView = window.contentView {
                let rect = NSRect(x: contentView.bounds.midX, y: contentView.bounds.midY, width: 1, height: 1)
                picker.show(relativeTo: rect, of: contentView, preferredEdge: .minY)
            }
        }
    }
}

// MARK: - Runtime Environment Bundle

/// Injectable macOS system services used by `JSRuntimeEngine`, `ActionExecutor`, and `BuiltInExtensionsCatalog`.
public struct RuntimeSystemServices: Sendable {
    public var dictionaryLookup: any DictionaryLookupProviding
    public var spellChecker: any SpellChecking
    public var servicePerformer: any ServicePerforming
    public var fileRevealer: any FileRevealing
    public var sharePresenter: any SharePresenting
    public var pasteboard: (any PasteboardControlling)?
    public var onOpenSettings: (@Sendable () async -> Void)?

    public init(
        dictionaryLookup: any DictionaryLookupProviding = CoreServicesDictionaryLookup(),
        spellChecker: any SpellChecking = NSSpellCheckerAdapter(),
        servicePerformer: any ServicePerforming = MacOSServicePerformer(),
        fileRevealer: any FileRevealing = MacOSFileRevealer(),
        sharePresenter: any SharePresenting = MacOSSharePresenter(),
        pasteboard: (any PasteboardControlling)? = nil,
        onOpenSettings: (@Sendable () async -> Void)? = nil
    ) {
        self.dictionaryLookup = dictionaryLookup
        self.spellChecker = spellChecker
        self.servicePerformer = servicePerformer
        self.fileRevealer = fileRevealer
        self.sharePresenter = sharePresenter
        self.pasteboard = pasteboard
        self.onOpenSettings = onOpenSettings
    }
}
