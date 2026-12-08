import AppKit
import Foundation
import HotKey

public enum AnnotationColorName: String, Codable, CaseIterable, Equatable {
    case red
    case green
    case blue
    case black
}

public struct ShortcutConfig: Codable, Equatable {
    public var key: String
    public var modifiers: [String]

    public static let `default` = ShortcutConfig(
        key: "7",
        modifiers: ["command", "shift"]
    )

    public init(key: String, modifiers: [String]) {
        self.key = key
        self.modifiers = modifiers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decodeIfPresent(String.self, forKey: .key) ?? Self.default.key
        self.modifiers = try container.decodeIfPresent([String].self, forKey: .modifiers) ?? Self.default.modifiers
    }

    public var hotKey: Key? {
        Self.parseKey(key)
    }

    public var validDisplayString: String? {
        hotKey != nil ? displayString : nil
    }

    public var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for mod in modifiers {
            switch mod.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
            case "command", "cmd", "⌘":
                flags.insert(.command)
            case "shift", "maj", "⇧":
                flags.insert(.shift)
            case "option", "alt", "opt", "⌥":
                flags.insert(.option)
            case "control", "ctrl", "⌃":
                flags.insert(.control)
            default:
                break
            }
        }
        return flags
    }

    public var displayString: String {
        var result = ""
        let flags = modifierFlags
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        result += Self.displayKeyName(for: key)
        return result
    }

    public static func displayKeyName(for raw: String) -> String {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "left", "leftarrow", "←": return "←"
        case "right", "rightarrow", "→": return "→"
        case "up", "uparrow", "↑": return "↑"
        case "down", "downarrow", "↓": return "↓"
        case "space": return "Space"
        case "return", "enter": return "↵"
        case "tab": return "⇥"
        default: return raw.uppercased()
        }
    }

    /// Maps key strings (including French AZERTY top-row equivalents like "è" -> .seven)
    /// to Carbon physical virtual keycodes via HotKey.Key.
    public static func parseKey(_ raw: String) -> Key? {
        let normalized = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch normalized {
        case "0", "à": return .zero
        case "1", "&": return .one
        case "2", "é": return .two
        case "3", "\"": return .three
        case "4", "'": return .four
        case "5", "(": return .five
        case "6", "§", "-": return .six
        case "7", "è": return .seven
        case "8", "!": return .eight
        case "9", "ç": return .nine
        case "a": return .a
        case "b": return .b
        case "c": return .c
        case "d": return .d
        case "e": return .e
        case "f": return .f
        case "g": return .g
        case "h": return .h
        case "i": return .i
        case "j": return .j
        case "k": return .k
        case "l": return .l
        case "m": return .m
        case "n": return .n
        case "o": return .o
        case "p": return .p
        case "q": return .q
        case "r": return .r
        case "s": return .s
        case "t": return .t
        case "u": return .u
        case "v": return .v
        case "w": return .w
        case "x": return .x
        case "y": return .y
        case "z": return .z
        case "f1": return .f1
        case "f2": return .f2
        case "f3": return .f3
        case "f4": return .f4
        case "f5": return .f5
        case "f6": return .f6
        case "f7": return .f7
        case "f8": return .f8
        case "f9": return .f9
        case "f10": return .f10
        case "f11": return .f11
        case "f12": return .f12
        case "f13": return .f13
        case "f14": return .f14
        case "f15": return .f15
        case "f16": return .f16
        case "f17": return .f17
        case "f18": return .f18
        case "f19": return .f19
        case "f20": return .f20
        case "left", "leftarrow", "←": return .leftArrow
        case "right", "rightarrow", "→": return .rightArrow
        case "up", "uparrow", "↑": return .upArrow
        case "down", "downarrow", "↓": return .downArrow
        case "space": return .space
        case "return", "enter": return .return
        case "tab": return .tab
        default: return nil
        }
    }

    public static func canonicalKeyName(for key: Key) -> String? {
        switch key {
        case .zero: return "0"
        case .one: return "1"
        case .two: return "2"
        case .three: return "3"
        case .four: return "4"
        case .five: return "5"
        case .six: return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine: return "9"
        case .a: return "a"
        case .b: return "b"
        case .c: return "c"
        case .d: return "d"
        case .e: return "e"
        case .f: return "f"
        case .g: return "g"
        case .h: return "h"
        case .i: return "i"
        case .j: return "j"
        case .k: return "k"
        case .l: return "l"
        case .m: return "m"
        case .n: return "n"
        case .o: return "o"
        case .p: return "p"
        case .q: return "q"
        case .r: return "r"
        case .s: return "s"
        case .t: return "t"
        case .u: return "u"
        case .v: return "v"
        case .w: return "w"
        case .x: return "x"
        case .y: return "y"
        case .z: return "z"
        case .f1: return "f1"
        case .f2: return "f2"
        case .f3: return "f3"
        case .f4: return "f4"
        case .f5: return "f5"
        case .f6: return "f6"
        case .f7: return "f7"
        case .f8: return "f8"
        case .f9: return "f9"
        case .f10: return "f10"
        case .f11: return "f11"
        case .f12: return "f12"
        case .f13: return "f13"
        case .f14: return "f14"
        case .f15: return "f15"
        case .f16: return "f16"
        case .f17: return "f17"
        case .f18: return "f18"
        case .f19: return "f19"
        case .f20: return "f20"
        case .leftArrow: return "left"
        case .rightArrow: return "right"
        case .upArrow: return "up"
        case .downArrow: return "down"
        case .space: return "space"
        case .return: return "return"
        case .tab: return "tab"
        default: return nil
        }
    }

    public static func isFunctionKey(_ key: Key) -> Bool {
        switch key {
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10,
             .f11, .f12, .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20:
            return true
        default:
            return false
        }
    }

    /// Converts a keyDown NSEvent into a ShortcutConfig for UI shortcut recording.
    /// Bare function keys (F1–F20) are allowed without modifiers; other keys require at least one modifier.
    public static func from(event: NSEvent) -> ShortcutConfig? {
        guard let key = Key(carbonKeyCode: UInt32(event.keyCode)),
              let name = canonicalKeyName(for: key) else {
            return nil
        }
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        var mods: [String] = []
        if flags.contains(.control) { mods.append("control") }
        if flags.contains(.option) { mods.append("option") }
        if flags.contains(.shift) { mods.append("shift") }
        if flags.contains(.command) { mods.append("command") }

        if mods.isEmpty && !isFunctionKey(key) {
            return nil
        }
        return ShortcutConfig(key: name, modifiers: mods)
    }
}

