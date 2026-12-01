import Foundation
import os

public extension Notification.Name {
    /// Posted whenever BobClip's active UI language changes via `BobClipL10n.shared.setLanguage(_:)`.
    static let bobClipLanguageDidChange = Notification.Name("BobClipLanguageDidChangeNotification")
}

/// Supported display languages for BobClip.
public enum AppLanguage: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case spanish = "es"
    case simplifiedChinese = "zh-Hans"
    case traditionalChineseHK = "zh-HK"

    public var id: String { rawValue }

    /// Native display label with flag emoji for pickers.
    public func pickerLabel(in activeLanguage: AppLanguage? = nil) -> String {
        switch self {
        case .system:
            return BobClipL10n.shared.string("language.system", language: activeLanguage)
        case .english:
            return "🇺🇸 English"
        case .spanish:
            return "🇪🇸 Español"
        case .simplifiedChinese:
            return "🇨🇳 简体中文"
        case .traditionalChineseHK:
            return "🇭🇰 繁體中文"
        }
    }

    /// Concrete localization code used when resolving extension `localizedNames` / `localizedTitles`.
    public var localeLookupOrder: [String] {
        switch self {
        case .system:
            return Self.resolve().localeLookupOrder
        case .english:
            return ["en", "en-US", "en-GB"]
        case .spanish:
            return ["es", "es-ES", "es-419", "en"]
        case .simplifiedChinese:
            return ["zh-Hans", "zh-CN", "zh-SG", "zh", "en"]
        case .traditionalChineseHK:
            return ["zh-HK", "zh-Hant", "zh-Hant-HK", "zh-TW", "zh-MO", "en"]
        }
    }

    /// Resolves `.system` (or any concrete choice) against an ordered list of preferred BCP-47 language tags.
    public static func resolve(
        selection: AppLanguage = .system,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        if selection != .system {
            return selection
        }
        for rawTag in preferredLanguages {
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !tag.isEmpty else { continue }
            if tag == "es" || tag.hasPrefix("es-") || tag.hasPrefix("es_") {
                return .spanish
            }
            if tag.hasPrefix("zh-hant") || tag.hasPrefix("zh-hk") || tag.hasPrefix("zh-tw") || tag.hasPrefix("zh-mo")
                || tag.hasPrefix("zh_hant") || tag.hasPrefix("zh_hk") || tag.hasPrefix("zh_tw") || tag.hasPrefix("zh_mo") {
                return .traditionalChineseHK
            }
            if tag.hasPrefix("zh-hans") || tag.hasPrefix("zh-cn") || tag.hasPrefix("zh-sg")
                || tag.hasPrefix("zh_hans") || tag.hasPrefix("zh_cn") || tag.hasPrefix("zh_sg")
                || tag == "zh" || tag.hasPrefix("zh-") || tag.hasPrefix("zh_") {
                return .simplifiedChinese
            }
            if tag == "en" || tag.hasPrefix("en-") || tag.hasPrefix("en_") {
                return .english
            }
        }
        return .english
    }
}

/// Thread-safe localization lookup and live language-switching registry for BobClip.
public final class BobClipL10n: @unchecked Sendable {
    public static let shared = BobClipL10n()

    private let stateLock = OSAllocatedUnfairLock<AppLanguage>(initialState: .system)

    public init(initialLanguage: AppLanguage = DefaultsStore.shared.appLanguage) {
        stateLock.withLock { $0 = initialLanguage }
    }

    public var currentLanguage: AppLanguage {
        stateLock.withLock { $0 }
    }

    public var resolvedLanguage: AppLanguage {
        AppLanguage.resolve(selection: currentLanguage)
    }

    public func setLanguage(_ language: AppLanguage) {
        let changed = stateLock.withLock { current -> Bool in
            if current == language { return false }
            current = language
            return true
        }
        if changed {
            NotificationCenter.default.post(name: .bobClipLanguageDidChange, object: language)
        }
    }

    public func string(_ key: String, language: AppLanguage? = nil) -> String {
        let concrete = AppLanguage.resolve(selection: language ?? currentLanguage)
        if let value = Self.table(for: concrete)[key] {
            return value
        }
        if let fallback = Self.englishStrings[key] {
            return fallback
        }
        return key
    }

    public func format(_ key: String, language: AppLanguage? = nil, _ args: CVarArg...) -> String {
        let template = string(key, language: language)
        return String(format: template, locale: Locale(identifier: AppLanguage.resolve(selection: language ?? currentLanguage).rawValue), arguments: args)
    }

    /// Resolves a localized extension or action name using `AppLanguage` fallback chains.
    public static func resolveLocalizedName(
        defaultName: String,
        localizedNames: [String: String],
        language: AppLanguage? = nil
    ) -> String {
        guard !localizedNames.isEmpty else { return defaultName }
        let target = AppLanguage.resolve(selection: language ?? shared.currentLanguage)

        var lowerMap: [String: String] = [:]
        for (key, value) in localizedNames {
            lowerMap[key.lowercased()] = value
        }

        for candidate in target.localeLookupOrder {
            if let match = localizedNames[candidate] ?? lowerMap[candidate.lowercased()], !match.isEmpty {
                return match
            }
        }
        return defaultName
    }

    /// All canonical localization keys supported by BobClip.
    public static var allKeys: [String] {
        Array(englishStrings.keys).sorted()
    }

    /// Returns the translation dictionary for a concrete language (`en`, `es`, `zh-Hans`, `zh-HK`).
    public static func table(for language: AppLanguage) -> [String: String] {
        switch AppLanguage.resolve(selection: language) {
        case .english, .system:
            return englishStrings
        case .spanish:
            return spanishStrings
        case .simplifiedChinese:
            return simplifiedChineseStrings
        case .traditionalChineseHK:
            return traditionalChineseHKStrings
        }
    }

    // MARK: - Translation Tables

