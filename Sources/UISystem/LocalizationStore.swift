import BobClipCore
import Combine
import Foundation

/// Observable SwiftUI localization store subscribing to `BobClipL10n` language changes.
@MainActor
public final class LocalizationStore: ObservableObject {
    public static let shared = LocalizationStore()

    @Published public private(set) var language: AppLanguage

    private var cancellable: AnyCancellable?

    public init(l10n: BobClipL10n = .shared) {
        self.language = l10n.currentLanguage
        self.cancellable = NotificationCenter.default
            .publisher(for: .bobClipLanguageDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                if let next = notification.object as? AppLanguage {
                    self?.language = next
                } else {
                    self?.language = l10n.currentLanguage
                }
            }
    }

    public func t(_ key: String) -> String {
        BobClipL10n.shared.string(key, language: language)
    }

    public func format(_ key: String, _ args: CVarArg...) -> String {
        let template = t(key)
        let concrete = AppLanguage.resolve(selection: language)
        return String(format: template, locale: Locale(identifier: concrete.rawValue), arguments: args)
    }
}