public struct ColorPaletteConfig: Codable, Equatable {
    public var red: String
    public var green: String
    public var blue: String
    public var black: String

    public static let `default` = ColorPaletteConfig(
        red: "#FF3B30",
        green: "#34C759",
        blue: "#007AFF",
        black: "#000000"
    )

    public init(red: String, green: String, blue: String, black: String) {
        self.red = red
        self.green = green
        self.blue = blue
        self.black = black
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.red = try container.decodeIfPresent(String.self, forKey: .red) ?? Self.default.red
        self.green = try container.decodeIfPresent(String.self, forKey: .green) ?? Self.default.green
        self.blue = try container.decodeIfPresent(String.self, forKey: .blue) ?? Self.default.blue
        self.black = try container.decodeIfPresent(String.self, forKey: .black) ?? Self.default.black
    }

    public func hex(for name: AnnotationColorName) -> String {
        switch name {
        case .red: return red
        case .green: return green
        case .blue: return blue
        case .black: return black
        }
    }

    public func nsColor(for name: AnnotationColorName) -> NSColor {
        NSColor.fromHex(hex(for: name)) ?? {
            switch name {
            case .red: return .systemRed
            case .green: return .systemGreen
            case .blue: return .systemBlue
            case .black: return .black
            }
        }()
    }
}

public struct ScreenshotConfig: Codable, Equatable {
    public var shortcut: ShortcutConfig?
    public var saveDirectory: String
    public var filenamePrefix: String
    public var dimOpacity: CGFloat
    public var defaultColor: AnnotationColorName
    public var colors: ColorPaletteConfig
    public var strokeWidth: CGFloat
    public var pixelateBlockSize: CGFloat
    public var fontName: String
    public var fontSize: CGFloat

