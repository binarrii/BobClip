import BobClipCore
import Carbon.HIToolbox
import Foundation

/// Parses keyboard shortcut specifications (e.g. `"command+shift+v"`, `"⌘⇧V"`, or dictionary configs)
/// into `KeyComboSpec`.
public enum KeyComboParser: Sendable {
    public static func parse(_ raw: Any, defaultTarget: KeyComboTarget = .session) -> KeyComboSpec? {
        if let dict = raw as? [String: Any] {
            return parseDictionary(dict, defaultTarget: defaultTarget)
        }
        if let string = raw as? String {
            return parseString(string, defaultTarget: defaultTarget)
        }
        return nil
    }

    public static func parseString(_ raw: String, defaultTarget: KeyComboTarget = .session) -> KeyComboSpec? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Check for compact symbolic notation such as "⌘⇧V" or "⌃⌥Delete"
        var modifiers: ModifierFlags = []
        var working = trimmed

        let symbolPrefixMap: [(Character, ModifierFlags)] = [
            ("⌘", .command),
            ("⇧", .shift),
            ("⌥", .option),
            ("⌃", .control),
            ("🌐", .function)
        ]

        var consumedSymbol = true
        while consumedSymbol, let first = working.first {
            consumedSymbol = false
            for (sym, flag) in symbolPrefixMap where first == sym {
                modifiers.insert(flag)
                working.removeFirst()
                consumedSymbol = true
                break
            }
        }

