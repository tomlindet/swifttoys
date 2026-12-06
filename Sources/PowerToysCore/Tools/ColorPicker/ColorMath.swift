import AppKit
import CoreGraphics
import Foundation

public struct PickedColor: Equatable, Sendable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: 1.0
        )
    }

    public var cgColor: CGColor {
        CGColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: 1.0
        )
    }

    /// Relative luminance in [0, 1] for auto-contrasting borders/icons on swatches.
    public var relativeLuminance: CGFloat {
        let rf = CGFloat(r) / 255.0
        let gf = CGFloat(g) / 255.0
        let bf = CGFloat(b) / 255.0
        return 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
    }

    public func hexString(uppercase: Bool = true, includeHash: Bool = true) -> String {
        let format = uppercase ? "%02X%02X%02X" : "%02x%02x%02x"
        let body = String(format: format, r, g, b)
        return includeHash ? "#\(body)" : body
    }

    public var rgbString: String {
        "rgb(\(r), \(g), \(b))"
    }

    public var hslComponents: (h: Int, s: Int, l: Int) {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0

        let maxC = max(rf, gf, bf)
        let minC = min(rf, gf, bf)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0

        let s: Double
        if delta < 1e-6 {
            s = 0.0
        } else {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
        }

        var h: Double = 0.0
        if delta >= 1e-6 {
            if maxC == rf {
                h = ((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == gf {
                h = ((bf - rf) / delta) + 2.0
            } else {
                h = ((rf - gf) / delta) + 4.0
            }
            h *= 60.0
            if h < 0 { h += 360.0 }
        }

        let hInt = Int(h.rounded()) % 360
        let sInt = Int((s * 100.0).rounded())
        let lInt = Int((l * 100.0).rounded())
        return (hInt, sInt, lInt)
    }

    public var hslString: String {
        let (h, s, l) = hslComponents
        return "hsl(\(h), \(s)%, \(l)%)"
    }
}

/// Pre-converted sRGB 8-bit RGBA pixel buffer for instant O(1) accurate color sampling
/// (automatically color-managed from Display P3 on Apple Silicon displays into sRGB).
public final class SRGBPixelBuffer {
    public let width: Int
    public let height: Int
    private let bytes: [UInt8]

    public init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }

        let bytesPerRow = w * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * h)
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let rendered: Bool = buffer.withUnsafeMutableBytes { rawPtr in
            guard let baseAddress = rawPtr.baseAddress,
                  let ctx = CGContext(
                    data: baseAddress,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: srgb,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }

        guard rendered else { return nil }
        self.width = w
        self.height = h
        self.bytes = buffer
    }

    /// Samples a pixel in top-left origin pixel coordinates `(x, y)`.
    public func colorAt(pixelX: Int, pixelY: Int) -> PickedColor {
        let cx = max(0, min(pixelX, width - 1))
        let cy = max(0, min(pixelY, height - 1))
        let offset = (cy * width + cx) * 4
        return PickedColor(r: bytes[offset], g: bytes[offset + 1], b: bytes[offset + 2])
    }

    /// Samples a pixel from a flipped view point `(x, y)` in display points.
    public func colorAt(viewPoint: CGPoint, displayPointSize: CGSize) -> PickedColor {
        guard displayPointSize.width > 0, displayPointSize.height > 0 else {
            return PickedColor(r: 0, g: 0, b: 0)
        }
        let scaleX = CGFloat(width) / displayPointSize.width
        let scaleY = CGFloat(height) / displayPointSize.height
        let px = Int((viewPoint.x * scaleX).rounded(.down))
        let py = Int((viewPoint.y * scaleY).rounded(.down))
        return colorAt(pixelX: px, pixelY: py)
    }
}