    public static let `default` = ScreenshotConfig(
        shortcut: .default,
        saveDirectory: "~/Downloads",
        filenamePrefix: "Screenshot",
        dimOpacity: 0.38,
        defaultColor: .red,
        colors: .default,
        strokeWidth: 3.0,
        pixelateBlockSize: 12.0,
        fontName: "Arial",
        fontSize: 12.0
    )

    public init(
        shortcut: ShortcutConfig? = .default,
        saveDirectory: String = "~/Downloads",
        filenamePrefix: String = "Screenshot",
        dimOpacity: CGFloat = 0.38,
        defaultColor: AnnotationColorName = .red,
        colors: ColorPaletteConfig = .default,
        strokeWidth: CGFloat = 3.0,
        pixelateBlockSize: CGFloat = 12.0,
        fontName: String = "Arial",
        fontSize: CGFloat = 12.0
    ) {
        self.shortcut = shortcut
        self.saveDirectory = saveDirectory
        self.filenamePrefix = filenamePrefix
        self.dimOpacity = dimOpacity
        self.defaultColor = defaultColor
        self.colors = colors
        self.strokeWidth = strokeWidth
        self.pixelateBlockSize = pixelateBlockSize
        self.fontName = fontName
        self.fontSize = fontSize
    }

    private enum CodingKeys: String, CodingKey {
        case shortcut
        case saveDirectory
        case filenamePrefix
        case dimOpacity
        case defaultColor
        case colors
        case strokeWidth
        case pixelateBlockSize
        case fontName
        case fontSize
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.shortcut) {
            self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut)
        } else {
            self.shortcut = Self.default.shortcut
        }
        self.saveDirectory = try container.decodeIfPresent(String.self, forKey: .saveDirectory) ?? Self.default.saveDirectory
        self.filenamePrefix = try container.decodeIfPresent(String.self, forKey: .filenamePrefix) ?? Self.default.filenamePrefix
        let rawOpacity = try container.decodeIfPresent(CGFloat.self, forKey: .dimOpacity) ?? Self.default.dimOpacity
        self.dimOpacity = min(max(rawOpacity, 0.05), 0.9)
        self.defaultColor = try container.decodeIfPresent(AnnotationColorName.self, forKey: .defaultColor) ?? Self.default.defaultColor
        self.colors = try container.decodeIfPresent(ColorPaletteConfig.self, forKey: .colors) ?? Self.default.colors
        let rawStroke = try container.decodeIfPresent(CGFloat.self, forKey: .strokeWidth) ?? Self.default.strokeWidth
        self.strokeWidth = max(rawStroke, 1.0)
        let rawPixelate = try container.decodeIfPresent(CGFloat.self, forKey: .pixelateBlockSize) ?? Self.default.pixelateBlockSize
        self.pixelateBlockSize = min(max(rawPixelate, 4.0), 48.0)
        self.fontName = try container.decodeIfPresent(String.self, forKey: .fontName) ?? Self.default.fontName
        let rawFontSize = try container.decodeIfPresent(CGFloat.self, forKey: .fontSize) ?? Self.default.fontSize
        self.fontSize = max(rawFontSize, 6.0)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(shortcut, forKey: .shortcut)
        try container.encode(saveDirectory, forKey: .saveDirectory)
        try container.encode(filenamePrefix, forKey: .filenamePrefix)
        try container.encode(dimOpacity, forKey: .dimOpacity)
        try container.encode(defaultColor, forKey: .defaultColor)
        try container.encode(colors, forKey: .colors)
        try container.encode(strokeWidth, forKey: .strokeWidth)
        try container.encode(pixelateBlockSize, forKey: .pixelateBlockSize)
        try container.encode(fontName, forKey: .fontName)
        try container.encode(fontSize, forKey: .fontSize)
    }

    public var resolvedSaveDirectoryURL: URL {
        let expanded = (saveDirectory as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public var textFont: NSFont {
        NSFont(name: fontName, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
    }
}

public struct ClipboardConfig: Codable, Equatable {
    public var shortcut: ShortcutConfig?
    public var maxItems: Int
    public var trimOnPaste: Bool
    public var ignoreConcealed: Bool

    public static let `default` = ClipboardConfig(
        shortcut: ShortcutConfig(key: "v", modifiers: ["command", "option"]),
        maxItems: 50,
        trimOnPaste: true,
        ignoreConcealed: true
    )

    public init(
        shortcut: ShortcutConfig? = ShortcutConfig(key: "v", modifiers: ["command", "option"]),
        maxItems: Int = 50,
        trimOnPaste: Bool = true,
        ignoreConcealed: Bool = true
    ) {
        self.shortcut = shortcut
        self.maxItems = max(1, maxItems)
        self.trimOnPaste = trimOnPaste
        self.ignoreConcealed = ignoreConcealed
    }

    private enum CodingKeys: String, CodingKey {
        case shortcut
        case maxItems
        case trimOnPaste
        case ignoreConcealed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.shortcut) {
            self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut)
        } else {
            self.shortcut = Self.default.shortcut
        }
        let rawMax = try container.decodeIfPresent(Int.self, forKey: .maxItems) ?? Self.default.maxItems
        self.maxItems = min(max(rawMax, 1), 500)
        self.trimOnPaste = try container.decodeIfPresent(Bool.self, forKey: .trimOnPaste) ?? Self.default.trimOnPaste
        self.ignoreConcealed = try container.decodeIfPresent(Bool.self, forKey: .ignoreConcealed) ?? Self.default.ignoreConcealed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(shortcut, forKey: .shortcut)
        try container.encode(maxItems, forKey: .maxItems)
        try container.encode(trimOnPaste, forKey: .trimOnPaste)
        try container.encode(ignoreConcealed, forKey: .ignoreConcealed)
    }
}