        let parts: [String]
        if working.contains("+") {
            parts = working.split(separator: "+", omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if working.contains("-") && working.count > 1 && !working.hasPrefix("-") {
            parts = working.split(separator: "-", omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if working.contains(" ") {
            parts = working.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
        } else {
            parts = working.isEmpty ? [] : [working]
        }

        var keyToken: String?
        for part in parts {
            let lower = part.lowercased()
            switch lower {
            case "cmd", "command", "meta", "super", "⌘":
                modifiers.insert(.command)
            case "shift", "⇧":
                modifiers.insert(.shift)
            case "opt", "option", "alt", "⌥":
                modifiers.insert(.option)
            case "ctrl", "control", "⌃":
                modifiers.insert(.control)
            case "fn", "function":
                modifiers.insert(.function)
            case "":
                // Edge case like "command++"
                if keyToken == nil && working.hasSuffix("++") {
                    keyToken = "+"
                }
            default:
                keyToken = part
            }
        }

        guard let key = keyToken, !key.isEmpty else {
            return nil
        }

        let keyCode = virtualKeyCode(for: key)
        return KeyComboSpec(keyCode: keyCode, key: key, modifiers: modifiers, target: defaultTarget)
    }

    private static func parseDictionary(_ dict: [String: Any], defaultTarget: KeyComboTarget) -> KeyComboSpec? {
        let lowerDict = Dictionary(uniqueKeysWithValues: dict.map { ($0.key.lowercased(), $0.value) })

        let target: KeyComboTarget
        if let rawTarget = lowerDict["target"] as? String,
           let parsedTarget = KeyComboTarget(rawValue: rawTarget.lowercased()) {
            target = parsedTarget
        } else {
            target = defaultTarget
        }

        var modifiers: ModifierFlags = []
        if let rawMods = lowerDict["modifiers"] as? [String] {
            for mod in rawMods {
                switch mod.lowercased() {
                case "cmd", "command": modifiers.insert(.command)
                case "shift": modifiers.insert(.shift)
                case "opt", "option", "alt": modifiers.insert(.option)
                case "ctrl", "control": modifiers.insert(.control)
                case "fn", "function": modifiers.insert(.function)
                default: break
                }
            }
        } else if let rawModsMask = lowerDict["modifiers"] as? Int {
            // Support either BobClip ModifierFlags rawValue or NSEventModifierFlags masks
            let flags = UInt(bitPattern: rawModsMask)
            if flags & UInt(1 << 20) != 0 { modifiers.insert(.command) }
            if flags & UInt(1 << 17) != 0 { modifiers.insert(.shift) }
            if flags & UInt(1 << 19) != 0 { modifiers.insert(.option) }
            if flags & UInt(1 << 18) != 0 { modifiers.insert(.control) }
            if flags < 64 {
                modifiers.formUnion(ModifierFlags(rawValue: flags))
            }
        }

        let keyCode = (lowerDict["keycode"] as? NSNumber)?.uint16Value
            ?? (lowerDict["key code"] as? NSNumber)?.uint16Value
        let keyString = (lowerDict["key"] as? String)
            ?? (lowerDict["keychar"] as? String)
            ?? (lowerDict["key char"] as? String)

        guard keyCode != nil || (keyString?.isEmpty == false) else {
            return nil
        }

        let resolvedKeyCode = keyCode ?? keyString.flatMap { virtualKeyCode(for: $0) }
        return KeyComboSpec(keyCode: resolvedKeyCode, key: keyString, modifiers: modifiers, target: target)
    }

    public static func virtualKeyCode(for key: String) -> UInt16? {
        let lower = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let mapped = specialKeyMap[lower] {
            return mapped
        }
        if lower.count == 1, let mapped = characterKeyMap[lower] {
            return mapped
        }
        return nil
    }

    private static let specialKeyMap: [String: UInt16] = [
        "return": UInt16(kVK_Return),
        "enter": UInt16(kVK_Return),
        "↩": UInt16(kVK_Return),
        "tab": UInt16(kVK_Tab),
        "⇥": UInt16(kVK_Tab),
        "space": UInt16(kVK_Space),
        "spacebar": UInt16(kVK_Space),
        "delete": UInt16(kVK_Delete),
        "backspace": UInt16(kVK_Delete),
        "⌫": UInt16(kVK_Delete),
        "forwarddelete": UInt16(kVK_ForwardDelete),
        "⌦": UInt16(kVK_ForwardDelete),
        "escape": UInt16(kVK_Escape),
        "esc": UInt16(kVK_Escape),
        "⎋": UInt16(kVK_Escape),
        "left": UInt16(kVK_LeftArrow),
        "←": UInt16(kVK_LeftArrow),
        "right": UInt16(kVK_RightArrow),
        "→": UInt16(kVK_RightArrow),
        "up": UInt16(kVK_UpArrow),
        "↑": UInt16(kVK_UpArrow),
        "down": UInt16(kVK_DownArrow),
        "↓": UInt16(kVK_DownArrow),
        "home": UInt16(kVK_Home),
        "end": UInt16(kVK_End),
        "pageup": UInt16(kVK_PageUp),
        "pagedown": UInt16(kVK_PageDown),
        "f1": UInt16(kVK_F1), "f2": UInt16(kVK_F2), "f3": UInt16(kVK_F3), "f4": UInt16(kVK_F4),
        "f5": UInt16(kVK_F5), "f6": UInt16(kVK_F6), "f7": UInt16(kVK_F7), "f8": UInt16(kVK_F8),
        "f9": UInt16(kVK_F9), "f10": UInt16(kVK_F10), "f11": UInt16(kVK_F11), "f12": UInt16(kVK_F12),
        "f13": UInt16(kVK_F13), "f14": UInt16(kVK_F14), "f15": UInt16(kVK_F15), "f16": UInt16(kVK_F16),
        "f17": UInt16(kVK_F17), "f18": UInt16(kVK_F18), "f19": UInt16(kVK_F19), "f20": UInt16(kVK_F20)
    ]

    private static let characterKeyMap: [String: UInt16] = [
        "a": UInt16(kVK_ANSI_A), "s": UInt16(kVK_ANSI_S), "d": UInt16(kVK_ANSI_D), "f": UInt16(kVK_ANSI_F),
        "h": UInt16(kVK_ANSI_H), "g": UInt16(kVK_ANSI_G), "z": UInt16(kVK_ANSI_Z), "x": UInt16(kVK_ANSI_X),
        "c": UInt16(kVK_ANSI_C), "v": UInt16(kVK_ANSI_V), "b": UInt16(kVK_ANSI_B), "q": UInt16(kVK_ANSI_Q),
        "w": UInt16(kVK_ANSI_W), "e": UInt16(kVK_ANSI_E), "r": UInt16(kVK_ANSI_R), "y": UInt16(kVK_ANSI_Y),
        "t": UInt16(kVK_ANSI_T), "1": UInt16(kVK_ANSI_1), "2": UInt16(kVK_ANSI_2), "3": UInt16(kVK_ANSI_3),
        "4": UInt16(kVK_ANSI_4), "6": UInt16(kVK_ANSI_6), "5": UInt16(kVK_ANSI_5), "=": UInt16(kVK_ANSI_Equal),
        "9": UInt16(kVK_ANSI_9), "7": UInt16(kVK_ANSI_7), "-": UInt16(kVK_ANSI_Minus), "8": UInt16(kVK_ANSI_8),
        "0": UInt16(kVK_ANSI_0), "]": UInt16(kVK_ANSI_RightBracket), "o": UInt16(kVK_ANSI_O), "u": UInt16(kVK_ANSI_U),
        "[": UInt16(kVK_ANSI_LeftBracket), "i": UInt16(kVK_ANSI_I), "p": UInt16(kVK_ANSI_P), "l": UInt16(kVK_ANSI_L),
        "j": UInt16(kVK_ANSI_J), "'": UInt16(kVK_ANSI_Quote), "k": UInt16(kVK_ANSI_K), ";": UInt16(kVK_ANSI_Semicolon),
        "\\": UInt16(kVK_ANSI_Backslash), ",": UInt16(kVK_ANSI_Comma), "/": UInt16(kVK_ANSI_Slash), "n": UInt16(kVK_ANSI_N),
        "m": UInt16(kVK_ANSI_M), ".": UInt16(kVK_ANSI_Period), "`": UInt16(kVK_ANSI_Grave)
    ]
}