    public static let englishStrings: [String: String] = [
        // Language Names
        "language.system": "System Default",

        // Menu Bar
        "menu.tooltip": "BobClip — Click for menu, or drop extensions/snippets to install",
        "menu.enable": "Enable BobClip",
        "menu.popup_again": "Popup Again",
        "menu.settings": "Settings…",
        "menu.about": "About BobClip…",
        "menu.icon_picker": "Icon Picker…",
        "menu.debug_console": "Debug Console…",
        "menu.quit": "Quit BobClip",

        // HUD & Inception
        "hud.installed_format": "Installed %@",
        "hud.cancelled": "Cancelled",
        "hud.copied": "Copied",
        "inception.install_format": "Install %@",

        // Settings Window & Panes
        "settings.window.title": "BobClip Settings",
        "settings.pane.general": "General",
        "settings.pane.actions": "Actions",
        "settings.pane.app": "Apps & Rules",
        "settings.pane.about": "About",

        // Settings -> About
        "settings.about.version_format": "Version: %@ (%@)",
        "settings.about.website_label": "Website:",
        "settings.about.github_label": "GitHub:",
        "settings.about.check_for_updates": "Check for Updates…",
        "settings.about.checking_updates": "Checking for Updates…",
        "settings.about.up_to_date_status": "You’re up to date",
        "settings.about.update_available_format": "Update available: v%@",
        "settings.about.auto_update_toggle": "Automatically download and install updates",

        // Settings -> General
        "settings.general.section.application": "Application",
        "settings.general.enable_bobclip": "Enable BobClip",
        "settings.general.show_menu_bar": "Show in Menu Bar",
        "settings.general.start_at_login": "Start at Login",
        "settings.general.language": "Language",
        "settings.general.accessibility": "Accessibility Permission",
        "settings.general.accessibility_granted": "Granted",
        "settings.general.accessibility_required": "Required to detect and paste selections",
        "settings.general.accessibility_adhoc_hint": "Ad-hoc local builds invalidate old macOS permissions after rebuild even if toggled on. Click Reset Permission, then re-add BobClip in System Settings.",
        "settings.general.accessibility_reset_failed": "Automatic reset failed. In System Settings → Accessibility, select BobClip, click \"−\" to remove it, then click \"+\" to add it again.",
        "settings.general.reset_accessibility": "Reset Permission",
        "settings.general.refresh": "Refresh",
        "settings.general.open_system_settings": "Open System Settings",
        "settings.general.section.shortcuts": "Global Shortcuts",
        "settings.general.shortcut.appear": "Appear",
        "settings.general.shortcut.popup_again": "Popup Again",
        "settings.general.section.appearance": "Popup Appearance",
        "settings.general.position": "Position",
        "settings.general.position.above": "Above Selection",
        "settings.general.position.below": "Below Selection",
        "settings.general.theme": "Theme",
        "settings.general.theme.auto": "Auto",
        "settings.general.theme.auto_inverse": "Auto Inverse",
        "settings.general.theme.light": "Light",
        "settings.general.theme.dark": "Dark",
        "settings.general.size": "Size",
        "settings.general.size.small": "Small",
        "settings.general.size.normal": "Normal",
        "settings.general.size.large": "Large",
        "settings.general.size.extra_large": "Extra Large",
        "settings.general.item_labels": "Item Labels",
        "settings.general.presentation.automatic": "Automatic",
        "settings.general.presentation.icon_only": "Icon Only",
        "settings.general.presentation.text_only": "Text Only",
        "settings.general.presentation.icon_and_text": "Icon & Text",
        "settings.general.section.triggers": "Selection Triggers",
        "settings.general.trigger.drag": "Mouse Drag Selection",
        "settings.general.trigger.double_click": "Double / Multi-click",
        "settings.general.trigger.shift_click": "Shift-click Selection",
        "settings.general.trigger.hold": "Click-and-hold",
        "settings.general.trigger.address_bar": "Browser Address Bar Click",
        "settings.general.section.diagnostics": "Diagnostics",
        "settings.general.open_debug_console": "Open Debug Console",

        // Hotkey Recorder
        "hotkey.type_shortcut": "Type Shortcut…",
        "hotkey.record_shortcut": "Record Shortcut",
        "hotkey.clear_help": "Clear shortcut",

        // Settings -> Actions
        "settings.actions.folder": "Folder",
        "settings.actions.divider": "Divider",
        "settings.actions.separator": "Separator",
        "settings.actions.section_break": "Section Break",
        "settings.actions.page_break": "Page Break",
        "settings.actions.install": "Install",
        "settings.actions.install_from_file": "Install from File…",
        "settings.actions.install_from_snippet": "Install from Snippet…",
        "settings.actions.move_up": "Move Up",
        "settings.actions.move_down": "Move Down",
        "settings.actions.empty_selection": "Select an action, folder, or divider to inspect and configure.",
        "settings.actions.snippet_sheet_title": "Install Extension from Snippet",
        "settings.actions.row.separator": "— Separator —",
        "settings.actions.row.section_break": "═ Section Break ═",
        "settings.actions.row.page_break": "┄ Page Break ┄",
        "settings.actions.kind.divider": "Divider",
        "settings.actions.kind.folder": "Folder",
        "settings.actions.kind.action": "Action",
        "settings.actions.duplicate": "Duplicate",
        "settings.actions.remove": "Remove",
        "settings.actions.style": "Style",
        "settings.actions.custom_title": "Custom Title",
        "settings.actions.presentation": "Presentation",
        "settings.actions.tint_color": "Tint Color",
        "settings.actions.pick_icon": "Pick Icon…",
        "settings.actions.view_source": "View Source",
        "settings.actions.options": "Options",
        "settings.actions.secret.show": "Show",
        "settings.actions.secret.hide": "Hide",

        // Settings -> Apps & Rules
        "settings.apps.section.mode": "Application Activation Mode",
        "settings.apps.mode": "Mode",
        "settings.apps.mode.exclude": "Exclude these apps",
        "settings.apps.mode.include_only": "Include only these apps",
        "settings.apps.section.app_rules": "Application Rules",
        "settings.apps.bundle_placeholder": "Bundle ID (e.g. com.apple.Terminal)",
        "settings.apps.add": "Add",
        "settings.apps.running_apps": "Running Apps…",
        "settings.apps.select_running_app": "Select Running App",
        "settings.apps.section.website_rules": "Website Rules (Domains & Subdomains)",
        "settings.apps.website_placeholder": "Domain pattern (e.g. *.docs.google.com)",

        // Common Buttons
        "common.cancel": "Cancel",
        "common.install": "Install",
        "common.clear": "Clear",
        "common.copy": "Copy",
        "common.paste": "Paste",
        "common.open": "Open",
        "common.dismiss": "Dismiss",
        "common.done": "Done",
        "common.search": "Search",
        "common.use": "Use",
        "common.reset": "Reset",

        // Icon Picker
        "icon_picker.window.title": "BobClip Icon Picker",
        "icon_picker.tab.iconify": "Iconify",
        "icon_picker.tab.sf_symbols": "SF Symbols",
        "icon_picker.tab.monogram": "Monogram",
        "icon_picker.tab.local_file": "Local File",
        "icon_picker.source": "Source",
        "icon_picker.iconify.placeholder": "Search Iconify (e.g. search, copy, arrow)...",
        "icon_picker.iconify.searching": "Searching Iconify...",
        "icon_picker.iconify.empty": "Enter a keyword to search commercial-friendly Iconify sets.",
        "icon_picker.symbols.placeholder": "Filter SF Symbols...",
        "icon_picker.monogram.prompt": "Enter 1–3 characters for a monogram icon:",
        "icon_picker.monogram.placeholder": "Monogram (1-3 chars)",
        "icon_picker.monogram.monospaced": "Monospaced font",
        "icon_picker.local.prompt": "Choose a local SVG, PNG, or PDF asset:",
        "icon_picker.local.placeholder": "Relative path (e.g. icon.svg)",
        "icon_picker.local.choose_file": "Choose File...",
        "icon_picker.local.note": "Local files require an extension package directory at runtime.",
        "icon_picker.modifier.shape": "Shape",
        "icon_picker.modifier.shape_none": "None",
        "icon_picker.modifier.shape_circle": "Circle",
        "icon_picker.modifier.shape_square": "Square",
        "icon_picker.modifier.shape_search": "Search",
        "icon_picker.modifier.filled": "Filled",
        "icon_picker.modifier.strikethrough": "Strike-through",
        "icon_picker.modifier.monospaced": "Monospaced",
        "icon_picker.modifier.preserve_color": "Preserve Color",
        "icon_picker.modifier.preserve_aspect": "Preserve Aspect",
        "icon_picker.modifier.flip_x": "Flip X",
        "icon_picker.modifier.flip_y": "Flip Y",
        "icon_picker.modifier.rotate_format": "Rotate: %d°",
        "icon_picker.modifier.scale_format": "Scale: %.2fx",
        "icon_picker.modifier.move_format": "Move X / Y: %.2f / %.2f",
        "icon_picker.modifier.tint": "Tint",
        "icon_picker.copy_specifier": "Copy Specifier",
        "icon_picker.copied": "Copied!",

        // Inline Popover Editor
        "popover.divider_style": "Divider Style",
        "popover.edit_item": "Edit Item",
        "popover.title_placeholder": "Title",
        "popover.display": "Display",

        // Debug Console
        "debug.window.title": "BobClip Debug Console",
        "debug.filter_placeholder": "Filter logs…",
        "debug.level": "Level",
        "debug.level.all": "All",
        "debug.level.debug": "Debug",
        "debug.level.info": "Info",
        "debug.level.warning": "Warning",
        "debug.level.error": "Error",
        "debug.private_data": "Private Data",
        "debug.pause": "Pause",
        "debug.resume": "Resume",
        "debug.export": "Export…",

        // Source Viewer
        "source.window.title": "Extension Source Viewer",
        "source.window.title_format": "%@ — Source",
        "source.copy_snippet": "Copy Snippet",
        "source.copy_file": "Copy File",
        "source.export_package": "Export Package…",
        "source.version_format": "Version: %@",
        "source.author_format": "Author: %@",
        "source.entitlements_format": "Entitlements: %@",
        "source.binary_data_format": "<Binary data: %d bytes>",

        // Software Update
        "update.window.title": "Software Update",
        "update.headline_format": "A new version of %@ is ready to install!",
        "update.detail_available_format": "%@ %@ is now available (you have %@). Would you like to install %@ now?",
        "update.detail_downloaded_format": "%@ %@ has been downloaded and is ready to use. Would you like to install %@ now?",
        "update.release_notes_label": "Release Notes:",
        "update.release_notes_empty": "No release notes provided for this version.",
        "update.auto_install_future": "Automatically download and install updates in the future",
        "update.button.skip_version": "Skip This Version",
        "update.button.install_and_relaunch": "Install and Relaunch",
        "update.button.open_release_page": "View on GitHub",
        "update.progress.downloading": "Downloading update…",
        "update.progress.downloading_format": "Downloading update… %@ of %@",
        "update.progress.verifying": "Verifying update package…",
        "update.progress.installing": "Installing update and relaunching…",
        "update.alert.up_to_date_title_format": "%@ is up to date",
        "update.alert.up_to_date_message_format": "%@ %@ is currently the newest version available.",
        "update.alert.error_title": "Update Check Failed",
        "update.alert.ok": "OK"
    ]

