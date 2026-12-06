import AppKit
import CoreGraphics
import Foundation
import HotKey
import XCTest
@testable import PowerToysCore

final class PowerToysTests: XCTestCase {

    // MARK: - Config Tests

    func testConfigDefaultsAndAZERTYKeyMapping() {
        let cfg = PowerToysConfig.default.screenshot
        XCTAssertEqual(cfg.shortcut.hotKey, .seven)
        XCTAssertEqual(cfg.shortcut.modifierFlags, [.command, .shift])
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

        let configURL = tempDir.appendingPathComponent("powertoys/config.json")
        let loadedDefault = PowerToysConfig.loadOrCreate(at: configURL, legacyURL: nil)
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
        let partial = PowerToysConfig.loadOrCreate(at: configURL, legacyURL: nil)
        XCTAssertEqual(partial.screenshot.fontSize, 18)
        XCTAssertEqual(partial.screenshot.defaultColor, .blue)
        XCTAssertEqual(partial.screenshot.fontName, "Arial")
        XCTAssertEqual(partial.screenshot.shortcut, .default)

        // Legacy screenshot/config.json auto-migrates on first PowerToys launch
        let legacyURL = tempDir.appendingPathComponent("legacy/config.json")
        let migratedURL = tempDir.appendingPathComponent("migrated/config.json")
        try FileManager.default.createDirectory(at: legacyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        {
          "fontName": "Menlo",
          "fontSize": 14
        }
        """.data(using: .utf8)!.write(to: legacyURL)

        let migrated = PowerToysConfig.loadOrCreate(at: migratedURL, legacyURL: legacyURL)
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
}