public struct ColorPickerConfig: Codable, Equatable {
    public var shortcut: ShortcutConfig?
    public var uppercaseHex: Bool
    public var includeHashPrefix: Bool

    public static let `default` = ColorPickerConfig(
        shortcut: ShortcutConfig(key: "c", modifiers: ["command", "option"]),
        uppercaseHex: true,
        includeHashPrefix: true
    )

    public init(
        shortcut: ShortcutConfig? = ShortcutConfig(key: "c", modifiers: ["command", "option"]),
        uppercaseHex: Bool = true,
        includeHashPrefix: Bool = true
    ) {
        self.shortcut = shortcut
        self.uppercaseHex = uppercaseHex
        self.includeHashPrefix = includeHashPrefix
    }

    private enum CodingKeys: String, CodingKey {
        case shortcut
        case uppercaseHex
        case includeHashPrefix
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.shortcut) {
            self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut)
        } else {
            self.shortcut = Self.default.shortcut
        }
        self.uppercaseHex = try container.decodeIfPresent(Bool.self, forKey: .uppercaseHex) ?? Self.default.uppercaseHex
        self.includeHashPrefix = try container.decodeIfPresent(Bool.self, forKey: .includeHashPrefix) ?? Self.default.includeHashPrefix
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(shortcut, forKey: .shortcut)
        try container.encode(uppercaseHex, forKey: .uppercaseHex)
        try container.encode(includeHashPrefix, forKey: .includeHashPrefix)
    }
}

public enum SecretDeliveryMode: String, Codable, Equatable, CaseIterable {
    case paste
    case type

    public var displayName: String {
        switch self {
        case .paste: return "Concealed Paste + Restore"
        case .type: return "Direct Keystrokes"
        }
    }
}

public struct SecretEntryConfig: Codable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var shortcut: ShortcutConfig
    public var delivery: SecretDeliveryMode
    public var pressEnter: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        label: String,
        shortcut: ShortcutConfig,
        delivery: SecretDeliveryMode = .paste,
        pressEnter: Bool = false
    ) {
        self.id = id
        self.label = label
        self.shortcut = shortcut
        self.delivery = delivery
        self.pressEnter = pressEnter
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        self.label = try container.decodeIfPresent(String.self, forKey: .label) ?? "Secret"
        self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut)
            ?? ShortcutConfig(key: "f11", modifiers: [])
        self.delivery = try container.decodeIfPresent(SecretDeliveryMode.self, forKey: .delivery) ?? .paste
        self.pressEnter = try container.decodeIfPresent(Bool.self, forKey: .pressEnter) ?? false
    }
}

