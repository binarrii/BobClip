import XCTest
@testable import BobClipCore
import Foundation

final class LocalizationTests: XCTestCase {
    func testSystemLocaleResolutionAcrossAllSupportedLanguages() {
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["es-ES"]), .spanish)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["es-419"]), .spanish)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-Hans-CN"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-CN"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-SG"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-HK"]), .traditionalChineseHK)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-Hant-HK"]), .traditionalChineseHK)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-TW"]), .traditionalChineseHK)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["zh-MO"]), .traditionalChineseHK)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: ["fr-FR"]), .english)
        XCTAssertEqual(AppLanguage.resolve(selection: .system, preferredLanguages: []), .english)

        // Explicit language selection overrides system preferredLanguages
        XCTAssertEqual(AppLanguage.resolve(selection: .traditionalChineseHK, preferredLanguages: ["en-US"]), .traditionalChineseHK)
    }

    func testAllTranslationTablesHave100PercentKeyParity() {
        let allKeys = Set(BobClipL10n.allKeys)
        XCTAssertGreaterThan(allKeys.count, 100)

        let languages: [AppLanguage] = [.english, .spanish, .simplifiedChinese, .traditionalChineseHK]
        for lang in languages {
            let table = BobClipL10n.table(for: lang)
            let tableKeys = Set(table.keys)
            XCTAssertEqual(tableKeys, allKeys, "Key mismatch in language \(lang.rawValue)")
            for key in allKeys {
                let value = table[key] ?? ""
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty translation for '\(key)' in \(lang.rawValue)"
                )
            }
        }
    }

    func testResolveLocalizedNameAndDefaultsPersistence() {
        let suite = "LocalizationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            BobClipL10n.shared.setLanguage(.system)
        }

        let store = DefaultsStore(defaults: defaults)
        XCTAssertEqual(store.appLanguage, .system)

        store.appLanguage = .traditionalChineseHK
        XCTAssertEqual(store.appLanguage, .traditionalChineseHK)

        let names: [String: String] = [
            "en": "Copy",
            "es": "Copiar",
            "zh-Hans": "拷贝",
            "zh-Hant": "拷貝"
        ]
        XCTAssertEqual(BobClipL10n.resolveLocalizedName(defaultName: "Copy", localizedNames: names, language: .english), "Copy")
        XCTAssertEqual(BobClipL10n.resolveLocalizedName(defaultName: "Copy", localizedNames: names, language: .spanish), "Copiar")
        XCTAssertEqual(BobClipL10n.resolveLocalizedName(defaultName: "Copy", localizedNames: names, language: .simplifiedChinese), "拷贝")
        XCTAssertEqual(BobClipL10n.resolveLocalizedName(defaultName: "Copy", localizedNames: names, language: .traditionalChineseHK), "拷貝")

        let l10n = BobClipL10n(initialLanguage: .english)
        let exp = expectation(forNotification: .bobClipLanguageDidChange, object: nil) { note in
            (note.object as? AppLanguage) == .spanish
        }
        l10n.setLanguage(.spanish)
        wait(for: [exp], timeout: 1.0)
        XCTAssertEqual(l10n.string("menu.settings"), "Ajustes…")
        XCTAssertEqual(l10n.string("menu.settings", language: .simplifiedChinese), "设置…")
        XCTAssertEqual(l10n.string("menu.settings", language: .traditionalChineseHK), "設定…")

        XCTAssertEqual(AppLanguage.english.pickerLabel(), "🇺🇸 English")
        XCTAssertEqual(AppLanguage.spanish.pickerLabel(), "🇪🇸 Español")
        XCTAssertEqual(AppLanguage.simplifiedChinese.pickerLabel(), "🇨🇳 简体中文")
        XCTAssertEqual(AppLanguage.traditionalChineseHK.pickerLabel(), "🇭🇰 繁體中文")
    }
}
