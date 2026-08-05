import AppKit
import CoreGraphics
import CoreText

/// The Terminal theme resolves the whole scene into monospace glyphs.
///
/// It is the one theme that cannot use the spinning record layer. Glyphs rotated as a
/// bitmap smear into unreadable marks, which destroys the only thing the theme is about,
/// so the scene composites flat and the tonearm bakes into it. `Theme.compositesFlat`
/// records that, and the poll loop rebuilds the whole scene when the needle moves rather
/// than redrawing an arm layer that isn't there.
extension VinylRenderer {

    /// Dark to light. Space carries the blacks, `@` the highlights.
    private static let ramp = Array(" .,:;i1tfLCG08@")

    func renderTerminal(scene source: CGImage, pixelSize: CGSize) -> CGImage? {
        let w = Int(pixelSize.width.rounded()), h = Int(pixelSize.height.rounded())
        guard w > 64, h > 64 else { return nil }

        // ~150 columns reads as a real terminal: fine enough to hold the record's shape,
        // coarse enough that the characters stay characters.
        let columns = 150
        let cellW = pixelSize.width / CGFloat(columns)
        let pointSize = (cellW / 0.60).rounded()          // monospace advance ≈ 0.6 em
        let cellH = (pointSize * 1.06).rounded()
        let rows = max(1, Int((pixelSize.height / cellH).rounded(.down)))

        // Drawing the scene into a columns×rows bitmap *is* the per-cell average — the
        // interpolator does the box filter for free.
        var luma = [Double](repeating: 0, count: columns * rows)
        let bpr = columns * 4
        var small = [UInt8](repeating: 0, count: rows * bpr)
        small.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: columns, height: rows,
                                      bitsPerComponent: 8, bytesPerRow: bpr,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return }
            ctx.interpolationQuality = .high
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        }
        for i in 0..<(columns * rows) {
            let o = i * 4
            luma[i] = (0.28 * Double(small[o]) + 0.62 * Double(small[o + 1])
                       + 0.10 * Double(small[o + 2])) / 255
        }

        // Stretch the range so the ramp is actually exercised; the scene rarely spans 0–1.
        var low = 1.0, high = 0.0
        for value in luma { low = min(low, value); high = max(high, value) }
        let span = max(high - low, 0.001)

        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.setFillColor(rgb(6, 10, 7))
        ctx.fill(CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height))

        let font = NSFont.monospacedSystemFont(ofSize: pointSize, weight: .medium)
        let phosphor = rgb(126, 240, 150)

        // One CTLine per row rather than per glyph: 52 draws instead of ~7,800, and the
        // monospace advance keeps the columns aligned for free.
        for row in 0..<rows {
            var line = ""
            line.reserveCapacity(columns)
            for col in 0..<columns {
                let t = clamp01((luma[row * columns + col] - low) / span)
                // Push midtones down the ramp. Without this the desk fills every cell and
                // the frame reads as a wall of text rather than a screen with something
                // on it — empty space is what makes the deck legible.
                let index = Int(pow(t, 1.75) * Double(Self.ramp.count - 1) + 0.5)
                line.append(Self.ramp[min(max(index, 0), Self.ramp.count - 1)])
            }
            // Bitmap row 0 is the top; the context's origin is the bottom.
            let y = pixelSize.height - (CGFloat(row) + 0.82) * cellH
            let attributed = NSAttributedString(string: line, attributes: [
                .font: font,
                .foregroundColor: NSColor(cgColor: phosphor) ?? .green,
            ])
            let ctLine = CTLineCreateWithAttributedString(attributed)

            ctx.withState {
                // Phosphor bloom: the same glyphs behind themselves, blurred.
                ctx.setShadow(offset: .zero, blur: pointSize * 0.34,
                              color: rgb(90, 255, 130, 0.50))
                ctx.textPosition = CGPoint(x: 0, y: y)
                CTLineDraw(ctLine, ctx)
            }
        }

        // Scanlines and a screen-edge falloff, so it reads as a tube rather than a font.
        ctx.withState {
            ctx.setFillColor(rgb(0, 0, 0, 0.26))
            var y = 0.0
            let pitch = max(2.0, Double(h) / 900.0 * 3)
            while y < pixelSize.height {
                ctx.fill(CGRect(x: 0, y: y, width: pixelSize.width, height: pitch * 0.42))
                y += pitch
            }
        }
        ctx.withState {
            let centre = CGPoint(x: pixelSize.width / 2, y: pixelSize.height / 2)
            ctx.radialGradient(center: centre, innerRadius: pixelSize.height * 0.30,
                               outerRadius: pixelSize.width * 0.72,
                               colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.30),
                                        rgb(0, 0, 0, 0.62)],
                               locations: [0, 0.62, 1])
        }
        return ctx.makeImage()
    }
}
