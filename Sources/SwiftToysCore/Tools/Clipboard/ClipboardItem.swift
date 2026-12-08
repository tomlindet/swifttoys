import AppKit
import CryptoKit
import Darwin
import Foundation

public enum PinDuration: Codable, Equatable {
    case permanent
    case oneHour(expiresAt: Date)
    case untilReboot(bootTime: TimeInterval)

    public func isExpired(now: Date = Date(), currentBootTime: TimeInterval = SystemBootTime.currentBootTime()) -> Bool {
        switch self {
        case .permanent:
            return false
        case .oneHour(let expiresAt):
            return now >= expiresAt
        case .untilReboot(let bootTime):
            return abs(bootTime - currentBootTime) > 5.0
        }
    }

    public func badgeText(now: Date = Date()) -> String {
        switch self {
        case .permanent:
            return "Pinned"
        case .oneHour(let expiresAt):
            let remaining = max(0, expiresAt.timeIntervalSince(now))
            let minutes = max(1, Int(ceil(remaining / 60.0)))
            return "\(minutes)m"
        case .untilReboot:
            return "Reboot"
        }
    }
}

public enum ClipboardPayload: Codable, Equatable {
    case text(String)
    case image(filename: String, width: Int, height: Int)

    public var isImage: Bool {
        if case .image = self { return true }
        return false
    }

    public var textValue: String? {
        if case let .text(str) = self { return str }
        return nil
    }
}

public struct ClipboardEntry: Codable, Equatable, Identifiable {
    public let id: UUID
    public var createdAt: Date
    public var lastUsedAt: Date
    public let payload: ClipboardPayload
    public var pin: PinDuration?
    public let contentHash: String

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        lastUsedAt: Date = Date(),
        payload: ClipboardPayload,
        pin: PinDuration? = nil,
        contentHash: String
    ) {
        self.id = id
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.payload = payload
        self.pin = pin
        self.contentHash = contentHash
    }

    public var isPinned: Bool {
        pin != nil
    }

    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        switch payload {
        case .text(let str):
            return str.localizedCaseInsensitiveContains(trimmed)
        case .image(_, let w, let h):
            let desc = "image screenshot \(w)x\(h) \(w) × \(h)"
            return desc.localizedCaseInsensitiveContains(trimmed)
        }
    }
}

public enum SystemBootTime {
    public static func currentBootTime() -> TimeInterval {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &tv, &size, nil, 0) == 0 {
            return TimeInterval(tv.tv_sec)
        }
        return ProcessInfo.processInfo.systemUptime
    }
}

public enum ClipboardHash {
    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }
}

public enum ClipboardTextFormatter {
    public static func textForPaste(_ rawText: String, trimByDefault: Bool, forceRaw: Bool) -> String {
        if forceRaw || !trimByDefault {
            return rawText
        }
        return rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum HexColorDetector {
    /// Detects standalone CSS-style hex color strings (`#RGB`, `#RRGGBB`, `#RRGGBBAA`)
    /// so the clipboard manager can display a subtle color swatch preview.
    public static func detectColor(in text: String) -> NSColor? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = String(trimmed.dropFirst())

        let expanded: String
        switch hex.count {
        case 3:
            let chars = Array(hex)
            expanded = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
        case 6, 8:
            expanded = hex
        default:
            return nil
        }

        guard expanded.allSatisfy({ $0.isHexDigit }) else { return nil }
        return NSColor.fromHex("#" + expanded)
    }
}