public struct SecretsConfig: Codable, Equatable {
    public var touchIdGraceSeconds: Int
    public var allowPasswordFallback: Bool
    public var entries: [SecretEntryConfig]

    public static let `default` = SecretsConfig(
        touchIdGraceSeconds: 30,
        allowPasswordFallback: true,
        entries: []
    )

    public init(
        touchIdGraceSeconds: Int = 30,
        allowPasswordFallback: Bool = true,
        entries: [SecretEntryConfig] = SecretsConfig.default.entries
    ) {
        self.touchIdGraceSeconds = min(max(touchIdGraceSeconds, 0), 600)
        self.allowPasswordFallback = allowPasswordFallback
        self.entries = entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawGrace = try container.decodeIfPresent(Int.self, forKey: .touchIdGraceSeconds) ?? Self.default.touchIdGraceSeconds
        self.touchIdGraceSeconds = min(max(rawGrace, 0), 600)
        self.allowPasswordFallback = try container.decodeIfPresent(Bool.self, forKey: .allowPasswordFallback) ?? Self.default.allowPasswordFallback
        self.entries = try container.decodeIfPresent([SecretEntryConfig].self, forKey: .entries) ?? Self.default.entries
    }
}

public enum WindowAction: String, Codable, Equatable, CaseIterable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case maximize
    case center
    case nextDisplay
    case previousDisplay
    case nextDesktop
    case previousDesktop

    public var displayName: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        case .nextDesktop: return "Next Desktop (Space)"
        case .previousDesktop: return "Previous Desktop (Space)"
        }
    }
}

public struct WindowBindingConfig: Codable, Equatable {
    public var action: WindowAction
    public var shortcut: ShortcutConfig

    public init(action: WindowAction, shortcut: ShortcutConfig) {
        self.action = action
        self.shortcut = shortcut
    }
}

public struct WindowManagerConfig: Codable, Equatable {
    public var enabled: Bool
    public var cycleFractions: Bool
    public var bindings: [WindowBindingConfig]

    public static let `default` = WindowManagerConfig(
        enabled: true,
        cycleFractions: true,
        bindings: [
            WindowBindingConfig(action: .leftHalf, shortcut: ShortcutConfig(key: "left", modifiers: ["option", "command"])),
            WindowBindingConfig(action: .rightHalf, shortcut: ShortcutConfig(key: "right", modifiers: ["option", "command"])),
            WindowBindingConfig(action: .maximize, shortcut: ShortcutConfig(key: "up", modifiers: ["option", "command"])),
            WindowBindingConfig(action: .maximize, shortcut: ShortcutConfig(key: "f", modifiers: ["option", "command"])),
            WindowBindingConfig(action: .nextDisplay, shortcut: ShortcutConfig(key: "right", modifiers: ["control", "option", "command"])),
            WindowBindingConfig(action: .previousDisplay, shortcut: ShortcutConfig(key: "left", modifiers: ["control", "option", "command"]))
        ]
    )

    public init(
        enabled: Bool = true,
        cycleFractions: Bool = true,
        bindings: [WindowBindingConfig] = WindowManagerConfig.default.bindings
    ) {
        self.enabled = enabled
        self.cycleFractions = cycleFractions
        self.bindings = bindings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? Self.default.enabled
        self.cycleFractions = try container.decodeIfPresent(Bool.self, forKey: .cycleFractions) ?? Self.default.cycleFractions
        self.bindings = try container.decodeIfPresent([WindowBindingConfig].self, forKey: .bindings) ?? Self.default.bindings
    }

    /// Formats a menu item title with any currently bound shortcut(s) for the given actions.
    public func menuTitle(base: String, for actions: [WindowAction]) -> String {
        guard enabled else { return base }
        let actionSet = Set(actions)
        var seen = Set<String>()
        var shortcuts: [String] = []
        for binding in bindings where actionSet.contains(binding.action) {
            if let display = binding.shortcut.validDisplayString, seen.insert(display).inserted {
                shortcuts.append(display)
            }
        }
        guard !shortcuts.isEmpty else { return base }
        return "\(base) (\(shortcuts.joined(separator: " / ")))"
    }
}

