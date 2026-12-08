import AppKit
import Foundation

public final class ClipboardStore {
    public private(set) var entries: [ClipboardEntry] = []
    public var maxUnpinnedItems: Int

    private let storageDirectory: URL
    private let pinsFileURL: URL
    private let imagesDirectory: URL
    private var inMemoryImages: [String: Data] = [:]
    private let bootTimeProvider: () -> TimeInterval

    public static var defaultStorageDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("SwiftToys", isDirectory: true)
            .appendingPathComponent("clipboard", isDirectory: true)
    }

    public init(
        maxUnpinnedItems: Int = 50,
        storageDirectory: URL = defaultStorageDirectory,
        bootTimeProvider: @escaping () -> TimeInterval = SystemBootTime.currentBootTime
    ) {
        self.maxUnpinnedItems = max(1, maxUnpinnedItems)
        self.storageDirectory = storageDirectory
        self.pinsFileURL = storageDirectory.appendingPathComponent("pins.json", isDirectory: false)
        self.imagesDirectory = storageDirectory.appendingPathComponent("images", isDirectory: true)
        self.bootTimeProvider = bootTimeProvider
        loadPersistedPins()
    }

    // MARK: - Queries

    public func historyEntries(matching query: String = "", now: Date = Date()) -> [ClipboardEntry] {
        pruneExpiredPins(now: now)
        return entries.filter { $0.matches(query: query) }
    }

    public func pinnedEntries(matching query: String = "", now: Date = Date()) -> [ClipboardEntry] {
        pruneExpiredPins(now: now)
        return entries.filter { $0.isPinned && $0.matches(query: query) }
    }

    public func imageData(for entry: ClipboardEntry) -> Data? {
        guard case let .image(filename, _, _) = entry.payload else { return nil }
        if let mem = inMemoryImages[filename] {
            return mem
        }
        let diskURL = imagesDirectory.appendingPathComponent(filename)
        return try? Data(contentsOf: diskURL)
    }

    public func nsImage(for entry: ClipboardEntry) -> NSImage? {
        guard let data = imageData(for: entry) else { return nil }
        return NSImage(data: data)
    }

    // MARK: - Mutations

    @discardableResult
    public func recordText(_ text: String, now: Date = Date()) -> ClipboardEntry? {
        guard !text.isEmpty else { return nil }
        let hash = "text:" + ClipboardHash.sha256Hex(text)

        if let existingIdx = entries.firstIndex(where: { $0.contentHash == hash }) {
            var existing = entries.remove(at: existingIdx)
            existing.lastUsedAt = now
            entries.insert(existing, at: 0)
            persistPins()
            return existing
        }

        let entry = ClipboardEntry(
            createdAt: now,
            lastUsedAt: now,
            payload: .text(text),
            pin: nil,
            contentHash: hash
        )
        entries.insert(entry, at: 0)
        enforceLimit()
        return entry
    }

    @discardableResult
    public func recordImage(pngData: Data, width: Int, height: Int, now: Date = Date()) -> ClipboardEntry? {
        guard !pngData.isEmpty, width > 0, height > 0 else { return nil }
        let hash = "img:" + ClipboardHash.sha256Hex(pngData)

        if let existingIdx = entries.firstIndex(where: { $0.contentHash == hash }) {
            var existing = entries.remove(at: existingIdx)
            existing.lastUsedAt = now
            entries.insert(existing, at: 0)
            persistPins()
            return existing
        }

        let id = UUID()
        let filename = "\(id.uuidString).png"
        inMemoryImages[filename] = pngData

        let entry = ClipboardEntry(
            id: id,
            createdAt: now,
            lastUsedAt: now,
            payload: .image(filename: filename, width: width, height: height),
            pin: nil,
            contentHash: hash
        )
        entries.insert(entry, at: 0)
        enforceLimit()
        return entry
    }

    public func bumpToTop(id: UUID, now: Date = Date()) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries.remove(at: idx)
        entry.lastUsedAt = now
        entries.insert(entry, at: 0)
        if entry.isPinned {
            persistPins()
        }
    }

    public func remove(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let removed = entries.remove(at: idx)
        cleanupImage(for: removed)
        if removed.isPinned {
            persistPins()
        }
    }

    public func setPin(_ pin: PinDuration?, for id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].pin = pin

        if let pin {
            // Persist image to disk if this entry is pinned
            if case let .image(filename, _, _) = entries[idx].payload,
               let data = imageData(for: entries[idx]) {
                saveImageToDisk(data: data, filename: filename)
            }
            _ = pin
        } else {
            // Unpinned image only needs in-memory storage; remove disk file
            if case let .image(filename, _, _) = entries[idx].payload {
                if inMemoryImages[filename] == nil, let diskData = imageData(for: entries[idx]) {
                    inMemoryImages[filename] = diskData
                }
                let diskURL = imagesDirectory.appendingPathComponent(filename)
                try? FileManager.default.removeItem(at: diskURL)
            }
            enforceLimit()
        }
        persistPins()
    }

    public func pruneExpiredPins(now: Date = Date()) {
        let currentBoot = bootTimeProvider()
        var changed = false

        for idx in entries.indices {
            if let pin = entries[idx].pin, pin.isExpired(now: now, currentBootTime: currentBoot) {
                entries[idx].pin = nil
                if case let .image(filename, _, _) = entries[idx].payload {
                    if inMemoryImages[filename] == nil, let diskData = imageData(for: entries[idx]) {
                        inMemoryImages[filename] = diskData
                    }
                    try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(filename))
                }
                changed = true
            }
        }

        if changed {
            enforceLimit()
            persistPins()
        }
    }

    public func updateMaxItems(_ newMax: Int) {
        maxUnpinnedItems = max(1, newMax)
        enforceLimit()
    }

    // MARK: - Private Helpers

    private func enforceLimit() {
        var unpinnedCount = 0
        var indicesToRemove: [Int] = []

        for (idx, entry) in entries.enumerated() {
            if entry.isPinned { continue }
            unpinnedCount += 1
            if unpinnedCount > maxUnpinnedItems {
                indicesToRemove.append(idx)
            }
        }

        for idx in indicesToRemove.reversed() {
            let removed = entries.remove(at: idx)
            cleanupImage(for: removed)
        }
    }

    private func cleanupImage(for entry: ClipboardEntry) {
        guard case let .image(filename, _, _) = entry.payload else { return }
        inMemoryImages.removeValue(forKey: filename)
        try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(filename))
    }

    private func saveImageToDisk(data: Data, filename: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: imagesDirectory.path) {
            try? fm.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        }
        let target = imagesDirectory.appendingPathComponent(filename)
        try? data.write(to: target, options: .atomic)
    }

    /// Persists pinned entries only (unpinned history stays strictly in memory per user preference).
    /// Permanent pins always survive reboots; 1-hour and until-reboot pins survive app restarts within
    /// the same boot and are automatically dropped once expired or after reboot.
    private func persistPins() {
        let pinned = entries.filter { $0.isPinned }
        let fm = FileManager.default
        if !fm.fileExists(atPath: storageDirectory.path) {
            try? fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(pinned) {
            try? data.write(to: pinsFileURL, options: .atomic)
        }
    }

    private func loadPersistedPins(now: Date = Date()) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pinsFileURL.path),
              let data = try? Data(contentsOf: pinsFileURL) else {
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([ClipboardEntry].self, from: data) else {
            return
        }

        let currentBoot = bootTimeProvider()
        var surviving: [ClipboardEntry] = []
        var activeFilenames: Set<String> = []

        for entry in decoded {
            guard let pin = entry.pin, !pin.isExpired(now: now, currentBootTime: currentBoot) else {
                cleanupImage(for: entry)
                continue
            }
            if case let .image(filename, _, _) = entry.payload {
                let diskURL = imagesDirectory.appendingPathComponent(filename)
                guard fm.fileExists(atPath: diskURL.path) else { continue }
                activeFilenames.insert(filename)
            }
            surviving.append(entry)
        }

        entries = surviving

        // Clean up any orphaned PNG files in images/
        if let files = try? fm.contentsOfDirectory(atPath: imagesDirectory.path) {
            for file in files where !activeFilenames.contains(file) {
                try? fm.removeItem(at: imagesDirectory.appendingPathComponent(file))
            }
        }

        if surviving.count != decoded.count {
            persistPins()
        }
    }
}
