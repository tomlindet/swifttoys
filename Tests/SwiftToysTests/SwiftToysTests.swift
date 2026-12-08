import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import HotKey
import XCTest
@testable import SwiftToysCore

final class SwiftToysTests: XCTestCase {

    // MARK: - Config Tests

    func testConfigDefaultsAndAZERTYKeyMapping() {
        let cfg = SwiftToysConfig.default.screenshot
        XCTAssertEqual(cfg.shortcut?.hotKey, .seven)
        XCTAssertEqual(cfg.shortcut?.modifierFlags, [.command, .shift])
        XCTAssertEqual(cfg.defaultColor, .red)
        XCTAssertEqual(cfg.fontName, "Arial")
        XCTAssertEqual(cfg.fontSize, 12.0)
        XCTAssertEqual(cfg.saveDirectory, "~/Downloads")

        // French AZERTY top-row character "è" maps to physical key .seven
        XCTAssertEqual(ShortcutConfig.parseKey("7"), .seven)
        XCTAssertEqual(ShortcutConfig.parseKey("è"), .seven)
        XCTAssertEqual(ShortcutConfig.parseKey("É"), .two)

        let frenchShortcut = ShortcutConfig(key: "è", modifiers: ["cmd", "maj"])
        XCTAssertEqual(frenchShortcut.hotKey, .seven)
        XCTAssertEqual(frenchShortcut.modifierFlags, [.command, .shift])
    }

    func testConfigRoundTripPartialDecodingAndLegacyMigration() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("swifttoys/config.json")
        let loadedDefault = SwiftToysConfig.loadOrCreate(at: configURL, legacyURL: nil)
        XCTAssertEqual(loadedDefault, .default)
        XCTAssertTrue(FileManager.default.fileExists(atPath: configURL.path))

        // Partial JSON should preserve defaults for omitted fields
        let partialJSON = """
        {
          "screenshot": {
            "fontSize": 18,
            "defaultColor": "blue"
          }
        }
        """
        try partialJSON.data(using: .utf8)!.write(to: configURL)
        let partial = SwiftToysConfig.loadOrCreate(at: configURL, legacyURL: nil)
        XCTAssertEqual(partial.screenshot.fontSize, 18)
        XCTAssertEqual(partial.screenshot.defaultColor, .blue)
        XCTAssertEqual(partial.screenshot.fontName, "Arial")
        XCTAssertEqual(partial.screenshot.shortcut, .default)