public struct TextExtractorConfig: Codable, Equatable {
    public var shortcut: ShortcutConfig?
    public var dimOpacity: CGFloat
    public var languages: [String]
    public var fastMode: Bool

    public static let `default` = TextExtractorConfig(
        shortcut: ShortcutConfig(key: "t", modifiers: ["command", "option"]),
        dimOpacity: 0.35,
        languages: ["en-US", "fr-FR"],
        fastMode: false
    )

    public init(
        shortcut: ShortcutConfig? = ShortcutConfig(key: "t", modifiers: ["command", "option"]),
        dimOpacity: CGFloat = 0.35,
        languages: [String] = ["en-US", "fr-FR"],
        fastMode: Bool = false
    ) {
        self.shortcut = shortcut
        self.dimOpacity = min(max(dimOpacity, 0.05), 0.9)
        self.languages = languages
        self.fastMode = fastMode
    }

    private enum CodingKeys: String, CodingKey {
        case shortcut
        case dimOpacity
        case languages
        case fastMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.shortcut) {
            self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut)
        } else {
            self.shortcut = Self.default.shortcut
        }
        let rawOpacity = try container.decodeIfPresent(CGFloat.self, forKey: .dimOpacity) ?? Self.default.dimOpacity
        self.dimOpacity = min(max(rawOpacity, 0.05), 0.9)
        self.languages = try container.decodeIfPresent([String].self, forKey: .languages) ?? Self.default.languages
        self.fastMode = try container.decodeIfPresent(Bool.self, forKey: .fastMode) ?? Self.default.fastMode
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(shortcut, forKey: .shortcut)
        try container.encode(dimOpacity, forKey: .dimOpacity)
        try container.encode(languages, forKey: .languages)
        try container.encode(fastMode, forKey: .fastMode)
    }
}

public struct AwakeConfig: Codable, Equatable {
    public var defaultDurationMinutes: Int
    public var keepDisplayAwake: Bool
    public var shortcut: ShortcutConfig?

    public static let `default` = AwakeConfig(
        defaultDurationMinutes: 60,
        keepDisplayAwake: true,
        shortcut: nil
    )

    public init(
        defaultDurationMinutes: Int = 60,
        keepDisplayAwake: Bool = true,
        shortcut: ShortcutConfig? = nil
    ) {
        self.defaultDurationMinutes = min(max(defaultDurationMinutes, 0), 1440)
        self.keepDisplayAwake = keepDisplayAwake
        self.shortcut = shortcut
    }

    private enum CodingKeys: String, CodingKey {
        case defaultDurationMinutes
        case keepDisplayAwake
        case shortcut
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawMin = try container.decodeIfPresent(Int.self, forKey: .defaultDurationMinutes) ?? Self.default.defaultDurationMinutes
        self.defaultDurationMinutes = min(max(rawMin, 0), 1440)
        self.keepDisplayAwake = try container.decodeIfPresent(Bool.self, forKey: .keepDisplayAwake) ?? Self.default.keepDisplayAwake
        self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(defaultDurationMinutes, forKey: .defaultDurationMinutes)
        try container.encode(keepDisplayAwake, forKey: .keepDisplayAwake)
        try container.encode(shortcut, forKey: .shortcut)
    }
}

public struct SwiftToysConfig: Codable, Equatable {
    public var screenshot: ScreenshotConfig
    public var clipboard: ClipboardConfig
    public var colorPicker: ColorPickerConfig
    public var secrets: SecretsConfig
    public var windowManager: WindowManagerConfig
    public var textExtractor: TextExtractorConfig
    public var awake: AwakeConfig

    public static let `default` = SwiftToysConfig(
        screenshot: .default,
        clipboard: .default,
        colorPicker: .default,
        secrets: .default,
        windowManager: .default,
        textExtractor: .default,
        awake: .default
    )