    public static let spanishStrings: [String: String] = [
        // Language Names
        "language.system": "Predeterminado del sistema",

        // Menu Bar
        "menu.tooltip": "BobClip — Haz clic para abrir el menú o suelta extensiones/fragmentos para instalar",
        "menu.enable": "Activar BobClip",
        "menu.popup_again": "Mostrar menú de nuevo",
        "menu.settings": "Ajustes…",
        "menu.about": "Acerca de BobClip…",
        "menu.icon_picker": "Selector de iconos…",
        "menu.debug_console": "Consola de depuración…",
        "menu.quit": "Salir de BobClip",

        // HUD & Inception
        "hud.installed_format": "Instalado: %@",
        "hud.cancelled": "Cancelado",
        "hud.copied": "Copiado",
        "inception.install_format": "Instalar %@",

        // Settings Window & Panes
        "settings.window.title": "Ajustes de BobClip",
        "settings.pane.general": "General",
        "settings.pane.actions": "Acciones",
        "settings.pane.app": "Apps y reglas",
        "settings.pane.about": "Acerca de",

        // Settings -> About
        "settings.about.version_format": "Versión: %@ (%@)",
        "settings.about.website_label": "Sitio web:",
        "settings.about.github_label": "GitHub:",
        "settings.about.check_for_updates": "Buscar actualizaciones…",
        "settings.about.checking_updates": "Buscando actualizaciones…",
        "settings.about.up_to_date_status": "Estás en la última versión",
        "settings.about.update_available_format": "Actualización disponible: v%@",
        "settings.about.auto_update_toggle": "Descargar e instalar actualizaciones automáticamente",

        // Settings -> General
        "settings.general.section.application": "Aplicación",
        "settings.general.enable_bobclip": "Activar BobClip",
        "settings.general.show_menu_bar": "Mostrar en la barra de menús",
        "settings.general.start_at_login": "Abrir al iniciar sesión",
        "settings.general.language": "Idioma",
        "settings.general.accessibility": "Permiso de Accesibilidad",
        "settings.general.accessibility_granted": "Concedido",
        "settings.general.accessibility_required": "Necesario para detectar y pegar selecciones",
        "settings.general.accessibility_adhoc_hint": "Las compilaciones locales ad-hoc invalidan permisos antiguos de macOS al recompilarse aunque sigan activadas. Haz clic en Restablecer y vuelve a añadir BobClip en Ajustes del Sistema.",
        "settings.general.accessibility_reset_failed": "No se pudo restablecer automáticamente. En Ajustes del Sistema → Accesibilidad, selecciona BobClip, pulsa «−» para eliminarlo y luego «+» para añadirlo de nuevo.",
        "settings.general.reset_accessibility": "Restablecer",
        "settings.general.refresh": "Actualizar",
        "settings.general.open_system_settings": "Abrir Ajustes del Sistema",
        "settings.general.section.shortcuts": "Atajos globales",
        "settings.general.shortcut.appear": "Mostrar barra",
        "settings.general.shortcut.popup_again": "Mostrar menú de nuevo",
        "settings.general.section.appearance": "Apariencia de la barra",
        "settings.general.position": "Posición",
        "settings.general.position.above": "Encima de la selección",
        "settings.general.position.below": "Debajo de la selección",
        "settings.general.theme": "Tema",
        "settings.general.theme.auto": "Automático",
        "settings.general.theme.auto_inverse": "Automático invertido",
        "settings.general.theme.light": "Claro",
        "settings.general.theme.dark": "Oscuro",
        "settings.general.size": "Tamaño",
        "settings.general.size.small": "Pequeño",
        "settings.general.size.normal": "Normal",
        "settings.general.size.large": "Grande",
        "settings.general.size.extra_large": "Muy grande",
        "settings.general.item_labels": "Etiquetas",
        "settings.general.presentation.automatic": "Automático",
        "settings.general.presentation.icon_only": "Solo icono",
        "settings.general.presentation.text_only": "Solo texto",
        "settings.general.presentation.icon_and_text": "Icono y texto",
        "settings.general.section.triggers": "Activadores de selección",
        "settings.general.trigger.drag": "Selección por arrastre",
        "settings.general.trigger.double_click": "Doble o múltiple clic",
        "settings.general.trigger.shift_click": "Selección con Mayús + clic",
        "settings.general.trigger.hold": "Mantener pulsado",
        "settings.general.trigger.address_bar": "Clic en barra de direcciones",
        "settings.general.section.diagnostics": "Diagnóstico",
        "settings.general.open_debug_console": "Abrir consola de depuración",

        // Hotkey Recorder
        "hotkey.type_shortcut": "Pulsa el atajo…",
        "hotkey.record_shortcut": "Grabar atajo",
        "hotkey.clear_help": "Borrar atajo",

        // Settings -> Actions
        "settings.actions.folder": "Carpeta",
        "settings.actions.divider": "Separador",
        "settings.actions.separator": "Línea separadora",
        "settings.actions.section_break": "Salto de sección",
        "settings.actions.page_break": "Salto de página",
        "settings.actions.install": "Instalar",
        "settings.actions.install_from_file": "Instalar desde archivo…",
        "settings.actions.install_from_snippet": "Instalar desde fragmento…",
        "settings.actions.move_up": "Subir",
        "settings.actions.move_down": "Bajar",
        "settings.actions.empty_selection": "Selecciona una acción, carpeta o separador para inspeccionarlo y configurarlo.",
        "settings.actions.snippet_sheet_title": "Instalar extensión desde fragmento",
        "settings.actions.row.separator": "— Separador —",
        "settings.actions.row.section_break": "═ Salto de sección ═",
        "settings.actions.row.page_break": "┄ Salto de página ┄",
        "settings.actions.kind.divider": "Separador",
        "settings.actions.kind.folder": "Carpeta",
        "settings.actions.kind.action": "Acción",
        "settings.actions.duplicate": "Duplicar",
        "settings.actions.remove": "Eliminar",
        "settings.actions.style": "Estilo",
        "settings.actions.custom_title": "Título personalizado",
        "settings.actions.presentation": "Presentación",
        "settings.actions.tint_color": "Color de tinte",
        "settings.actions.pick_icon": "Elegir icono…",
        "settings.actions.view_source": "Ver código",
        "settings.actions.options": "Opciones",
        "settings.actions.secret.show": "Mostrar",
        "settings.actions.secret.hide": "Ocultar",

        // Settings -> Apps & Rules
        "settings.apps.section.mode": "Modo de activación por aplicación",
        "settings.apps.mode": "Modo",
        "settings.apps.mode.exclude": "Excluir estas apps",
        "settings.apps.mode.include_only": "Incluir solo estas apps",
        "settings.apps.section.app_rules": "Reglas de aplicaciones",
        "settings.apps.bundle_placeholder": "ID de paquete (p. ej., com.apple.Terminal)",
        "settings.apps.add": "Añadir",
        "settings.apps.running_apps": "Apps abiertas…",
        "settings.apps.select_running_app": "Seleccionar app abierta",
        "settings.apps.section.website_rules": "Reglas de sitios web (dominios y subdominios)",
        "settings.apps.website_placeholder": "Patrón de dominio (p. ej., *.docs.google.com)",

        // Common Buttons
        "common.cancel": "Cancelar",
        "common.install": "Instalar",
        "common.clear": "Limpiar",
        "common.copy": "Copiar",
        "common.paste": "Pegar",
        "common.open": "Abrir",
        "common.dismiss": "Cerrar",
        "common.done": "Listo",
        "common.search": "Buscar",
        "common.use": "Usar",
        "common.reset": "Restablecer",

        // Icon Picker
        "icon_picker.window.title": "Selector de iconos de BobClip",
        "icon_picker.tab.iconify": "Iconify",
        "icon_picker.tab.sf_symbols": "SF Symbols",
        "icon_picker.tab.monogram": "Monograma",
        "icon_picker.tab.local_file": "Archivo local",
        "icon_picker.source": "Origen",
        "icon_picker.iconify.placeholder": "Buscar en Iconify (p. ej., search, copy, arrow)...",
        "icon_picker.iconify.searching": "Buscando en Iconify...",
        "icon_picker.iconify.empty": "Introduce una palabra clave para buscar iconos de Iconify.",
        "icon_picker.symbols.placeholder": "Filtrar SF Symbols...",
        "icon_picker.monogram.prompt": "Introduce de 1 a 3 caracteres para un monograma:",
        "icon_picker.monogram.placeholder": "Monograma (1-3 car.)",
        "icon_picker.monogram.monospaced": "Fuente monoespaciada",
        "icon_picker.local.prompt": "Elige un archivo SVG, PNG o PDF local:",
        "icon_picker.local.placeholder": "Ruta relativa (p. ej., icon.svg)",
        "icon_picker.local.choose_file": "Elegir archivo...",
        "icon_picker.local.note": "Los archivos locales requieren un directorio de paquete de extensión.",
        "icon_picker.modifier.shape": "Forma",
        "icon_picker.modifier.shape_none": "Ninguna",
        "icon_picker.modifier.shape_circle": "Círculo",
        "icon_picker.modifier.shape_square": "Cuadrado",
        "icon_picker.modifier.shape_search": "Búsqueda",
        "icon_picker.modifier.filled": "Relleno",
        "icon_picker.modifier.strikethrough": "Tachado",
        "icon_picker.modifier.monospaced": "Monoespaciado",
        "icon_picker.modifier.preserve_color": "Conservar color",
        "icon_picker.modifier.preserve_aspect": "Conservar proporción",
        "icon_picker.modifier.flip_x": "Voltear X",
        "icon_picker.modifier.flip_y": "Voltear Y",
        "icon_picker.modifier.rotate_format": "Rotar: %d°",
        "icon_picker.modifier.scale_format": "Escala: %.2fx",
        "icon_picker.modifier.move_format": "Mover X / Y: %.2f / %.2f",
        "icon_picker.modifier.tint": "Tinte",
        "icon_picker.copy_specifier": "Copiar especificador",
        "icon_picker.copied": "¡Copiado!",

        // Inline Popover Editor
        "popover.divider_style": "Estilo de separador",
        "popover.edit_item": "Editar elemento",
        "popover.title_placeholder": "Título",
        "popover.display": "Visualización",

        // Debug Console
        "debug.window.title": "Consola de depuración de BobClip",
        "debug.filter_placeholder": "Filtrar registros…",
        "debug.level": "Nivel",
        "debug.level.all": "Todos",
        "debug.level.debug": "Depuración",
        "debug.level.info": "Info",
        "debug.level.warning": "Aviso",
        "debug.level.error": "Error",
        "debug.private_data": "Datos privados",
        "debug.pause": "Pausar",
        "debug.resume": "Reanudar",
        "debug.export": "Exportar…",

        // Source Viewer
        "source.window.title": "Visor de código fuente",
        "source.window.title_format": "%@ — Código fuente",
        "source.copy_snippet": "Copiar fragmento",
        "source.copy_file": "Copiar archivo",
        "source.export_package": "Exportar paquete…",
        "source.version_format": "Versión: %@",
        "source.author_format": "Autor: %@",
        "source.entitlements_format": "Permisos: %@",
        "source.binary_data_format": "<Datos binarios: %d bytes>",

        // Software Update
        "update.window.title": "Actualización de software",
        "update.headline_format": "¡Una nueva versión de %@ está lista para instalarse!",
        "update.detail_available_format": "%@ %@ ya está disponible (tienes %@). ¿Quieres instalar %@ ahora?",
        "update.detail_downloaded_format": "%@ %@ se ha descargado y está listo para usarse. ¿Quieres instalar %@ ahora?",
        "update.release_notes_label": "Notas de la versión:",
        "update.release_notes_empty": "No se proporcionaron notas para esta versión.",
        "update.auto_install_future": "Descargar e instalar actualizaciones automáticamente en el futuro",
        "update.button.skip_version": "Omitir esta versión",
        "update.button.install_and_relaunch": "Instalar y reiniciar",
        "update.button.open_release_page": "Ver en GitHub",
        "update.progress.downloading": "Descargando actualización…",
        "update.progress.downloading_format": "Descargando actualización… %@ de %@",
        "update.progress.verifying": "Verificando paquete de actualización…",
        "update.progress.installing": "Instalando actualización y reiniciando…",
        "update.alert.up_to_date_title_format": "%@ está actualizado",
        "update.alert.up_to_date_message_format": "%@ %@ es actualmente la versión más reciente disponible.",
        "update.alert.error_title": "Error al buscar actualizaciones",
        "update.alert.ok": "Aceptar"
    ]

