import AppKit
import CoreGraphics

/// Stained glass, built as a post-process rather than a bespoke composition: the scene is
/// quantised into a few lightness bands, each band keeps the *hue* of what was underneath
/// so the album's colours become the glass, and lead is laid wherever the band changes.
///
/// Doing it that way means the leading follows the scene's real shapes for free — the
/// record's grooves become rings of glass, the sleeve breaks into small panes — instead of
/// needing a hand-authored lattice.
///
/// It keeps the spinning record, unlike Terminal: the leading on the disc is concentric, so
/// rotating it is invisible, and the label rotating is correct anyway.
extension VinylRenderer {

    private static let glassBands = 5

    /// Ordered dark to light. Deliberately a narrow, harmonious set — the hues sit within
    /// about 150° of each other so no two panes fight.
    private static let palette: [(hue: Double, sat: Double, value: Double)] = [
        (248, 0.86, 0.30),   // deep indigo
        (208, 0.90, 0.46),   // cobalt
        (344, 0.84, 0.58),   // ruby
        (28,  0.88, 0.76),   // amber
        (44,  0.62, 0.94),   // pale gold
    ]

    func glassify(_ image: CGImage, accent: Accent, lightFrom: CGPoint) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 8, h > 8 else { return nil }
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

        // A light simplification pass to take the edge off sampling noise. It is kept
        // gentle on purpose: Glass draws its own smooth desk and coarse grooves (see
        // drawGlassDesk / the coarse-groove branch in drawDisc), so there is no fine
        // texture to remove — and smoothing hard enough to erase wood grain would also
        // erase the grooves that become the rings of glass.
        let sw = max(8, w / 3), sh = max(8, h / 3)
        var flat = [UInt8](repeating: 0, count: h * bpr)
        do {
            let sbpr = sw * 4
            var tiny = [UInt8](repeating: 0, count: sh * sbpr)
            tiny.withUnsafeMutableBytes { raw in
                guard let c = CGContext(data: raw.baseAddress, width: sw, height: sh,
                                        bitsPerComponent: 8, bytesPerRow: sbpr,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                    CGBitmapInfo.byteOrder32Big.rawValue)
                else { return }
                c.interpolationQuality = .high
                c.draw(image, in: CGRect(x: 0, y: 0, width: sw, height: sh))
            }
            guard let tinyImage = tiny.withUnsafeMutableBytes({ raw -> CGImage? in
                CGContext(data: raw.baseAddress, width: sw, height: sh, bitsPerComponent: 8,
                          bytesPerRow: sbpr, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                      CGBitmapInfo.byteOrder32Big.rawValue)?.makeImage()
            }) else { return nil }
            flat.withUnsafeMutableBytes { raw in
                guard let c = CGContext(data: raw.baseAddress, width: w, height: h,
                                        bitsPerComponent: 8, bytesPerRow: bpr,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                    CGBitmapInfo.byteOrder32Big.rawValue)
                else { return }
                c.interpolationQuality = .high
                c.draw(tinyImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }

        // Pass 1: band index per pixel, plus the hue to keep. Colour and band come from the
        // simplified copy; alpha comes from the original, so the silhouette stays crisp.
        var bands = [Int8](repeating: -1, count: w * h)
        var hues = [Float](repeating: 0, count: w * h)
        var sats = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let o = i * 4
            let a = Double(px[o + 3])
            guard a > 24 else { continue }
            let fa = max(Double(flat[o + 3]), 1)
            let inv = 255 / fa
            let r = Double(flat[o]) * inv, g = Double(flat[o + 1]) * inv,
                b = Double(flat[o + 2]) * inv
            let maxC = max(r, g, b), minC = min(r, g, b)
            let value = maxC / 255
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            bands[i] = Int8(min(Self.glassBands - 1,
                                Int(value * Double(Self.glassBands - 1) + 0.5)))
            hues[i] = Float(Self.hueOf(r: r, g: g, b: b, maxC: maxC, minC: minC))
            sats[i] = Float(sat)
        }

        // Pass 2: lead where a band boundary is within reach, glass elsewhere.
        // A cross-and-diagonal probe at one radius approximates a dilation cheaply; a true
        // r-radius dilation would be ~50 samples a pixel at 4K.
        let reach = max(2, Int((Double(min(w, h)) * 0.0034).rounded()))
        let offsets = [(reach, 0), (-reach, 0), (0, reach), (0, -reach),
                       (reach, reach), (-reach, -reach), (reach, -reach), (-reach, reach)]
        let accentHue = Self.hueOf(r: accent.r, g: accent.g, b: accent.b,
                                   maxC: max(accent.r, max(accent.g, accent.b)),
                                   minC: min(accent.r, min(accent.g, accent.b)))

        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let o = i * 4
                let band = bands[i]
                if band < 0 { px[o] = 0; px[o + 1] = 0; px[o + 2] = 0; px[o + 3] = 0; continue }

                var isLead = false
                for (dx, dy) in offsets {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < w, ny >= 0, ny < h else { isLead = true; break }
                    if bands[ny * w + nx] != band { isLead = true; break }
                }

                if isLead {
                    px[o] = 18; px[o + 1] = 16; px[o + 2] = 20; px[o + 3] = 255
                    continue
                }

                // A *designed* palette per band, not the scene's own hues. Inheriting hues
                // gave mud; inventing them per band gave clashes. Real glass is chosen from
                // a small harmonious set, so the bands index one, and the whole set is
                // rotated toward the album's hue so it still belongs to the record.
                let glass = Self.palette[Int(band)]
                let rotated = (glass.hue + accentHue * 0.42)
                    .truncatingRemainder(dividingBy: 360)
                var (r, g, b) = Self.hsvToRGB(h: rotated, s: glass.sat, v: glass.value)

                // Backlight: glass is lit from behind, so brightness falls off with
                // distance from the light rather than following the scene's own shading.
                let lx = (Double(x) / Double(w) - lightFrom.x) * (Double(w) / Double(h))
                let ly = (1 - Double(y) / Double(h)) - lightFrom.y
                let glow = pow(1 - clamp01(sqrt(lx * lx + ly * ly) / 1.35), 1.5)
                let lit = 0.66 + glow * 0.95
                r *= lit; g *= lit; b *= lit

                // A little unevenness, as in real cast glass. Kept subtle: at higher
                // amplitudes it muddies the panes instead of reading as texture.
                let ripple = (fbm(Double(x) * 0.004 + Double(y) * 0.0025, octaves: 2, seed: 71)
                              - 0.5) * 7
                px[o] = UInt8(min(max(r + ripple, 0), 255))
                px[o + 1] = UInt8(min(max(g + ripple, 0), 255))
                px[o + 2] = UInt8(min(max(b + ripple, 0), 255))
                px[o + 3] = 255
            }
        }
        return ctx.makeImage()
    }

    /// The leaded framework: straight mullions and transoms over the whole window. This is
    /// what makes it read as glass rather than as a posterised picture — a real window is a
    /// geometric armature with coloured glass inside it, and no amount of quantising a
    /// photograph produces that armature on its own.
    ///
    /// It rides on the same overlay layer Noir uses, so it stays put while the record turns.
    func renderGlassLattice(pixelSize: CGSize) -> CGImage? {
        let w = Int(pixelSize.width.rounded()), h = Int(pixelSize.height.rounded())
        guard let ctx = transparentContext(width: w, height: h) else { return nil }
        let lead = max(3.0, pixelSize.height * 0.0055)
        let dark = rgb(16, 14, 18, 0.95)
        let sheen = rgb(150, 150, 160, 0.30)

        func bar(_ from: CGPoint, _ to: CGPoint) {
            ctx.withState {
                ctx.setLineCap(.round)
                ctx.setStrokeColor(dark)
                ctx.setLineWidth(lead)
                ctx.move(to: from); ctx.addLine(to: to)
                ctx.strokePath()
                // A thin highlight along one side, so the lead reads as round, not painted.
                ctx.setStrokeColor(sheen)
                ctx.setLineWidth(lead * 0.24)
                ctx.move(to: CGPoint(x: from.x - lead * 0.22, y: from.y + lead * 0.22))
                ctx.addLine(to: CGPoint(x: to.x - lead * 0.22, y: to.y + lead * 0.22))
                ctx.strokePath()
            }
        }

        // Mullions and transoms, jittered from a fixed hash so the grid isn't mechanical.
        let cols = 7, rows = 5
        for c in 1..<cols {
            let base = pixelSize.width * CGFloat(c) / CGFloat(cols)
            let jitter = CGFloat(hashToUnit(c &* 131) - 0.5) * pixelSize.width * 0.022
            let x = base + jitter
            bar(CGPoint(x: x, y: 0), CGPoint(x: x + jitter * 0.6, y: pixelSize.height))
        }
        for r in 1..<rows {
            let base = pixelSize.height * CGFloat(r) / CGFloat(rows)
            let jitter = CGFloat(hashToUnit(r &* 977) - 0.5) * pixelSize.height * 0.026
            let y = base + jitter
            bar(CGPoint(x: 0, y: y), CGPoint(x: pixelSize.width, y: y - jitter * 0.6))
        }
        // Outer frame, heavier than the internal leading.
        ctx.withState {
            ctx.setStrokeColor(rgb(12, 11, 14, 0.98))
            ctx.setLineWidth(lead * 2.6)
            ctx.stroke(CGRect(origin: .zero, size: pixelSize).insetBy(dx: lead * 1.3,
                                                                      dy: lead * 1.3))
        }
        return ctx.makeImage()
    }

    private static func hueOf(r: Double, g: Double, b: Double,
                              maxC: Double, minC: Double) -> Double {
        let d = maxC - minC
        guard d > 0 else { return 0 }
        var hue: Double
        if maxC == r { hue = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if maxC == g { hue = (b - r) / d + 2 }
        else { hue = (r - g) / d + 4 }
        hue *= 60
        return hue < 0 ? hue + 360 : hue
    }

    private static func hsvToRGB(h: Double, s: Double, v: Double)
        -> (r: Double, g: Double, b: Double) {
        let c = v * s
        let hp = h / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        var rgb: (Double, Double, Double)
        switch Int(hp) % 6 {
        case 0: rgb = (c, x, 0)
        case 1: rgb = (x, c, 0)
        case 2: rgb = (0, c, x)
        case 3: rgb = (0, x, c)
        case 4: rgb = (x, 0, c)
        default: rgb = (c, 0, x)
        }
        let m = v - c
        return ((rgb.0 + m) * 255, (rgb.1 + m) * 255, (rgb.2 + m) * 255)
    }
}
