import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Before/after pictures of one region: which pixels changed, and a copy of «after» with the changes tinted and boxed.
public enum ImageDiff {
    public struct Result: Equatable, Sendable {
        public var changedRatio: Double
        /// Box around the changes, in pixels of the after-image (top-left origin); nil when nothing changed.
        public var box: CGRect?
        public var sameSize: Bool
    }

    static func load(_ path: String) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func rgba(_ image: CGImage) -> (pixels: [UInt8], width: Int, height: Int)? {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (data, w, h) : nil
    }

    /// Compares two PNG files and, when they have the same size, writes the tinted after-image to `output`.
    public static func compare(before: String, after: String, output: String?, threshold: Int = 40) -> Result? {
        guard let a = load(before), let b = load(after), let pa = rgba(a), let pb = rgba(b) else { return nil }
        // A region that grew or shrank: compare the part both pictures share (top-left); the rest of «after» counts as changed.
        let w = pb.width, h = pb.height
        var mask = [Bool](repeating: false, count: w * h)
        var changed = 0
        var minX = w, minY = h, maxX = -1, maxY = -1
        for i in 0..<(w * h) {
            let x = i % w, y = i / w
            var d = Int.max
            if x < pa.width, y < pa.height {
                let o = i * 4, q = (y * pa.width + x) * 4
                d = abs(Int(pa.pixels[q]) - Int(pb.pixels[o])) + abs(Int(pa.pixels[q + 1]) - Int(pb.pixels[o + 1]))
                    + abs(Int(pa.pixels[q + 2]) - Int(pb.pixels[o + 2]))
            }
            if d > threshold {
                mask[i] = true
                changed += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let box: CGRect? = changed == 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        let result = Result(changedRatio: Double(changed) / Double(max(1, w * h)), box: box, sameSize: pa.width == w && pa.height == h)
        if let output {
            var out = pb.pixels
            for i in 0..<(w * h) where mask[i] {
                let o = i * 4
                out[o] = UInt8((Int(out[o]) + 255 * 2) / 3)
                out[o + 1] = UInt8(Int(out[o + 1]) / 3)
                out[o + 2] = UInt8(Int(out[o + 2]) / 3)
                out[o + 3] = 255
            }
            if let box {
                // A 2-pixel frame around the changed area.
                let x0 = max(0, Int(box.minX) - 3), y0 = max(0, Int(box.minY) - 3)
                let x1 = min(w - 1, Int(box.maxX) + 2), y1 = min(h - 1, Int(box.maxY) + 2)
                func paint(_ x: Int, _ y: Int) {
                    let o = (y * w + x) * 4
                    out[o] = 242; out[o + 1] = 70; out[o + 2] = 70; out[o + 3] = 255
                }
                for x in x0...x1 { for t in 0..<2 { paint(x, min(h - 1, y0 + t)); paint(x, max(0, y1 - t)) } }
                for y in y0...y1 { for t in 0..<2 { paint(min(w - 1, x0 + t), y); paint(max(0, x1 - t), y) } }
            }
            write(out, width: w, height: h, to: output)
        }
        return result
    }

    static func write(_ pixels: [UInt8], width: Int, height: Int, to path: String) {
        var data = pixels
        data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let image = ctx.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return }
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
    }
}