    public static let simplifiedChineseStrings: [String: String] = [
        // Language Names
        "language.system": "跟随系统",

        // Menu Bar
        "menu.tooltip": "BobClip — 点击打开菜单，或拖入扩展/代码片段进行安装",
        "menu.enable": "启用 BobClip",
        "menu.popup_again": "再次弹出",
        "menu.settings": "设置…",
        "menu.about": "关于 BobClip…",
        "menu.icon_picker": "图标选择器…",
        "menu.debug_console": "调试控制台…",
        "menu.quit": "退出 BobClip",

        // HUD & Inception
        "hud.installed_format": "已安装 %@",
        "hud.cancelled": "已取消",
        "hud.copied": "已拷贝",
        "inception.install_format": "安装 %@",

        // Settings Window & Panes
        "settings.window.title": "BobClip 设置",
        "settings.pane.general": "通用",
        "settings.pane.actions": "操作",
        "settings.pane.app": "应用与规则",
        "settings.pane.about": "关于",

        // Settings -> About
        "settings.about.version_format": "版本：%@ (%@)",
        "settings.about.website_label": "网站：",
        "settings.about.github_label": "GitHub：",
        "settings.about.check_for_updates": "检查新版本",
        "settings.about.checking_updates": "正在检查新版本…",
        "settings.about.up_to_date_status": "当前已是最新版本",
        "settings.about.update_available_format": "发现新版本：v%@",
        "settings.about.auto_update_toggle": "自动下载并安装更新",

        // Settings -> General
        "settings.general.section.application": "应用程序",
        "settings.general.enable_bobclip": "启用 BobClip",
        "settings.general.show_menu_bar": "在菜单栏显示",
        "settings.general.start_at_login": "登录时启动",
        "settings.general.language": "语言",
        "settings.general.accessibility": "辅助功能权限",
        "settings.general.accessibility_granted": "已授权",
        "settings.general.accessibility_required": "需要权限以检测选中文本与执行粘贴",
        "settings.general.accessibility_adhoc_hint": "本地临时签名重新编译后旧授权会失效（即使系统设置中仍显示开启）。请点击“重置授权”，再在系统设置中重新添加 BobClip。",
        "settings.general.accessibility_reset_failed": "自动重置失败。请在“系统设置 → 辅助功能”中选中 BobClip，点击“−”移除后，再点击“+”重新添加。",
        "settings.general.reset_accessibility": "重置授权",
        "settings.general.refresh": "刷新",
        "settings.general.open_system_settings": "打开系统设置",
        "settings.general.section.shortcuts": "全局快捷键",
        "settings.general.shortcut.appear": "唤出 BobClip",
        "settings.general.shortcut.popup_again": "再次弹出",
        "settings.general.section.appearance": "弹出栏外观",
        "settings.general.position": "位置",
        "settings.general.position.above": "选中文本上方",
        "settings.general.position.below": "选中文本下方",
        "settings.general.theme": "主题",
        "settings.general.theme.auto": "自动",
        "settings.general.theme.auto_inverse": "自动反色",
        "settings.general.theme.light": "浅色",
        "settings.general.theme.dark": "深色",
        "settings.general.size": "大小",
        "settings.general.size.small": "小",
        "settings.general.size.normal": "标准",
        "settings.general.size.large": "大",
        "settings.general.size.extra_large": "特大",
        "settings.general.item_labels": "按钮标签",
        "settings.general.presentation.automatic": "自动",
        "settings.general.presentation.icon_only": "仅图标",
        "settings.general.presentation.text_only": "仅文字",
        "settings.general.presentation.icon_and_text": "图标与文字",
        "settings.general.section.triggers": "划词触发方式",
        "settings.general.trigger.drag": "鼠标拖拽划词",
        "settings.general.trigger.double_click": "双击 / 多击",
        "settings.general.trigger.shift_click": "Shift + 点击选词",
        "settings.general.trigger.hold": "长按鼠标",
        "settings.general.trigger.address_bar": "点击浏览器地址栏",
        "settings.general.section.diagnostics": "诊断",
        "settings.general.open_debug_console": "打开调试控制台",

        // Hotkey Recorder
        "hotkey.type_shortcut": "请按下快捷键…",
        "hotkey.record_shortcut": "录制快捷键",
        "hotkey.clear_help": "清除快捷键",

        // Settings -> Actions
        "settings.actions.folder": "文件夹",
        "settings.actions.divider": "分隔符",
        "settings.actions.separator": "分隔线",
        "settings.actions.section_break": "分段符",
        "settings.actions.page_break": "分页符",
        "settings.actions.install": "安装",
        "settings.actions.install_from_file": "从文件安装…",
        "settings.actions.install_from_snippet": "从片段安装…",
        "settings.actions.move_up": "上移",
        "settings.actions.move_down": "下移",
        "settings.actions.empty_selection": "选择一个操作、文件夹或分隔符以查看和配置。",
        "settings.actions.snippet_sheet_title": "从代码片段安装扩展",
        "settings.actions.row.separator": "— 分隔线 —",
        "settings.actions.row.section_break": "═ 分段符 ═",
        "settings.actions.row.page_break": "┄ 分页符 ┄",
        "settings.actions.kind.divider": "分隔符",
        "settings.actions.kind.folder": "文件夹",
        "settings.actions.kind.action": "操作",
        "settings.actions.duplicate": "复制一份",
        "settings.actions.remove": "移除",
        "settings.actions.style": "样式",
        "settings.actions.custom_title": "自定义标题",
        "settings.actions.presentation": "显示方式",
        "settings.actions.tint_color": "主题色",
        "settings.actions.pick_icon": "选择图标…",
        "settings.actions.view_source": "查看源码",
        "settings.actions.options": "选项",
        "settings.actions.secret.show": "显示",
        "settings.actions.secret.hide": "隐藏",

        // Settings -> Apps & Rules
        "settings.apps.section.mode": "应用激活模式",
        "settings.apps.mode": "模式",
        "settings.apps.mode.exclude": "排除以下应用",
        "settings.apps.mode.include_only": "仅在以下应用中启用",
        "settings.apps.section.app_rules": "应用规则",
        "settings.apps.bundle_placeholder": "Bundle ID（例如 com.apple.Terminal）",
        "settings.apps.add": "添加",
        "settings.apps.running_apps": "正在运行的应用…",
        "settings.apps.select_running_app": "选择正在运行的应用",
        "settings.apps.section.website_rules": "网站规则（域名与子域名）",
        "settings.apps.website_placeholder": "域名模式（例如 *.docs.google.com）",

        // Common Buttons
        "common.cancel": "取消",
        "common.install": "安装",
        "common.clear": "清空",
        "common.copy": "拷贝",
        "common.paste": "粘贴",
        "common.open": "打开",
        "common.dismiss": "关闭",
        "common.done": "完成",
        "common.search": "搜索",
        "common.use": "使用",
        "common.reset": "重置",

        // Icon Picker
        "icon_picker.window.title": "BobClip 图标选择器",
        "icon_picker.tab.iconify": "Iconify",
        "icon_picker.tab.sf_symbols": "SF 符号",
        "icon_picker.tab.monogram": "字母徽章",
        "icon_picker.tab.local_file": "本地文件",
        "icon_picker.source": "来源",
        "icon_picker.iconify.placeholder": "搜索 Iconify（例如 search、copy、arrow）...",
        "icon_picker.iconify.searching": "正在搜索 Iconify...",
        "icon_picker.iconify.empty": "输入关键词以搜索可商用的 Iconify 图标集。",
        "icon_picker.symbols.placeholder": "筛选 SF 符号...",
        "icon_picker.monogram.prompt": "输入 1–3 个字符生成字母图标：",
        "icon_picker.monogram.placeholder": "字符（1-3 个）",
        "icon_picker.monogram.monospaced": "等宽字体",
        "icon_picker.local.prompt": "选择本地 SVG、PNG 或 PDF 资源：",
        "icon_picker.local.placeholder": "相对路径（例如 icon.svg）",
        "icon_picker.local.choose_file": "选择文件...",
        "icon_picker.local.note": "本地文件在运行时需要位于扩展包目录内。",
        "icon_picker.modifier.shape": "形状",
        "icon_picker.modifier.shape_none": "无",
        "icon_picker.modifier.shape_circle": "圆形",
        "icon_picker.modifier.shape_square": "方形",
        "icon_picker.modifier.shape_search": "搜索框",
        "icon_picker.modifier.filled": "填充",
        "icon_picker.modifier.strikethrough": "删除线",
        "icon_picker.modifier.monospaced": "等宽",
        "icon_picker.modifier.preserve_color": "保留原色",
        "icon_picker.modifier.preserve_aspect": "保留比例",
        "icon_picker.modifier.flip_x": "水平翻转",
        "icon_picker.modifier.flip_y": "垂直翻转",
        "icon_picker.modifier.rotate_format": "旋转：%d°",
        "icon_picker.modifier.scale_format": "缩放：%.2fx",
        "icon_picker.modifier.move_format": "偏移 X / Y：%.2f / %.2f",
        "icon_picker.modifier.tint": "着色",
        "icon_picker.copy_specifier": "拷贝标识符",
        "icon_picker.copied": "已拷贝！",

        // Inline Popover Editor
        "popover.divider_style": "分隔符样式",
        "popover.edit_item": "编辑项目",
        "popover.title_placeholder": "标题",
        "popover.display": "显示",

        // Debug Console
        "debug.window.title": "BobClip 调试控制台",
        "debug.filter_placeholder": "筛选日志…",
        "debug.level": "级别",
        "debug.level.all": "全部",
        "debug.level.debug": "调试",
        "debug.level.info": "信息",
        "debug.level.warning": "警告",
        "debug.level.error": "错误",
        "debug.private_data": "隐私数据",
        "debug.pause": "暂停",
        "debug.resume": "继续",
        "debug.export": "导出…",

        // Source Viewer
        "source.window.title": "扩展源码查看器",
        "source.window.title_format": "%@ — 源码",
        "source.copy_snippet": "拷贝片段",
        "source.copy_file": "拷贝文件",
        "source.export_package": "导出扩展包…",
        "source.version_format": "版本：%@",
        "source.author_format": "作者：%@",
        "source.entitlements_format": "权限：%@",
        "source.binary_data_format": "<二进制数据：%d 字节>",

        // Software Update
        "update.window.title": "软件更新",
        "update.headline_format": "新版本的 %@ 可以安装了",
        "update.detail_available_format": "%@ %@ 现已可用（当前版本为 %@）。您想要现在安装 %@ 吗？",
        "update.detail_downloaded_format": "%@ %@ 已下载完毕并可以使用。您想要现在安装 %@ 吗？",
        "update.release_notes_label": "更新信息：",
        "update.release_notes_empty": "此版本暂无更新信息。",
        "update.auto_install_future": "以后自动下载并安装更新",
        "update.button.skip_version": "跳过这个版本",
        "update.button.install_and_relaunch": "安装并重启应用",
        "update.button.open_release_page": "前往 GitHub 下载",
        "update.progress.downloading": "正在下载更新…",
        "update.progress.downloading_format": "正在下载更新… %@ / %@",
        "update.progress.verifying": "正在校验更新包…",
        "update.progress.installing": "正在安装更新并重启应用…",
        "update.alert.up_to_date_title_format": "%@ 已是最新版本",
        "update.alert.up_to_date_message_format": "%@ %@ 是目前可用的最新版本。",
        "update.alert.error_title": "检查更新失败",
        "update.alert.ok": "好"
    ]