        // Legacy screenshot/config.json auto-migrates on first SwiftToys launch
        let legacyURL = tempDir.appendingPathComponent("legacy/config.json")
        let migratedURL = tempDir.appendingPathComponent("migrated/config.json")
        try FileManager.default.createDirectory(at: legacyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        {
          "fontName": "Menlo",
          "fontSize": 14
        }
        """.data(using: .utf8)!.write(to: legacyURL)

        let migrated = SwiftToysConfig.loadOrCreate(at: migratedURL, legacyURL: legacyURL)
        XCTAssertEqual(migrated.screenshot.fontName, "Menlo")
        XCTAssertEqual(migrated.screenshot.fontSize, 14)
        XCTAssertTrue(FileManager.default.fileExists(atPath: migratedURL.path))
    }

    func testHexColorParsing() {
        let red = NSColor.fromHex("#FF0000")
        XCTAssertNotNil(red)
        XCTAssertEqual(red!.redComponent, 1.0, accuracy: 0.01)
        XCTAssertEqual(red!.greenComponent, 0.0, accuracy: 0.01)
        XCTAssertEqual(red!.blueComponent, 0.0, accuracy: 0.01)

        XCTAssertNil(NSColor.fromHex("not-a-color"))
    }

    // MARK: - Selection Geometry Tests

    func testSelectionNormalizeMoveAndResize() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

        // Reverse drag normalizes properly
        let norm = SelectionGeometry.normalizedRect(
            from: CGPoint(x: 300, y: 250),
            to: CGPoint(x: 100, y: 50),
            clampedTo: bounds
        )
        XCTAssertEqual(norm, CGRect(x: 100, y: 50, width: 200, height: 200))

        // Move clamps inside screen bounds
        let moved = SelectionGeometry.movedRect(norm, delta: CGPoint(x: 900, y: -200), clampedTo: bounds)
        XCTAssertEqual(moved, CGRect(x: 800, y: 0, width: 200, height: 200))

        // Resize enforces minimum size
        let resized = SelectionGeometry.resizedRect(
            norm,
            handle: .topLeft,
            delta: CGPoint(x: 500, y: 500),
            clampedTo: bounds
        )
        XCTAssertEqual(resized.width, SelectionGeometry.minimumSelectionSize, accuracy: 0.01)
        XCTAssertEqual(resized.height, SelectionGeometry.minimumSelectionSize, accuracy: 0.01)
        XCTAssertEqual(resized.maxX, norm.maxX, accuracy: 0.01)
        XCTAssertEqual(resized.maxY, norm.maxY, accuracy: 0.01)
    }

    func testHandleHitTestingAndToolbarPlacement() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let rect = CGRect(x: 200, y: 200, width: 300, height: 200)

        XCTAssertEqual(SelectionGeometry.hitTestHandle(at: CGPoint(x: 200, y: 200), for: rect), .topLeft)
        XCTAssertEqual(SelectionGeometry.hitTestHandle(at: CGPoint(x: 500, y: 400), for: rect), .bottomRight)
        XCTAssertEqual(SelectionGeometry.hitTestHandle(at: CGPoint(x: 350, y: 200), for: rect), .top)
        XCTAssertNil(SelectionGeometry.hitTestHandle(at: CGPoint(x: 350, y: 300), for: rect))

        // Normal selection: toolbar sits below selection
        let toolbarSize = CGSize(width: 220, height: 38)
        let normalBar = SelectionGeometry.toolbarFrame(size: toolbarSize, for: rect, in: bounds)
        XCTAssertGreaterThan(normalBar.minY, rect.maxY)
        XCTAssertTrue(bounds.contains(normalBar))

        // Selection near bottom edge: toolbar flips above selection
        let bottomRect = CGRect(x: 200, y: 580, width: 300, height: 210)
        let flippedBar = SelectionGeometry.toolbarFrame(size: toolbarSize, for: bottomRect, in: bounds)
        XCTAssertLessThan(flippedBar.maxY, bottomRect.minY)
        XCTAssertTrue(bounds.contains(flippedBar))
    }

    // MARK: - Image Exporter & Retina Annotation Rendering Tests

    func testRetinaCropAndAnnotationExport() throws {
        // Create a 2x Retina synthetic screenshot: 400×300 pixels = 200×150 points
        // Left half blue, right half white (so we can verify crop & orientation!)
        let pixelW = 400
        let pixelH = 300
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not create test bitmap context")
            return
        }

        // White background
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        // Top-left quadrant (in CG unflipped coordinates, top is y = 150..300) filled blue
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 150, width: 200, height: 150))

        let sourceImage = try XCTUnwrap(ctx.makeImage())
        let displaySize = CGSize(width: 200, height: 150)

        // Select top-left 100×75 points (which should be entirely blue in Retina 200×150 pixels)
        let selection = CGRect(x: 0, y: 0, width: 100, height: 75)
        let annotations: [Annotation] = [
            .line(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 90, y: 10), color: .red, lineWidth: 4),
            .arrow(start: CGPoint(x: 10, y: 30), end: CGPoint(x: 80, y: 30), color: .green, lineWidth: 3),
            .pen(points: [CGPoint(x: 10, y: 50), CGPoint(x: 40, y: 55), CGPoint(x: 70, y: 50)], color: .black, lineWidth: 3),
            .text(rect: CGRect(x: 10, y: 56, width: 80, height: 18), content: "Hi", color: .red, fontName: "Arial", fontSize: 12)
        ]

        let exported = try ImageExporter.render(
            sourceImage: sourceImage,
            displayPointSize: displaySize,
            selectionRect: selection,
            annotations: annotations
        )

        // Verify Retina pixel dimensions (100×75 pts at 2x = 200×150 px)
        XCTAssertEqual(exported.width, 200)
        XCTAssertEqual(exported.height, 150)

        // Sample pixel at (50pt, 10pt) -> top of cropped image should hit the red line (R > 200, B < 50)
        // Sample pixel at (95pt, 70pt) -> bottom-right of cropped image should hit blue background (B > 200)
        let rep = NSBitmapImageRep(cgImage: exported)
        let lineColor = try XCTUnwrap(rep.colorAt(x: 100, y: 20)) // (50pt * 2, 10pt * 2)
        XCTAssertGreaterThan(lineColor.redComponent, 0.8)
        XCTAssertLessThan(lineColor.blueComponent, 0.2)

        let bgColor = try XCTUnwrap(rep.colorAt(x: 190, y: 140))
        XCTAssertGreaterThan(bgColor.blueComponent, 0.8)
        XCTAssertLessThan(bgColor.redComponent, 0.2)

        // Verify saving to disk produces a valid PNG and avoids overwriting collisions
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var testConfig = ScreenshotConfig.default
        testConfig.saveDirectory = tempDir.path

        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let url1 = try ImageExporter.saveToDisk(cgImage: exported, config: testConfig, date: fixedDate)
        let url2 = try ImageExporter.saveToDisk(cgImage: exported, config: testConfig, date: fixedDate)

        XCTAssertNotEqual(url1, url2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url2.path))
        XCTAssertTrue(url2.lastPathComponent.hasSuffix("-1.png"))
    }

    // MARK: - Dynamic Text Fitting Tests

    func testDynamicTextFittingScalesAndWraps() {
        let sample = "Hello world test"

        // Large box -> font scales well above default 12pt
        let largeBox = CGSize(width: 400, height: 140)
        let largeFont = TextLayout.fitFontSize(for: sample, in: largeBox, fontName: "Arial")
        XCTAssertGreaterThan(largeFont, 30.0)
        let largeMeasured = TextLayout.measureSize(for: sample, fontName: "Arial", fontSize: largeFont, maxWidth: largeBox.width)
        XCTAssertLessThanOrEqual(largeMeasured.height, largeBox.height + 1.0)
        XCTAssertLessThanOrEqual(largeMeasured.width, largeBox.width + 2.5)

        // Small box -> font shrinks to fit cleanly inside
        let smallBox = CGSize(width: 90, height: 34)
        let smallFont = TextLayout.fitFontSize(for: sample, in: smallBox, fontName: "Arial")
        XCTAssertLessThan(smallFont, largeFont)
        XCTAssertGreaterThanOrEqual(smallFont, TextLayout.minFontSize)
        let smallMeasured = TextLayout.measureSize(for: sample, fontName: "Arial", fontSize: smallFont, maxWidth: smallBox.width)
        XCTAssertLessThanOrEqual(smallMeasured.height, smallBox.height + 1.0)

        // Narrow tall box -> wraps across multiple lines without overflowing height
        let narrowTallBox = CGSize(width: 75, height: 120)
        let narrowFont = TextLayout.fitFontSize(for: sample, in: narrowTallBox, fontName: "Arial")
        let narrowMeasured = TextLayout.measureSize(for: sample, fontName: "Arial", fontSize: narrowFont, maxWidth: narrowTallBox.width)
        XCTAssertLessThanOrEqual(narrowMeasured.height, narrowTallBox.height + 1.0)
        // Multiple lines should be taller than a single line at narrowFont
        let singleLine = TextLayout.measureSize(for: "Hello", fontName: "Arial", fontSize: narrowFont, maxWidth: 500)
        XCTAssertGreaterThan(narrowMeasured.height, singleLine.height * 1.5)
    }

    // MARK: - Shift Snap, Rectangle, Pixelate & Vision OCR Tests

    func testShiftAngleSnappingAndSquareDragRect() {
        let start = CGPoint(x: 100, y: 100)

        // Nearly horizontal (~5°) snaps to exact 0°
        let horiz = AnnotationGeometry.snappedEndPoint(from: start, to: CGPoint(x: 200, y: 108))
        XCTAssertEqual(horiz.y, 100, accuracy: 0.01)
        XCTAssertGreaterThan(horiz.x, 195)

        // Nearly 45° snaps to exact 45° (dx == dy)
        let diag = AnnotationGeometry.snappedEndPoint(from: start, to: CGPoint(x: 195, y: 205))
        XCTAssertEqual(diag.x - start.x, diag.y - start.y, accuracy: 0.01)

        // Square drag rect produces width == height
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 500)
        let square = AnnotationGeometry.dragRect(from: start, to: CGPoint(x: 240, y: 160), square: true, clampedTo: bounds)
        XCTAssertEqual(square.width, square.height, accuracy: 0.01)
        XCTAssertEqual(square.width, 60, accuracy: 0.01)
    }

    func testPixelateAndRectangleRendering() throws {
        // Checkerboard pattern (alternating black/white 2px stripes) so pixelation visibly averages it to grey
        let pixelW = 200
        let pixelH = 200
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for y in stride(from: 0, to: pixelH, by: 2) {
            for x in stride(from: 0, to: pixelW, by: 2) {
                let isWhite = ((x / 2) + (y / 2)) % 2 == 0
                let v: CGFloat = isWhite ? 1.0 : 0.0
                ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1.0))
                ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
        }

        let source = try XCTUnwrap(ctx.makeImage())
        let displaySize = CGSize(width: 100, height: 100)
        let selection = CGRect(x: 0, y: 0, width: 100, height: 100)

        let annotations: [Annotation] = [
            .pixelate(rect: CGRect(x: 10, y: 10, width: 40, height: 40), blockSize: 12),
            .rectangle(rect: CGRect(x: 60, y: 10, width: 30, height: 30), color: .red, lineWidth: 4)
        ]

        let rendered = try ImageExporter.render(
            sourceImage: source,
            displayPointSize: displaySize,
            selectionRect: selection,
            annotations: annotations
        )
        let rep = NSBitmapImageRep(cgImage: rendered)

        // Inside pixelate region (30pt, 30pt -> 60px, 60px), checkerboard should be blurred/averaged away from pure 0 or 1
        let blurredPixel = try XCTUnwrap(rep.colorAt(x: 60, y: 60))
        XCTAssertGreaterThan(blurredPixel.redComponent, 0.15)
        XCTAssertLessThan(blurredPixel.redComponent, 0.85)

        // On top edge of red rectangle (75pt, 10pt -> 150px, 20px), pixel should be red
        let rectEdge = try XCTUnwrap(rep.colorAt(x: 150, y: 20))
        XCTAssertGreaterThan(rectEdge.redComponent, 0.8)
        XCTAssertLessThan(rectEdge.blueComponent, 0.2)
    }

    func testVisionOCRExtractsRenderedText() async throws {
        // Render crisp black text on white background and run Apple Vision OCR on it
        let width = 480
        let height = 140
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw(
            .text(rect: CGRect(x: 24, y: 40, width: 430, height: 60), content: "HELLO SHOTTR 42", color: .black, fontName: "Arial", fontSize: 36),
            in: ctx
        )

        let image = try XCTUnwrap(ctx.makeImage())
        let recognized = try await TextRecognizer.recognizeText(in: image)
        XCTAssertTrue(recognized.uppercased().contains("HELLO"), "Expected OCR to contain HELLO, got: \(recognized)")
        XCTAssertTrue(recognized.contains("42"), "Expected OCR to contain 42, got: \(recognized)")
    }

    // MARK: - Clipboard Manager Tests

    func testClipboardStoreLimitDedupeAndBump() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ClipboardStore(maxUnpinnedItems: 3, storageDirectory: tempDir, bootTimeProvider: { 1000 })
        let a = store.recordText("first")!
        let b = store.recordText("second")!
        let c = store.recordText("third")!
        store.setPin(.permanent, for: a.id)

        // Adding 2 more unpinned items should evict "second" (oldest unpinned) while keeping pinned "first"
        _ = store.recordText("fourth")
        _ = store.recordText("fifth")

        let history = store.historyEntries()
        XCTAssertEqual(history.count, 4) // 3 unpinned + 1 permanent pin
        XCTAssertTrue(history.contains(where: { $0.id == a.id }))
        XCTAssertFalse(history.contains(where: { $0.id == b.id }))
        XCTAssertTrue(history.contains(where: { $0.id == c.id }))

        // Deduplicating an existing text bumps it to top instead of duplicating
        store.recordText("third")
        XCTAssertEqual(store.historyEntries().first?.id, c.id)
        XCTAssertEqual(store.historyEntries().count, 4)

        // Filter search works case-insensitively
        XCTAssertEqual(store.historyEntries(matching: "FIF").count, 1)
        XCTAssertEqual(store.pinnedEntries().count, 1)
        XCTAssertEqual(store.pinnedEntries().first?.id, a.id)
    }

    func testClipboardPinPersistenceAndExpiry() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date()
        let boot1: TimeInterval = 1_700_000_000
        let store1 = ClipboardStore(maxUnpinnedItems: 50, storageDirectory: tempDir, bootTimeProvider: { boot1 })

        let perm = store1.recordText("permanent-note")!
        let hour = store1.recordText("temp-1h")!
        let reboot = store1.recordText("temp-reboot")!
        _ = store1.recordText("unpinned-ephemeral")!

        store1.setPin(.permanent, for: perm.id)
        store1.setPin(.oneHour(expiresAt: now.addingTimeInterval(3600)), for: hour.id)
        store1.setPin(.untilReboot(bootTime: boot1), for: reboot.id)

        // Relaunch within SAME boot: unpinned is gone, all 3 pins survive
        let sameBootStore = ClipboardStore(maxUnpinnedItems: 50, storageDirectory: tempDir, bootTimeProvider: { boot1 })
        XCTAssertEqual(sameBootStore.entries.count, 3)

        // Advance time > 1 hour within same boot: 1-hour pin expires, permanent & reboot stay pinned
        let afterTwoHours = now.addingTimeInterval(7200)
        XCTAssertEqual(sameBootStore.pinnedEntries(now: afterTwoHours).count, 2)
        XCTAssertFalse(sameBootStore.pinnedEntries(now: afterTwoHours).contains(where: { $0.id == hour.id }))

        // Simulate reboot (new bootTime): ONLY permanent pin survives
        let afterRebootStore = ClipboardStore(maxUnpinnedItems: 50, storageDirectory: tempDir, bootTimeProvider: { boot1 + 900 })
        XCTAssertEqual(afterRebootStore.pinnedEntries().map(\.id), [perm.id])
    }

    func testClipboardTrimmingAndHexDetection() {
        let sample = "   hello world \n\t "
        XCTAssertEqual(ClipboardTextFormatter.textForPaste(sample, trimByDefault: true, forceRaw: false), "hello world")
        XCTAssertEqual(ClipboardTextFormatter.textForPaste(sample, trimByDefault: true, forceRaw: true), sample)
        XCTAssertEqual(ClipboardTextFormatter.textForPaste(sample, trimByDefault: false, forceRaw: false), sample)

        XCTAssertNotNil(HexColorDetector.detectColor(in: "#2563EB"))
        XCTAssertNotNil(HexColorDetector.detectColor(in: "  #f0a  "))
        XCTAssertNil(HexColorDetector.detectColor(in: "hello #2563EB"))
        XCTAssertNil(HexColorDetector.detectColor(in: "#ZZZZZZ"))
    }

    // MARK: - Color Picker Tests

    func testPickedColorFormattingAndSRGBSampling() throws {
        let brandBlue = PickedColor(r: 37, g: 99, b: 235)
        XCTAssertEqual(brandBlue.hexString(uppercase: true, includeHash: true), "#2563EB")
        XCTAssertEqual(brandBlue.hexString(uppercase: false, includeHash: false), "2563eb")
        XCTAssertEqual(brandBlue.rgbString, "rgb(37, 99, 235)")
        XCTAssertEqual(brandBlue.hslString, "hsl(221, 83%, 53%)")

        let pureRed = PickedColor(r: 255, g: 0, b: 0)
        XCTAssertEqual(pureRed.hslString, "hsl(0, 100%, 50%)")

        let neutralGrey = PickedColor(r: 128, g: 128, b: 128)
        XCTAssertEqual(neutralGrey.hslComponents.s, 0)

        // Render a 2x sRGB image with brandBlue on top half (CG y=20..40) and pureRed on bottom half (CG y=0..20)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: 40,
            height: 40,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(pureRed.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        ctx.setFillColor(brandBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 20, width: 40, height: 20))

        let img = try XCTUnwrap(ctx.makeImage())
        let buffer = try XCTUnwrap(SRGBPixelBuffer(cgImage: img))
        // In flipped display coordinates (0..20pt), y=5 is top half (blue), y=15 is bottom half (red)
        let topSample = buffer.colorAt(viewPoint: CGPoint(x: 10, y: 5), displayPointSize: CGSize(width: 20, height: 20))
        let bottomSample = buffer.colorAt(viewPoint: CGPoint(x: 10, y: 15), displayPointSize: CGSize(width: 20, height: 20))
        XCTAssertEqual(topSample, brandBlue)
        XCTAssertEqual(bottomSample, pureRed)
    }

    // MARK: - Secrets Vault, Touch ID Gate & Window Manager Tests

    func testShortcutEmptyModifiersAndArrowDefaults() {
        let f11 = ShortcutConfig(key: "f11", modifiers: [])
        XCTAssertEqual(f11.hotKey, .f11)
        XCTAssertEqual(f11.modifierFlags, [])
        XCTAssertEqual(f11.displayString, "F11")

        let leftSnap = ShortcutConfig(key: "left", modifiers: ["option", "command"])
        XCTAssertEqual(leftSnap.hotKey, .leftArrow)
        XCTAssertEqual(leftSnap.modifierFlags, [.option, .command])
        XCTAssertEqual(leftSnap.displayString, "⌥⌘←")

        let secretsCfg = SwiftToysConfig.default.secrets
        XCTAssertEqual(secretsCfg.touchIdGraceSeconds, 30)
        XCTAssertTrue(secretsCfg.entries.isEmpty)

        let wmCfg = SwiftToysConfig.default.windowManager
        XCTAssertTrue(wmCfg.enabled)
        XCTAssertTrue(wmCfg.cycleFractions)
        XCTAssertEqual(wmCfg.bindings.map(\.shortcut.displayString), ["⌥⌘←", "⌥⌘→", "⌥⌘↑", "⌥⌘F", "⌃⌥⌘→", "⌃⌥⌘←"])
        XCTAssertEqual(wmCfg.bindings.map(\.action), [.leftHalf, .rightHalf, .maximize, .maximize, .nextDisplay, .previousDisplay])

        XCTAssertEqual(SwiftToysConfig.default.clipboard.shortcut?.displayString, "⌥⌘V")
        XCTAssertEqual(SwiftToysConfig.default.colorPicker.shortcut?.displayString, "⌥⌘C")
        let ocrCfg = SwiftToysConfig.default.textExtractor
        XCTAssertEqual(ocrCfg.shortcut?.displayString, "⌥⌘T")
        XCTAssertEqual(SwiftToysConfig.default.awake.defaultDurationMinutes, 60)
        XCTAssertNil(SwiftToysConfig.default.awake.shortcut)
    }

    func testSecretsVaultEncryptionAADTamperAndPermissions() throws {
        struct InMemoryKeyProvider: VaultKeyProvider {
            let key: SymmetricKey
            func loadOrCreateKey() throws -> SymmetricKey { key }
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vaultURL = tempDir.appendingPathComponent("secrets.vault")
        let keyProvider = InMemoryKeyProvider(key: SymmetricKey(size: .bits256))
        let vault = SecretsVault(vaultURL: vaultURL, keyProvider: keyProvider)

        XCTAssertFalse(vault.hasSecret(for: "pw-1"))

        let secret1 = "S3cr3t!Pass#1-éà"
        let secret2 = "Another$Secret99"
        try vault.setSecret(secret1, for: "pw-1")
        try vault.setSecret(secret2, for: "pw-2")

        XCTAssertTrue(vault.hasSecret(for: "pw-1"))
        XCTAssertTrue(vault.hasSecret(for: "pw-2"))

        // Plaintext must never appear on disk, and file permissions must be 0600
        let rawOnDisk = try String(contentsOf: vaultURL, encoding: .utf8)
        XCTAssertFalse(rawOnDisk.contains(secret1))
        XCTAssertFalse(rawOnDisk.contains(secret2))
        let attrs = try FileManager.default.attributesOfItem(atPath: vaultURL.path)
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(posix, 0o600)

        // Decryption round-trip
        let decrypted1 = try vault.withDecryptedSecret(for: "pw-1") { data in
            String(data: data, encoding: .utf8)
        }
        XCTAssertEqual(decrypted1, secret1)

        // Swapping ciphertext between entry IDs must fail AAD verification
        let rawJSON = try Data(contentsOf: vaultURL)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: rawJSON) as? [String: Any])
        var entries = try XCTUnwrap(obj["entries"] as? [String: String])
        entries["pw-2"] = entries["pw-1"]
        obj["entries"] = entries
        try JSONSerialization.data(withJSONObject: obj).write(to: vaultURL)

        XCTAssertThrowsError(try vault.withDecryptedSecret(for: "pw-2") { _ in }) { error in
            XCTAssertEqual(error as? SecretsVaultError, .corruptedVault)
        }

        // Remove entry
        try vault.removeSecret(for: "pw-1")
        XCTAssertFalse(vault.hasSecret(for: "pw-1"))

        // Memory wipe clears buffer
        var sensitive = Data("top-secret".utf8)
        SecretMemory.wipe(&sensitive)
        XCTAssertTrue(sensitive.isEmpty)
    }

    @MainActor
    func testTouchIDGateGraceWindowAndInvalidation() async {
        final class MockAuthBackend: BiometricAuthBackend, @unchecked Sendable {
            var evaluateCount = 0
            var nextResult: Result<Void, Error> = .success(())
            func evaluate(reason: String, allowPasswordFallback: Bool) async -> Result<Void, Error> {
                evaluateCount += 1
                return nextResult
            }
        }

        let backend = MockAuthBackend()
        var currentTime = Date(timeIntervalSince1970: 1_700_000_000)
        let gate = TouchIDGate(backend: backend, nowProvider: { currentTime }, observeScreenLock: false)

        // First trigger prompts Touch ID
        let r1 = await gate.authenticate(reason: "paste", graceSeconds: 30, allowPasswordFallback: true)
        if case .failure = r1 { XCTFail("Expected success") }
        XCTAssertEqual(backend.evaluateCount, 1)

        // 10s later -> within 30s grace window -> no new prompt
        currentTime.addTimeInterval(10)
        let r2 = await gate.authenticate(reason: "paste", graceSeconds: 30, allowPasswordFallback: true)
        if case .failure = r2 { XCTFail("Expected success") }
        XCTAssertEqual(backend.evaluateCount, 1)

        // 25s more (total 35s) -> grace expired -> prompts again
        currentTime.addTimeInterval(25)
        let r3 = await gate.authenticate(reason: "paste", graceSeconds: 30, allowPasswordFallback: true)
        if case .failure = r3 { XCTFail("Expected success") }
        XCTAssertEqual(backend.evaluateCount, 2)

        // Screen lock invalidation -> prompts immediately even 1s later
        gate.invalidateGraceWindow()
        currentTime.addTimeInterval(1)
        let r4 = await gate.authenticate(reason: "paste", graceSeconds: 30, allowPasswordFallback: true)
        if case .failure = r4 { XCTFail("Expected success") }
        XCTAssertEqual(backend.evaluateCount, 3)

        // graceSeconds == 0 always prompts
        let r5 = await gate.authenticate(reason: "paste", graceSeconds: 0, allowPasswordFallback: true)
        if case .failure = r5 { XCTFail("Expected success") }
        XCTAssertEqual(backend.evaluateCount, 4)
    }

    func testWindowLayoutMultiMonitorAndSnapping() {
        // Primary display 1440×900 (menu bar 25pt top, dock 60pt bottom -> visibleFrame AppKit y=60, h=815)
        let primaryHeight: CGFloat = 900
        let primaryFrameAX = WindowLayout.appKitToAX(CGRect(x: 0, y: 0, width: 1440, height: 900), primaryScreenHeight: primaryHeight)
        let primaryVisibleAX = WindowLayout.appKitToAX(CGRect(x: 0, y: 60, width: 1440, height: 815), primaryScreenHeight: primaryHeight)
        XCTAssertEqual(primaryFrameAX, CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(primaryVisibleAX, CGRect(x: 0, y: 25, width: 1440, height: 815))

        // Secondary display to the right (1921 odd width to verify exact pixel split)
        let secondaryFrameAX = WindowLayout.appKitToAX(CGRect(x: 1440, y: -180, width: 1921, height: 1080), primaryScreenHeight: primaryHeight)
        let secondaryVisibleAX = WindowLayout.appKitToAX(CGRect(x: 1440, y: -180, width: 1921, height: 1055), primaryScreenHeight: primaryHeight)
        XCTAssertEqual(secondaryVisibleAX, CGRect(x: 1440, y: 25, width: 1921, height: 1055))

        let screens = [
            ScreenBoundsAX(frame: primaryFrameAX, visibleFrame: primaryVisibleAX),
            ScreenBoundsAX(frame: secondaryFrameAX, visibleFrame: secondaryVisibleAX)
        ]

        // Window mostly on secondary display picks secondary display
        let windowOnSecondary = CGRect(x: 1600, y: 100, width: 800, height: 600)
        let picked = WindowLayout.screenContaining(windowFrame: windowOnSecondary, screens: screens)
        XCTAssertEqual(picked?.visibleFrame, secondaryVisibleAX)

        let left = WindowLayout.targetFrame(for: .leftHalf, in: secondaryVisibleAX, currentWindowFrame: windowOnSecondary)
        let right = WindowLayout.targetFrame(for: .rightHalf, in: secondaryVisibleAX, currentWindowFrame: windowOnSecondary)
        let maxRect = WindowLayout.targetFrame(for: .maximize, in: secondaryVisibleAX, currentWindowFrame: windowOnSecondary)

        XCTAssertEqual(left.minX, 1440)
        XCTAssertEqual(left.maxX, right.minX)
        XCTAssertEqual(left.width + right.width, secondaryVisibleAX.width)
        XCTAssertEqual(left.height, secondaryVisibleAX.height)
        XCTAssertEqual(right.height, secondaryVisibleAX.height)
        XCTAssertEqual(maxRect, secondaryVisibleAX)
    }

    func testWindowSnapRepeatCyclingAndDisplayThrow() {
        let screen1 = ScreenBoundsAX(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 815)
        )
        let screen2 = ScreenBoundsAX(
            frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 1440, y: 25, width: 1920, height: 1055)
        )

        // Repeat-press leftHalf cycles 50% (720) -> 66% (960) -> 33% (480) -> 50% (720)
        let initial = CGRect(x: 100, y: 100, width: 500, height: 400)
        let l50 = WindowLayout.targetFrame(for: .leftHalf, in: screen1.visibleFrame, currentWindowFrame: initial, cycleFractions: true)
        XCTAssertEqual(l50, CGRect(x: 0, y: 25, width: 720, height: 815))

        let l66 = WindowLayout.targetFrame(for: .leftHalf, in: screen1.visibleFrame, currentWindowFrame: l50, cycleFractions: true)
        XCTAssertEqual(l66, CGRect(x: 0, y: 25, width: 960, height: 815))

        let l33 = WindowLayout.targetFrame(for: .leftHalf, in: screen1.visibleFrame, currentWindowFrame: l66, cycleFractions: true)
        XCTAssertEqual(l33, CGRect(x: 0, y: 25, width: 480, height: 815))

        let lWrap = WindowLayout.targetFrame(for: .leftHalf, in: screen1.visibleFrame, currentWindowFrame: l33, cycleFractions: true)
        XCTAssertEqual(lWrap, l50)

        // Repeat-press rightHalf stays flush with right edge across 50% -> 66% -> 33%
        let r50 = WindowLayout.targetFrame(for: .rightHalf, in: screen1.visibleFrame, currentWindowFrame: initial, cycleFractions: true)
        let r66 = WindowLayout.targetFrame(for: .rightHalf, in: screen1.visibleFrame, currentWindowFrame: r50, cycleFractions: true)
        let r33 = WindowLayout.targetFrame(for: .rightHalf, in: screen1.visibleFrame, currentWindowFrame: r66, cycleFractions: true)
        XCTAssertEqual(r50.maxX, screen1.visibleFrame.maxX)
        XCTAssertEqual(r66.maxX, screen1.visibleFrame.maxX)
        XCTAssertEqual(r33.maxX, screen1.visibleFrame.maxX)
        XCTAssertEqual(r50.width, 720)
        XCTAssertEqual(r66.width, 960)
        XCTAssertEqual(r33.width, 480)

        // Throwing a left-66% snapped window to display 2 preserves left-66% proportion on display 2
        let screens = [screen2, screen1] // intentionally unsorted to test left-to-right ordering
        let movedSnap = WindowLayout.frameForDisplayMove(currentWindowFrame: l66, screens: screens, direction: 1)
        XCTAssertEqual(movedSnap, CGRect(x: 1440, y: 25, width: 1280, height: 1055))

        // Throwing a maximized window from display 2 back to display 1 keeps it maximized
        let movedMax = WindowLayout.frameForDisplayMove(currentWindowFrame: screen2.visibleFrame, screens: screens, direction: -1)
        XCTAssertEqual(movedMax, screen1.visibleFrame)

        // Single display returns nil
        XCTAssertNil(WindowLayout.frameForDisplayMove(currentWindowFrame: l50, screens: [screen1], direction: 1))
    }

    func testTextExtractorToastSummary() {
        let empty = TextExtractorSummary.toastMessage(for: "   \n ")
        XCTAssertEqual(empty.message, "No text detected")

        let single = TextExtractorSummary.toastMessage(for: "Hello World")
        XCTAssertEqual(single.message, "Copied 11 chars")

        let multi = TextExtractorSummary.toastMessage(for: "Line one\nLine two")
        XCTAssertEqual(multi.message, "Copied 2 lines (17 chars)")

        let queued = TextExtractorSummary.toastMessage(for: "Hello", remainingQueued: 2)
        XCTAssertEqual(queued.message, "Copied 5 chars · 2 queued…")

        XCTAssertEqual(TextExtractorSummary.inProgressMessage(activeCount: 1), "Extracting text…")
        XCTAssertEqual(TextExtractorSummary.inProgressMessage(activeCount: 3), "Extracting text (3 queued)…")
    }

    @MainActor
    func testTextExtractionQueueFIFOAndActiveCounts() async throws {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())

        actor Counter {
            var next = 0
            func take() -> Int {
                next += 1
                return next
            }
        }
        let counter = Counter()

        var observedCounts: [Int] = []
        var completedTexts: [String] = []
        let expectation = XCTestExpectation(description: "Both queued extractions complete")
        expectation.expectedFulfillmentCount = 2

        let queue = TextExtractionQueue { _ in
            let id = await counter.take()
            try? await Task.sleep(nanoseconds: 25_000_000)
            return "result-\(id)"
        }
        queue.onActiveCountChanged = { count in
            observedCounts.append(count)
        }
        queue.onJobCompleted = { result, _ in
            if case .success(let text) = result {
                completedTexts.append(text)
            }
            expectation.fulfill()
        }

        queue.enqueue(img)
        queue.enqueue(img)
        XCTAssertEqual(queue.activeCount, 2)

        await fulfillment(of: [expectation], timeout: 2.0)
        XCTAssertEqual(queue.activeCount, 0)
        XCTAssertEqual(completedTexts, ["result-1", "result-2"])
        XCTAssertEqual(observedCounts, [1, 2, 1, 0])
    }

    func testTitleBarCandidatePointsAvoidTrafficLights() {
        let frame = CGRect(x: 100, y: 50, width: 800, height: 600)
        let points = WindowLayout.titleBarCandidatePoints(for: frame)
        XCTAssertFalse(points.isEmpty)
        for pt in points {
            XCTAssertGreaterThanOrEqual(pt.x, frame.minX + 86)
            XCTAssertLessThanOrEqual(pt.x, frame.maxX - 24)
            XCTAssertEqual(pt.y, frame.minY + 13)
        }
    }

    @MainActor
    func testAwakeToolLifecycleAndExpiry() {
        final class MockPowerBackend: PowerAssertionBackend {
            var acquireCount = 0
            var releaseCount = 0
            var isHolding = false
            func acquire(keepDisplayAwake: Bool, reason: String) -> Bool {
                acquireCount += 1
                isHolding = true
                return true
            }
            func release() {
                if isHolding {
                    releaseCount += 1
                    isHolding = false
                }
            }
        }

        let backend = MockPowerBackend()
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let awake = AwakeTool(config: AwakeConfig(defaultDurationMinutes: 60), backend: backend, nowProvider: { now })

        XCTAssertFalse(awake.isActive)
        XCTAssertEqual(awake.mode, .off)

        awake.activateIndefinitely()
        XCTAssertTrue(awake.isActive)
        XCTAssertEqual(awake.mode, .indefinite)
        XCTAssertEqual(awake.mode.statusSummary(now: now), "Indefinitely")
        XCTAssertEqual(backend.acquireCount, 1)

        awake.activate(forMinutes: 90)
        XCTAssertEqual(awake.mode.statusSummary(now: now), "1h 30m left")
        now.addTimeInterval(45 * 60)
        XCTAssertEqual(awake.mode.statusSummary(now: now), "45m left")

        // Past expiry -> checkExpiration releases assertion cleanly
        now.addTimeInterval(46 * 60)
        awake.checkExpiration()
        XCTAssertFalse(awake.isActive)
        XCTAssertEqual(awake.mode, .off)
        XCTAssertFalse(backend.isHolding)

        // toggleDefault activates for defaultDurationMinutes (60) then turns off
        awake.toggleDefault()
        XCTAssertTrue(awake.isActive)
        XCTAssertEqual(awake.mode.statusSummary(now: now), "1h left")
        awake.toggleDefault()
        XCTAssertFalse(awake.isActive)
    }

    func testClipboardWindowLayoutCenteringAndSavedOriginPersistence() {
        let primaryVisible = NSRect(x: 0, y: 50, width: 1440, height: 825)
        let secondaryVisible = NSRect(x: 1440, y: 0, width: 1920, height: 1055)
        let winSize = NSSize(width: 456, height: 500)
        let pad: CGFloat = 24

        // Default frame is horizontally centered on the active screen
        let centered = ClipboardWindowLayout.defaultFrame(
            windowSize: winSize,
            visibleFrame: primaryVisible,
            padding: pad
        )
        XCTAssertEqual(centered.midX, primaryVisible.midX, accuracy: 1.0)
        XCTAssertGreaterThanOrEqual(centered.minY + pad, primaryVisible.minY + 10)
        XCTAssertLessThanOrEqual(centered.maxY - pad, primaryVisible.maxY - 10)

        // Saved dragged origin on a connected display is restored cleanly
        let draggedOrigin = NSPoint(x: 1800, y: 300)
        let restored = ClipboardWindowLayout.resolvedFrame(
            windowSize: winSize,
            savedOrigin: draggedOrigin,
            screenVisibleFrames: [primaryVisible, secondaryVisible],
            activeVisibleFrame: primaryVisible,
            padding: pad
        )
        XCTAssertEqual(restored.origin, draggedOrigin)

        // Saved origin on a disconnected monitor falls back to Spotlight-centered default on active display
        let disconnectedOrigin = NSPoint(x: 4200, y: 400)
        let fallback = ClipboardWindowLayout.resolvedFrame(
            windowSize: winSize,
            savedOrigin: disconnectedOrigin,
            screenVisibleFrames: [primaryVisible],
            activeVisibleFrame: primaryVisible,
            padding: pad
        )
        XCTAssertEqual(fallback, centered)

        // Persistence round-trip via isolated UserDefaults suite
        let suiteName = "SwiftToysTests.ClipboardLayout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertNil(ClipboardWindowLayout.loadSavedOrigin(defaults: defaults))
        ClipboardWindowLayout.saveOrigin(NSPoint(x: 412.4, y: 277.6), defaults: defaults)
        XCTAssertEqual(ClipboardWindowLayout.loadSavedOrigin(defaults: defaults), NSPoint(x: 412, y: 278))
        ClipboardWindowLayout.clearSavedOrigin(defaults: defaults)
        XCTAssertNil(ClipboardWindowLayout.loadSavedOrigin(defaults: defaults))
    }

    func testNullableShortcutsInvalidKeysAndDynamicWindowSnapMenuTitles() throws {
        // Empty or unknown keys never silently fall back to .seven
        let invalidShortcut = ShortcutConfig(key: "", modifiers: ["command"])
        XCTAssertNil(invalidShortcut.hotKey)
        XCTAssertNil(invalidShortcut.validDisplayString)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let configURL = tempDir.appendingPathComponent("config.json")

        // Explicit null disables shortcuts, while omitted shortcut keeps defaults
        let json = """
        {
          "screenshot": { "shortcut": null },
          "clipboard": { "shortcut": null },
          "colorPicker": { "uppercaseHex": false },
          "textExtractor": { "shortcut": null },
          "awake": { "shortcut": { "key": "a", "modifiers": ["option", "command"] } }
        }
        """
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try json.data(using: .utf8)!.write(to: configURL)

        let decoded = SwiftToysConfig.loadOrCreate(at: configURL, legacyURL: nil)
        XCTAssertNil(decoded.screenshot.shortcut)
        XCTAssertNil(decoded.clipboard.shortcut)
        XCTAssertEqual(decoded.colorPicker.shortcut, ColorPickerConfig.default.shortcut)
        XCTAssertNil(decoded.textExtractor.shortcut)
        XCTAssertEqual(decoded.awake.shortcut?.displayString, "⌥⌘A")

        // Saving and reloading must preserve explicit null shortcuts (never revert to defaults)
        try SwiftToysConfig.save(decoded, to: configURL)
        let reloaded = SwiftToysConfig.loadOrCreate(at: configURL, legacyURL: nil)
        XCTAssertNil(reloaded.screenshot.shortcut)
        XCTAssertNil(reloaded.clipboard.shortcut)
        XCTAssertEqual(reloaded.colorPicker.shortcut, ColorPickerConfig.default.shortcut)
        XCTAssertNil(reloaded.textExtractor.shortcut)
        XCTAssertEqual(reloaded.awake.shortcut?.displayString, "⌥⌘A")

        // Dynamic Window Snap menu titles reflect configured bindings & enabled flag
        let defaultWM = WindowManagerConfig.default
        XCTAssertEqual(defaultWM.menuTitle(base: "Left Half / Cycle", for: [.leftHalf]), "Left Half / Cycle (⌥⌘←)")
        XCTAssertEqual(defaultWM.menuTitle(base: "Maximize", for: [.maximize]), "Maximize (⌥⌘↑ / ⌥⌘F)")

        let customWM = WindowManagerConfig(
            enabled: true,
            cycleFractions: true,
            bindings: [
                WindowBindingConfig(action: .leftHalf, shortcut: ShortcutConfig(key: "h", modifiers: ["control", "command"])),
                WindowBindingConfig(action: .nextDesktop, shortcut: ShortcutConfig(key: "right", modifiers: ["control", "shift"]))
            ]
        )
        XCTAssertEqual(customWM.menuTitle(base: "Left Half / Cycle", for: [.leftHalf]), "Left Half / Cycle (⌃⌘H)")
        XCTAssertEqual(customWM.menuTitle(base: "Right Half / Cycle", for: [.rightHalf]), "Right Half / Cycle")
        XCTAssertEqual(customWM.menuTitle(base: "Next Display / Desktop", for: [.nextDisplay, .nextDesktop]), "Next Display / Desktop (⌃⇧→)")

        let disabledWM = WindowManagerConfig(enabled: false, cycleFractions: true, bindings: defaultWM.bindings)
        XCTAssertEqual(disabledWM.menuTitle(base: "Maximize", for: [.maximize]), "Maximize")
    }
}
