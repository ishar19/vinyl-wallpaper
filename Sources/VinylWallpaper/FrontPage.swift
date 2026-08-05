import AppKit
import CoreGraphics

/// Newsprint: the scene screened into halftone dots on aged paper, with a masthead and the
/// album set as a headline.
///
/// Like Terminal, this one composites flat. A halftone screen belongs to the *paper*, not to
/// the objects on it — if the dots turned with the record the screen angle would spin, which
/// no printing process does.
extension VinylRenderer {

    /// Screens one layer. `sceneOrigin` is where the layer's bottom-left sits in the full
    /// scene, so the dot grid is phased in *scene* space and lines up seamlessly across
    /// layers instead of restarting at each layer's own origin.
    ///
    /// The record layer is screened too and then rotated with the platter, so its grid turns
    /// with it. That is not what a press does, but an individual dot is rotationally
    /// symmetric — only the grid moves — so it reads as a turning dotted texture. A static
    /// record was the worse trade.
    func frontPageScreen(_ image: CGImage, sceneOrigin: CGPoint,
                         sceneHeight: CGFloat) -> CGImage? {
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

        let cell = max(5.0, Double(sceneHeight) * 0.0048)
        let theta = 45.0 * .pi / 180
        let cs = cos(theta), sn = sin(theta)

        for y in 0..<h {
            for x in 0..<w {
                let o = (y * w + x) * 4
                let a = Double(px[o + 3])
                guard a > 8 else { px[o] = 0; px[o+1] = 0; px[o+2] = 0; px[o+3] = 0; continue }
                let inv = 255 / a
                let lum = (0.28 * Double(px[o]) * inv + 0.62 * Double(px[o + 1]) * inv
                           + 0.10 * Double(px[o + 2]) * inv) / 255

                // Phase the screen in scene coordinates, not layer coordinates.
                let fx = Double(sceneOrigin.x) + Double(x)
                let fy = Double(sceneOrigin.y) + Double(h - 1 - y)
                let sx = fx * cs + fy * sn
                let sy = -fx * sn + fy * cs
                let dx = sx - floor(sx / cell) * cell - cell / 2
                let dy = sy - floor(sy / cell) * cell - cell / 2
                let dist = sqrt(dx * dx + dy * dy)

                let radius = cell * 0.66 * sqrt(clamp01(1 - lum))
                let coverage = 1 - smoothstep(radius - 0.6, radius + 0.6, dist)

                let age = fbm2(fx / 900, fy / 900, octaves: 3, seed: 83)
                let tooth = (hashToUnit(y &* 7717 &+ x) - 0.5) * 5
                let pr = 236.0 - (0.5 - age) * 16 + tooth
                let pg = 228.0 - (0.5 - age) * 15 + tooth
                let pb = 208.0 - (0.5 - age) * 12 + tooth

                let pre = a / 255
                px[o] = UInt8(min(max(lerp(pr, 26, coverage) * pre, 0), 255))
                px[o + 1] = UInt8(min(max(lerp(pg, 24, coverage) * pre, 0), 255))
                px[o + 2] = UInt8(min(max(lerp(pb, 22, coverage) * pre, 0), 255))
            }
        }
        return ctx.makeImage()
    }

    /// Masthead and headline, drawn onto an already-screened backdrop.
    func drawFrontPageFurniture(_ ctx: CGContext, pixelSize: CGSize,
                                album: String, artist: String) {
        drawMasthead(ctx, pixelSize: pixelSize, album: album, artist: artist)
    }

    /// The whole page in one pass, for the still desktop picture. Delegates to the same
    /// screen the layers use, so the still frame and the live stage can't drift apart.
    func renderFrontPage(scene source: CGImage, pixelSize: CGSize,
                         album: String, artist: String) -> CGImage? {
        let w = Int(pixelSize.width.rounded()), h = Int(pixelSize.height.rounded())
        guard w > 64, h > 64,
              let screened = frontPageScreen(source, sceneOrigin: .zero,
                                             sceneHeight: pixelSize.height),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.draw(screened, in: CGRect(origin: .zero, size: pixelSize))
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
        // Masthead: heavy rule, name, thin rule — the standard nameplate sandwich. Kept
        // tight against the top edge because the strip below it belongs to the lyric line;
        // a dateline here sat exactly on top of it.
        rule(h - h * 0.020, hair * 4.5, margin)
        ctx.drawText("THE VINYL TIMES", centeredAt: CGPoint(x: w / 2, y: h - h * 0.044),
                     size: h * 0.030, weight: .black, color: inkColor,
                     kern: h * 0.0016, maxWidth: w * 0.7, serif: true)
        rule(h - h * 0.066, hair * 1.6, margin)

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
        // Dateline relocated down here, out of the lyric line's strip.
        ctx.drawText("LATE EDITION · ONE SIDE AT A TIME · 33⅓ RPM",
                     centeredAt: CGPoint(x: margin, y: base - h * 0.068),
                     size: h * 0.0115, weight: .medium, color: faint,
                     kern: h * 0.0010, maxWidth: w * 0.44, serif: true, align: .left)
        ctx.withState {
            ctx.setStrokeColor(inkColor)
            ctx.setLineWidth(hair * 2.4)
            ctx.move(to: CGPoint(x: margin, y: base + h * 0.030))
            ctx.addLine(to: CGPoint(x: margin + w * 0.30, y: base + h * 0.030))
            ctx.strokePath()
        }
    }
}
