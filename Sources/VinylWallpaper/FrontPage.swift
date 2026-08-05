import AppKit
import CoreGraphics

/// Newsprint: the scene screened into halftone dots on aged paper, with a masthead and the
/// album set as a headline.
///
/// Like Terminal, this one composites flat. A halftone screen belongs to the *paper*, not to
/// the objects on it — if the dots turned with the record the screen angle would spin, which
/// no printing process does.
extension VinylRenderer {

    func renderFrontPage(scene source: CGImage, pixelSize: CGSize,
                         album: String, artist: String) -> CGImage? {
        let w = Int(pixelSize.width.rounded()), h = Int(pixelSize.height.rounded())
        guard w > 64, h > 64 else { return nil }
        let bpr = w * 4
        guard let buffer = calloc(h * bpr, 1) else { return nil }
        defer { free(buffer) }
        guard let ctx = CGContext(data: buffer, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: bpr,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Read the scene's luminance out before overwriting the buffer with paper.
        let px = buffer.assumingMemoryBound(to: UInt8.self)
        var luma = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let o = i * 4
            luma[i] = Float((0.28 * Double(px[o]) + 0.62 * Double(px[o + 1])
                             + 0.10 * Double(px[o + 2])) / 255)
        }

        // Halftone: a dot screen rotated to 45°, the angle used for black plates because it
        // is the least visible to the eye. Dot area tracks ink coverage, so radius goes with
        // the square root of darkness.
        let cell = max(5.0, Double(h) * 0.0048)
        let theta = 45.0 * .pi / 180
        let cs = cos(theta), sn = sin(theta)
        let paper = (r: 236.0, g: 228.0, b: 208.0)
        let ink = (r: 26.0, g: 24.0, b: 22.0)

        for y in 0..<h {
            let row = px + y * bpr
            for x in 0..<w {
                let fx = Double(x), fy = Double(y)
                let sx = fx * cs + fy * sn
                let sy = -fx * sn + fy * cs
                let dx = sx - (floor(sx / cell) * cell) - cell / 2
                let dy = sy - (floor(sy / cell) * cell) - cell / 2
                let dist = sqrt(dx * dx + dy * dy)

                let darkness = clamp01(1 - Double(luma[y * w + x]))
                let radius = cell * 0.66 * sqrt(darkness)
                // Half a pixel of softness stands in for ink spread on absorbent stock.
                let coverage = 1 - smoothstep(radius - 0.6, radius + 0.6, dist)

                // Aged, uneven stock.
                let age = fbm2(fx / Double(w) * 3.4, fy / Double(h) * 3.4, octaves: 3, seed: 83)
                let tooth = (hashToUnit(y &* 7717 &+ x) - 0.5) * 5
                let pr = paper.r - (0.5 - age) * 16 + tooth
                let pg = paper.g - (0.5 - age) * 15 + tooth
                let pb = paper.b - (0.5 - age) * 12 + tooth

                let o = row + x * 4
                o[0] = UInt8(min(max(lerp(pr, ink.r, coverage), 0), 255))
                o[1] = UInt8(min(max(lerp(pg, ink.g, coverage), 0), 255))
                o[2] = UInt8(min(max(lerp(pb, ink.b, coverage), 0), 255))
                o[3] = 255
            }
        }

        // Type is line art, not halftone — a press sets it solid, so it stays crisp.
        drawMasthead(ctx, pixelSize: pixelSize, album: album, artist: artist)
        return ctx.makeImage()
    }

    private func drawMasthead(_ ctx: CGContext, pixelSize: CGSize,
                              album: String, artist: String) {
        let w = pixelSize.width, h = pixelSize.height
        let inkColor = rgb(24, 22, 20, 0.92)
        let faint = rgb(40, 36, 32, 0.55)
        let hair = max(1, h * 0.0012)

        func rule(_ y: CGFloat, _ weight: CGFloat, _ inset: CGFloat) {
            ctx.withState {
                ctx.setStrokeColor(inkColor)
                ctx.setLineWidth(weight)
                ctx.move(to: CGPoint(x: inset, y: y))
                ctx.addLine(to: CGPoint(x: w - inset, y: y))
                ctx.strokePath()
            }
        }

        let margin = w * 0.055
        // Masthead: heavy rule, name, thin rule — the standard nameplate sandwich.
        rule(h - h * 0.030, hair * 4.5, margin)
        ctx.drawText("THE VINYL TIMES", centeredAt: CGPoint(x: w / 2, y: h - h * 0.058),
                     size: h * 0.033, weight: .black, color: inkColor,
                     kern: h * 0.0016, maxWidth: w * 0.7, serif: true)
        rule(h - h * 0.082, hair * 1.6, margin)
        ctx.drawText("LATE EDITION · ONE SIDE AT A TIME · 33⅓ RPM",
                     centeredAt: CGPoint(x: w / 2, y: h - h * 0.097),
                     size: h * 0.0125, weight: .medium, color: faint,
                     kern: h * 0.0012, maxWidth: w * 0.6, serif: true)

        // Headline and byline sit below the photograph, as a caption would. Left-aligned
        // deliberately: the Dock lives in the centre of the bottom edge.
        let base = h * 0.150
        ctx.drawText(album.isEmpty ? "NOW SPINNING" : album.uppercased(),
                     centeredAt: CGPoint(x: margin, y: base),
                     size: h * 0.040, weight: .black, color: inkColor,
                     kern: -h * 0.0004, maxWidth: w * 0.56, serif: true, align: .left)
        ctx.drawText(artist.isEmpty ? "" : "by \(artist)",
                     centeredAt: CGPoint(x: margin, y: base - h * 0.040),
                     size: h * 0.0185, weight: .semibold, color: faint,
                     maxWidth: w * 0.4, serif: true, align: .left)
        ctx.withState {
            ctx.setStrokeColor(inkColor)
            ctx.setLineWidth(hair * 2.4)
            ctx.move(to: CGPoint(x: margin, y: base + h * 0.030))
            ctx.addLine(to: CGPoint(x: margin + w * 0.30, y: base + h * 0.030))
            ctx.strokePath()
        }
    }
}