    public static let traditionalChineseHKStrings: [String: String] = [
        // Language Names
        "language.system": "跟隨系統",

        // Menu Bar
        "menu.tooltip": "BobClip — 按一下開啟選單，或拖放擴展功能／片段以安裝",
        "menu.enable": "啟用 BobClip",
        "menu.popup_again": "再次彈出",
        "menu.settings": "設定…",
        "menu.about": "關於 BobClip…",
        "menu.icon_picker": "圖示選擇器…",
        "menu.debug_console": "除錯主控台…",
        "menu.quit": "結束 BobClip",

        // HUD & Inception
        "hud.installed_format": "已安裝 %@",
        "hud.cancelled": "已取消",
        "hud.copied": "已拷貝",
        "inception.install_format": "安裝 %@",

        // Settings Window & Panes
        "settings.window.title": "BobClip 設定",
        "settings.pane.general": "一般",
        "settings.pane.actions": "動作",
        "settings.pane.app": "應用程式與規則",
        "settings.pane.about": "關於",

        // Settings -> About
        "settings.about.version_format": "版本：%@ (%@)",
        "settings.about.website_label": "網站：",
        "settings.about.github_label": "GitHub：",
        "settings.about.check_for_updates": "檢查新版本",
        "settings.about.checking_updates": "正在檢查新版本…",
        "settings.about.up_to_date_status": "目前已是最新版本",
        "settings.about.update_available_format": "發現新版本：v%@",
        "settings.about.auto_update_toggle": "自動下載並安裝更新",

        // Settings -> General
        "settings.general.section.application": "應用程式",
        "settings.general.enable_bobclip": "啟用 BobClip",
        "settings.general.show_menu_bar": "在選單列顯示",
        "settings.general.start_at_login": "登入時啟動",
        "settings.general.language": "語言",
        "settings.general.accessibility": "輔助使用權限",
        "settings.general.accessibility_granted": "已授權",
        "settings.general.accessibility_required": "需要權限以偵測所選文字及執行貼上",
        "settings.general.accessibility_adhoc_hint": "本地臨時簽名重新編譯後舊授權會失效（即使系統設定中仍顯示開啟）。請點擊「重設授權」，再於系統設定中重新加入 BobClip。",
        "settings.general.accessibility_reset_failed": "自動重設失敗。請於「系統設定 → 輔助使用」中選取 BobClip，點擊「−」移除後，再點擊「+」重新加入。",
        "settings.general.reset_accessibility": "重設授權",
        "settings.general.refresh": "重新整理",
        "settings.general.open_system_settings": "開啟系統設定",
        "settings.general.section.shortcuts": "全域快速鍵",
        "settings.general.shortcut.appear": "呼出 BobClip",
        "settings.general.shortcut.popup_again": "再次彈出",
        "settings.general.section.appearance": "彈出列外觀",
        "settings.general.position": "位置",
        "settings.general.position.above": "所選文字上方",
        "settings.general.position.below": "所選文字下方",
        "settings.general.theme": "主題",
        "settings.general.theme.auto": "自動",
        "settings.general.theme.auto_inverse": "自動反色",
        "settings.general.theme.light": "淺色",
        "settings.general.theme.dark": "深色",
        "settings.general.size": "大小",
        "settings.general.size.small": "小",
        "settings.general.size.normal": "標準",
        "settings.general.size.large": "大",
        "settings.general.size.extra_large": "特大",
        "settings.general.item_labels": "項目標籤",
        "settings.general.presentation.automatic": "自動",
        "settings.general.presentation.icon_only": "僅圖示",
        "settings.general.presentation.text_only": "僅文字",
        "settings.general.presentation.icon_and_text": "圖示與文字",
        "settings.general.section.triggers": "選取觸發方式",
        "settings.general.trigger.drag": "滑鼠拖曳選取",
        "settings.general.trigger.double_click": "連按兩下／多次按一下",
        "settings.general.trigger.shift_click": "Shift + 按一下選取",
        "settings.general.trigger.hold": "長按滑鼠",
        "settings.general.trigger.address_bar": "按一下瀏覽器網址列",
        "settings.general.section.diagnostics": "診斷",
        "settings.general.open_debug_console": "開啟除錯主控台",

        // Hotkey Recorder
        "hotkey.type_shortcut": "請輸入快速鍵…",
        "hotkey.record_shortcut": "錄製快速鍵",
        "hotkey.clear_help": "清除快速鍵",

        // Settings -> Actions
        "settings.actions.folder": "資料夾",
        "settings.actions.divider": "分隔項目",
        "settings.actions.separator": "分隔線",
        "settings.actions.section_break": "分節符號",
        "settings.actions.page_break": "分頁符號",
        "settings.actions.install": "安裝",
        "settings.actions.install_from_file": "從檔案安裝…",
        "settings.actions.install_from_snippet": "從片段安裝…",
        "settings.actions.move_up": "上移",
        "settings.actions.move_down": "下移",
        "settings.actions.empty_selection": "選取動作、資料夾或分隔項目以檢視及設定。",
        "settings.actions.snippet_sheet_title": "從程式碼片段安裝擴展功能",
        "settings.actions.row.separator": "— 分隔線 —",
        "settings.actions.row.section_break": "═ 分節符號 ═",
        "settings.actions.row.page_break": "┄ 分頁符號 ┄",
        "settings.actions.kind.divider": "分隔項目",
        "settings.actions.kind.folder": "資料夾",
        "settings.actions.kind.action": "動作",
        "settings.actions.duplicate": "製作副本",
        "settings.actions.remove": "移除",
        "settings.actions.style": "樣式",
        "settings.actions.custom_title": "自訂標題",
        "settings.actions.presentation": "顯示方式",
        "settings.actions.tint_color": "色調",
        "settings.actions.pick_icon": "選擇圖示…",
        "settings.actions.view_source": "檢視原始碼",
        "settings.actions.options": "選項",
        "settings.actions.secret.show": "顯示",
        "settings.actions.secret.hide": "隱藏",

        // Settings -> Apps & Rules
        "settings.apps.section.mode": "應用程式啟用模式",
        "settings.apps.mode": "模式",
        "settings.apps.mode.exclude": "排除以下應用程式",
        "settings.apps.mode.include_only": "僅在以下應用程式中啟用",
        "settings.apps.section.app_rules": "應用程式規則",
        "settings.apps.bundle_placeholder": "Bundle ID（例如 com.apple.Terminal）",
        "settings.apps.add": "加入",
        "settings.apps.running_apps": "執行中的應用程式…",
        "settings.apps.select_running_app": "選取執行中的應用程式",
        "settings.apps.section.website_rules": "網站規則（網域與子網域）",
        "settings.apps.website_placeholder": "網域模式（例如 *.docs.google.com）",

        // Common Buttons
        "common.cancel": "取消",
        "common.install": "安裝",
        "common.clear": "清除",
        "common.copy": "拷貝",
        "common.paste": "貼上",
        "common.open": "開啟",
        "common.dismiss": "關閉",
        "common.done": "完成",
        "common.search": "搜尋",
        "common.use": "套用",
        "common.reset": "重設",

        // Icon Picker
        "icon_picker.window.title": "BobClip 圖示選擇器",
        "icon_picker.tab.iconify": "Iconify",
        "icon_picker.tab.sf_symbols": "SF 符號",
        "icon_picker.tab.monogram": "文字徽章",
        "icon_picker.tab.local_file": "本機檔案",
        "icon_picker.source": "來源",
        "icon_picker.iconify.placeholder": "搜尋 Iconify（例如 search、copy、arrow）...",
        "icon_picker.iconify.searching": "正在搜尋 Iconify...",
        "icon_picker.iconify.empty": "輸入關鍵字以搜尋可商用的 Iconify 圖示集。",
        "icon_picker.symbols.placeholder": "篩選 SF 符號...",
        "icon_picker.monogram.prompt": "輸入 1–3 個字元製作文字圖示：",
        "icon_picker.monogram.placeholder": "字元（1-3 個）",
        "icon_picker.monogram.monospaced": "等寬字體",
        "icon_picker.local.prompt": "選擇本機 SVG、PNG 或 PDF 資源：",
        "icon_picker.local.placeholder": "相對路徑（例如 icon.svg）",
        "icon_picker.local.choose_file": "選擇檔案...",
        "icon_picker.local.note": "執行時本機檔案須位於擴展功能套件資料夾內。",
        "icon_picker.modifier.shape": "形狀",
        "icon_picker.modifier.shape_none": "無",
        "icon_picker.modifier.shape_circle": "圓形",
        "icon_picker.modifier.shape_square": "方形",
        "icon_picker.modifier.shape_search": "搜尋列",
        "icon_picker.modifier.filled": "填滿",
        "icon_picker.modifier.strikethrough": "刪除線",
        "icon_picker.modifier.monospaced": "等寬",
        "icon_picker.modifier.preserve_color": "保留原色",
        "icon_picker.modifier.preserve_aspect": "保留比例",
        "icon_picker.modifier.flip_x": "水平翻轉",
        "icon_picker.modifier.flip_y": "垂直翻轉",
        "icon_picker.modifier.rotate_format": "旋轉：%d°",
        "icon_picker.modifier.scale_format": "縮放：%.2fx",
        "icon_picker.modifier.move_format": "位移 X / Y：%.2f / %.2f",
        "icon_picker.modifier.tint": "色調",
        "icon_picker.copy_specifier": "拷貝識別碼",
        "icon_picker.copied": "已拷貝！",

        // Inline Popover Editor
        "popover.divider_style": "分隔樣式",
        "popover.edit_item": "編輯項目",
        "popover.title_placeholder": "標題",
        "popover.display": "顯示",

        // Debug Console
        "debug.window.title": "BobClip 除錯主控台",
        "debug.filter_placeholder": "篩選紀錄…",
        "debug.level": "層級",
        "debug.level.all": "全部",
        "debug.level.debug": "除錯",
        "debug.level.info": "資訊",
        "debug.level.warning": "警告",
        "debug.level.error": "錯誤",
        "debug.private_data": "私密資料",
        "debug.pause": "暫停",
        "debug.resume": "繼續",
        "debug.export": "匯出…",

        // Source Viewer
        "source.window.title": "擴展功能原始碼檢視器",
        "source.window.title_format": "%@ — 原始碼",
        "source.copy_snippet": "拷貝片段",
        "source.copy_file": "拷貝檔案",
        "source.export_package": "匯出套件…",
        "source.version_format": "版本：%@",
        "source.author_format": "作者：%@",
        "source.entitlements_format": "權限：%@",
        "source.binary_data_format": "<二進位資料：%d 位元組>",

        // Software Update
        "update.window.title": "軟件更新",
        "update.headline_format": "新版本的 %@ 可以安裝了",
        "update.detail_available_format": "%@ %@ 現已推出（目前版本為 %@）。您想要現在安裝 %@ 嗎？",
        "update.detail_downloaded_format": "%@ %@ 已下載完畢並可以使用。您想要現在安裝 %@ 嗎？",
        "update.release_notes_label": "更新資訊：",
        "update.release_notes_empty": "此版本暫無更新資訊。",
        "update.auto_install_future": "以後自動下載並安裝更新",
        "update.button.skip_version": "略過這個版本",
        "update.button.install_and_relaunch": "安裝並重新啟動應用程式",
        "update.button.open_release_page": "前往 GitHub 下載",
        "update.progress.downloading": "正在下載更新…",
        "update.progress.downloading_format": "正在下載更新… %@ / %@",
        "update.progress.verifying": "正在驗證更新套件…",
        "update.progress.installing": "正在安裝更新並重新啟動…",
        "update.alert.up_to_date_title_format": "%@ 已是最新版本",
        "update.alert.up_to_date_message_format": "%@ %@ 是目前可用的最新版本。",
        "update.alert.error_title": "檢查更新失敗",
        "update.alert.ok": "好"
    ]
}