    public init(
        screenshot: ScreenshotConfig = .default,
        clipboard: ClipboardConfig = .default,
        colorPicker: ColorPickerConfig = .default,
        secrets: SecretsConfig = .default,
        windowManager: WindowManagerConfig = .default,
        textExtractor: TextExtractorConfig = .default,
        awake: AwakeConfig = .default
    ) {
        self.screenshot = screenshot
        self.clipboard = clipboard
        self.colorPicker = colorPicker
        self.secrets = secrets
        self.windowManager = windowManager
        self.textExtractor = textExtractor
        self.awake = awake
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.screenshot = try container.decodeIfPresent(ScreenshotConfig.self, forKey: .screenshot) ?? .default
        self.clipboard = try container.decodeIfPresent(ClipboardConfig.self, forKey: .clipboard) ?? .default
        self.colorPicker = try container.decodeIfPresent(ColorPickerConfig.self, forKey: .colorPicker) ?? .default
        self.secrets = try container.decodeIfPresent(SecretsConfig.self, forKey: .secrets) ?? .default
        self.windowManager = try container.decodeIfPresent(WindowManagerConfig.self, forKey: .windowManager) ?? .default
        self.textExtractor = try container.decodeIfPresent(TextExtractorConfig.self, forKey: .textExtractor) ?? .default
        self.awake = try container.decodeIfPresent(AwakeConfig.self, forKey: .awake) ?? .default
    }

    public static var defaultConfigURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("swifttoys", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    public static var legacyScreenshotConfigURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("screenshot", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    public static func loadOrCreate(
        at url: URL = defaultConfigURL,
        legacyURL: URL? = legacyScreenshotConfigURL
    ) -> SwiftToysConfig {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            var initial = SwiftToysConfig.default
            if let legacyURL, fm.fileExists(atPath: legacyURL.path),
               let legacyData = try? Data(contentsOf: legacyURL),
               let legacyScreenshot = try? JSONDecoder().decode(ScreenshotConfig.self, from: legacyData) {
                initial.screenshot = legacyScreenshot
            }
            try? save(initial, to: url)
            return initial
        }
        do {
            let data = try Data(contentsOf: url)
            var decoded = try JSONDecoder().decode(SwiftToysConfig.self, from: data)
            // Backfill newly added tool sections into existing config file so Open Config shows them
            if let rawDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let needsBackfill = rawDict["clipboard"] == nil
                    || rawDict["colorPicker"] == nil
                    || rawDict["secrets"] == nil
                    || rawDict["windowManager"] == nil
                    || rawDict["textExtractor"] == nil
                    || rawDict["awake"] == nil
                    || (rawDict["textExtractor"] as? [String: Any])?["languages"] == nil

                // One-time backfill of Next/Previous Display bindings when upgrading from older config
                if rawDict["textExtractor"] == nil, rawDict["windowManager"] != nil {
                    let existingActions = Set(decoded.windowManager.bindings.map(\.action))
                    if !existingActions.contains(.nextDisplay) {
                        decoded.windowManager.bindings.append(
                            WindowBindingConfig(action: .nextDisplay, shortcut: ShortcutConfig(key: "right", modifiers: ["control", "option", "command"]))
                        )
                    }
                    if !existingActions.contains(.previousDisplay) {
                        decoded.windowManager.bindings.append(
                            WindowBindingConfig(action: .previousDisplay, shortcut: ShortcutConfig(key: "left", modifiers: ["control", "option", "command"]))
                        )
                    }
                }

                if needsBackfill {
                    try? save(decoded, to: url)
                }
            }
            return decoded
        } catch {
            NSLog("SwiftToys: Failed to decode config at \(url.path): \(error). Falling back to defaults.")
            return .default
        }
    }

    public static func save(_ config: SwiftToysConfig, to url: URL = defaultConfigURL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: url, options: .atomic)
    }
}

public extension NSColor {
    static func fromHex(_ hex: String) -> NSColor? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
            let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
            let b = CGFloat(value & 0x0000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = CGFloat((value & 0xFF000000) >> 24) / 255.0
            let g = CGFloat((value & 0x00FF0000) >> 16) / 255.0
            let b = CGFloat((value & 0x0000FF00) >> 8) / 255.0
            let a = CGFloat(value & 0x000000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
    }
}
