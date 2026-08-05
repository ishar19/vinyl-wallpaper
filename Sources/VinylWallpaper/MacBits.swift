import AppKit
import CoreGraphics

/// Classic Macintosh: one bit per pixel, no greys at all. Tone is carried entirely by an
/// ordered Bayer matrix, which is how the original did it.
///
/// Pixels are also *chunked* — thresholded per block rather than per pixel — so the result
/// looks like a 512×342 screen enlarged rather than a very fine dither. Without that, at
/// retina resolution the dither averages back into smooth grey and the whole point is lost.
///
/// The grid is phased in scene coordinates so it lines up across layers, which is what lets
/// the record keep spinning instead of forcing a flat composite.
extension VinylRenderer {

    /// Normalised 4×4 Bayer thresholds.
    private static let bayer: [Double] = [
         0,  8,  2, 10,
        12,  4, 14,  6,
         3, 11,  1,  9,
        15,  7, 13,  5,
    ].map { ($0 + 0.5) / 16.0 }

    func macDither(_ image: CGImage, sceneOrigin: CGPoint, sceneHeight: CGFloat) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let bpr = w * 4
        guard let buffer = calloc(h * bpr, 1) else { return nil }
        defer { free(buffer) }
        guard let ctx = CGContext(data: buffer, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: bpr,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = buffer.assumingMemoryBound(to: UInt8.self)

        // One "Mac pixel" spans this many real pixels. Tuned so a 4×4 dither cell stays
        // visible as texture rather than dissolving into grey.
        let block = max(2, Int((sceneHeight / 620).rounded()))
        let ox = Int(sceneOrigin.x.rounded()), oy = Int(sceneOrigin.y.rounded())

        for y in 0..<h {
            // Scene-space row, measured from the bottom to match Core Graphics.
            let sceneY = oy + (h - 1 - y)
            let blockY = Int(floor(Double(sceneY) / Double(block)))
            for x in 0..<w {
                let o = (y * w + x) * 4
                let a = Double(px[o + 3])
                guard a > 24 else { px[o] = 0; px[o+1] = 0; px[o+2] = 0; px[o+3] = 0; continue }

                let sceneX = ox + x
                let blockX = Int(floor(Double(sceneX) / Double(block)))

                // Sample once per block, so output is chunky rather than finely stippled.
                let sx = min(w - 1, max(0, blockX * block - ox + block / 2))
                let sy = min(h - 1, max(0, (h - 1) - (blockY * block - oy + block / 2)))
                let so = (sy * w + sx) * 4
                let sa = max(Double(px[so + 3]), 1)
                let inv = 255 / sa
                let lum = (0.28 * Double(px[so]) * inv + 0.62 * Double(px[so + 1]) * inv
                           + 0.10 * Double(px[so + 2]) * inv) / 255

                let threshold = Self.bayer[(((blockY % 4) + 4) % 4) * 4 + (((blockX % 4) + 4) % 4)]
                let on = lum > threshold
                let level: UInt8 = on ? 255 : 0
                // Full alpha inside the shape: 1-bit output has no partial coverage.
                px[o] = level; px[o + 1] = level; px[o + 2] = level; px[o + 3] = 255
            }
        }
        return ctx.makeImage()
    }
}
