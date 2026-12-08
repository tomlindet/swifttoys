import AppKit
import CoreGraphics
import Foundation

public enum ExportError: LocalizedError {
    case invalidSelection
    case renderingFailed
    case pngEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidSelection:
            return "Selection rectangle is empty."
        case .renderingFailed:
            return "Could not composite the screenshot image."
        case .pngEncodingFailed:
            return "Could not encode screenshot as PNG."
        }
    }
}

public enum ImageExporter {
    /// Crops the captured image to `selectionRect` (in flipped display points) and renders
    /// all annotations at full native pixel resolution.
    public static func render(
        sourceImage: CGImage,
        displayPointSize: CGSize,
        selectionRect: CGRect,
        annotations: [Annotation]
    ) throws -> CGImage {
        guard selectionRect.width >= 1,
              selectionRect.height >= 1,
              displayPointSize.width > 0,
              displayPointSize.height > 0 else {
            throw ExportError.invalidSelection
        }

        let scaleX = CGFloat(sourceImage.width) / displayPointSize.width
        let scaleY = CGFloat(sourceImage.height) / displayPointSize.height

        let imageBounds = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
        let rawCropRect = CGRect(
            x: (selectionRect.minX * scaleX).rounded(),
            y: (selectionRect.minY * scaleY).rounded(),
            width: max(1, (selectionRect.width * scaleX).rounded()),
            height: max(1, (selectionRect.height * scaleY).rounded())
        )
        let cropRect = rawCropRect.intersection(imageBounds)
        guard !cropRect.isEmpty, let croppedBase = sourceImage.cropping(to: cropRect) else {
            throw ExportError.invalidSelection
        }

        let pixelWidth = croppedBase.width
        let pixelHeight = croppedBase.height
        let colorSpace = sourceImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ExportError.renderingFailed
        }

        // 1. Draw the cropped base screenshot upright in standard CG coordinates
        ctx.draw(croppedBase, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        // 2. Transform into flipped point coordinates matching OverlayView
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        let backdrop = SourceBackdrop(image: sourceImage, displayPointSize: displayPointSize)
        let offset = CGPoint(x: -selectionRect.minX, y: -selectionRect.minY)
        for annotation in annotations {
            AnnotationRenderer.draw(annotation, in: ctx, offset: offset, sourceBackdrop: backdrop)
        }
        ctx.restoreGState()

        guard let finalImage = ctx.makeImage() else {
            throw ExportError.renderingFailed
        }
        return finalImage
    }

    public static func render(
        capturedScreen: CapturedScreen,
        selectionRect: CGRect,
        annotations: [Annotation]
    ) throws -> CGImage {
        try render(
            sourceImage: capturedScreen.image,
            displayPointSize: capturedScreen.frame.size,
            selectionRect: selectionRect,
            annotations: annotations
        )
    }

    public static func pngData(from cgImage: CGImage) throws -> Data {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw ExportError.pngEncodingFailed
        }
        return data
    }

    public static func saveToDisk(
        cgImage: CGImage,
        config: ScreenshotConfig,
        date: Date = Date()
    ) throws -> URL {
        let data = try pngData(from: cgImage)
        let directory = config.resolvedSaveDirectoryURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: date)
        let baseName = "\(config.filenamePrefix)_\(timestamp)"

        var candidate = directory.appendingPathComponent("\(baseName).png")
        var suffix = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)-\(suffix).png")
            suffix += 1
        }

        try data.write(to: candidate, options: .atomic)
        return candidate
    }

    public static func copyToClipboard(cgImage: CGImage, pointSize: NSSize) throws {
        let png = try pngData(from: cgImage)
        let nsImage = NSImage(cgImage: cgImage, size: pointSize)

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = nsImage.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.writeObjects([item])
    }
}
