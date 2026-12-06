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

    public var hotKey: Key {
        Self.parseKey(key) ?? .seven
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
        return flags.isEmpty ? [.command, .shift] : flags
    }

    public var displayString: String {
        var result = ""
        let flags = modifierFlags
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        result += key.uppercased()
        return result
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
        case "space": return .space
        default: return nil
        }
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
    public var shortcut: ShortcutConfig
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
        shortcut: ShortcutConfig = .default,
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

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.shortcut = try container.decodeIfPresent(ShortcutConfig.self, forKey: .shortcut) ?? Self.default.shortcut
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

    public var resolvedSaveDirectoryURL: URL {
        let expanded = (saveDirectory as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public var textFont: NSFont {
        NSFont(name: fontName, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
    }
}

public struct PowerToysConfig: Codable, Equatable {
    public var screenshot: ScreenshotConfig

    public static let `default` = PowerToysConfig(screenshot: .default)

    public init(screenshot: ScreenshotConfig = .default) {
        self.screenshot = screenshot
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.screenshot = try container.decodeIfPresent(ScreenshotConfig.self, forKey: .screenshot) ?? .default
    }

    public static var defaultConfigURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("powertoys", isDirectory: true)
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
    ) -> PowerToysConfig {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            var initial = PowerToysConfig.default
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
            return try JSONDecoder().decode(PowerToysConfig.self, from: data)
        } catch {
            NSLog("PowerToys: Failed to decode config at \(url.path): \(error). Falling back to defaults.")
            return .default
        }
    }

    public static func save(_ config: PowerToysConfig, to url: URL = defaultConfigURL) throws {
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
