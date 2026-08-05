import AppKit
import CoreGraphics

enum Theme: String, CaseIterable {
    case walnut
    case midnight
    case webs
    case blueprint
    case ambient
    case noir
    case terminal
    case marble
    case glass
    case frontPage

    var displayName: String {
        switch self {
        case .walnut: return "Walnut"
        case .midnight: return "Midnight"
        case .webs: return "Webs"
        case .blueprint: return "Blueprint"
        case .ambient: return "Ambient"
        case .noir: return "Noir"
        case .terminal: return "Terminal"
        case .marble: return "Marble"
        case .glass: return "Stained glass"
        case .frontPage: return "Front page"
        }
    }

    /// Spelled out rather than defined by negation: as themes were added, `!= .walnut`
    /// silently opted each new one into dark styling. Terminal inherited a dark plinth
    /// that way and came out as sparse glyphs where the deck should be brightest.
    var isDark: Bool {
        switch self {
        case .walnut, .noir, .terminal, .marble, .frontPage: return false
        case .midnight, .webs, .blueprint, .ambient, .glass: return true
        }
    }

    /// Midnight borrows the cover's colour; Webs commits to its own comic palette,
    /// because the point of it is the palette.
    var derivesAccentFromArtwork: Bool { self == .midnight || self == .ambient || self == .glass }

    /// Fixed accent for themes that don't sample the artwork.
    var fixedAccent: Accent? {
        switch self {
        case .webs: return Accent(r: 226, g: 40, b: 48)
        case .marble: return Accent(r: 198, g: 150, b: 76)   // brass
        case .blueprint: return Accent(r: 150, g: 200, b: 250)
        default: return nil
        }
    }

    /// Blueprint replaces the whole scene rather than restyling it, because line work
    /// shares no primitives with the photoreal path.
    var drawsAsLineWork: Bool { self == .blueprint }

    /// Noir renders the ordinary scene, then tones every layer to silver and lays a
    /// lighting pass over the top.
    var isMonochrome: Bool { self == .noir }

    /// Quantised into lightness bands with lead along the boundaries.
    var isLeadedGlass: Bool { self == .glass }

    /// Terminal resolves the scene into glyphs, which cannot survive being rotated as a
    /// bitmap — so it composites flat, with the tonearm baked in and no spinning layer.
    var compositesFlat: Bool { self == .terminal }

    /// Light grounds where white lyric type would vanish. Front page belongs here too —
    /// its paper is near-white, and the default white-on-dark-halo treatment was almost
    /// unreadable on it.
    var prefersDarkText: Bool { self == .marble || self == .frontPage }

    /// Lyric type per theme. SF everywhere was a visible inconsistency: it fought the line
    /// work on Blueprint, sat oddly against Terminal's glyph grid, and clashed with Front
    /// page's own serif masthead.
    enum LyricFace { case sans, serif, mono }

    var lyricFace: LyricFace {
        switch self {
        case .blueprint, .terminal: return .mono
        case .noir, .marble, .frontPage: return .serif
        default: return .sans
        }
    }

    /// Whether the arm layer can be *rotated* to track the groove instead of redrawn.
    /// Blueprint can't: its construction arcs include a circle centred on the platter
    /// whose radius changes with progress, and rotating the layer would carry that circle
    /// around with it. Terminal has no arm layer at all.
    var armRotates: Bool {
        switch self {
        case .blueprint, .terminal, .frontPage: return false
        default: return true
        }
    }
}

/// A tiny thumbnail of the cover, sampled bilinearly to produce the Ambient wash.
/// Downsampling to a handful of cells and interpolating back up *is* the blur — a huge
/// Gaussian would cost far more and land in the same place.
struct CoverWash {
    static let n = 20
    private var cells: [Double]     // n * n * 3, straight RGB 0...255

    init(_ image: CGImage) {
        let n = Self.n
        let bpr = n * 4
        var buf = [UInt8](repeating: 0, count: n * bpr)
        buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n,
                                      bitsPerComponent: 8, bytesPerRow: bpr,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        // Row 0 of the buffer is the top of the image; flip so v = 0 is the bottom,
        // matching the renderer's coordinate space.
        cells = [Double](repeating: 0, count: n * n * 3)
        for row in 0..<n {
            for col in 0..<n {
                let src = (row * n + col) * 4
                let dst = ((n - 1 - row) * n + col) * 3
                cells[dst] = Double(buf[src])
                cells[dst + 1] = Double(buf[src + 1])
                cells[dst + 2] = Double(buf[src + 2])
            }
        }
    }

    /// Bilinear sample at normalised (u, v), v measured from the bottom.
    func sample(_ u: Double, _ v: Double) -> (r: Double, g: Double, b: Double) {
        let n = Self.n
        let fx = min(max(u, 0), 1) * Double(n - 1)
        let fy = min(max(v, 0), 1) * Double(n - 1)
        let x0 = Int(fx), y0 = Int(fy)
        let x1 = min(x0 + 1, n - 1), y1 = min(y0 + 1, n - 1)
        let tx = fx - Double(x0), ty = fy - Double(y0)

        func at(_ x: Int, _ y: Int, _ c: Int) -> Double { cells[(y * n + x) * 3 + c] }
        var out = (r: 0.0, g: 0.0, b: 0.0)
        for c in 0..<3 {
            let top = lerp(at(x0, y1, c), at(x1, y1, c), tx)
            let bottom = lerp(at(x0, y0, c), at(x1, y0, c), tx)
            let value = lerp(bottom, top, ty)
            if c == 0 { out.r = value } else if c == 1 { out.g = value } else { out.b = value }
        }
        return out
    }
}

/// An accent colour pulled from the album art, used to tint the dark theme the way
/// Spotify's now-playing view takes its gradient from the cover.
struct Accent {
    var r: Double, g: Double, b: Double     // 0...255

    static let fallback = Accent(r: 92, g: 104, b: 128)

    func cg(_ alpha: Double = 1) -> CGColor { rgb(r, g, b, alpha) }

    /// Same hue, pushed toward a target brightness — for glows and edge lights.
    func scaled(_ factor: Double) -> Accent {
        Accent(r: min(255, r * factor), g: min(255, g * factor), b: min(255, b * factor))
    }

    /// Mixes toward another colour.
    func mixed(with other: Accent, _ t: Double) -> Accent {
        Accent(r: lerp(r, other.r, t), g: lerp(g, other.g, t), b: lerp(b, other.b, t))
    }
}

extension Accent {
    /// Picks a representative colour from a cover: the dominant *chromatic* family
    /// rather than the plain average, which on most artwork muddies to grey-brown.
    /// Covers are hue-bucketed and weighted by saturation × brightness, so a small
    /// vivid area beats a large dull one — which is what the eye picks out too.
    static func from(_ image: CGImage) -> Accent {
        let n = 32
        let bpr = n * 4
        var buf = [UInt8](repeating: 0, count: n * bpr)

        buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n,
                                      bitsPerComponent: 8, bytesPerRow: bpr,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }

        let bucketCount = 12
        var weights = [Double](repeating: 0, count: bucketCount)
        var sums = [(r: Double, g: Double, b: Double)](repeating: (0, 0, 0), count: bucketCount)
        var fallbackSum = (r: 0.0, g: 0.0, b: 0.0)
        var fallbackCount = 0.0

        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = Double(buf[i]), g = Double(buf[i + 1]), b = Double(buf[i + 2])
            fallbackSum = (fallbackSum.r + r, fallbackSum.g + g, fallbackSum.b + b)
            fallbackCount += 1

            let maxC = max(r, g, b), minC = min(r, g, b)
            let value = maxC / 255
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            // Ignore near-black and near-grey pixels: they carry no usable hue.
            guard value > 0.18, sat > 0.22 else { continue }

            let hue = Self.hue(r: r, g: g, b: b, maxC: maxC, minC: minC)
            let bucket = min(bucketCount - 1, Int(hue / 360 * Double(bucketCount)))
            let weight = sat * value
            weights[bucket] += weight
            sums[bucket] = (sums[bucket].r + r * weight,
                            sums[bucket].g + g * weight,
                            sums[bucket].b + b * weight)
        }

        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }),
              weights[best] > 0 else {
            guard fallbackCount > 0 else { return .fallback }
            return Accent(r: fallbackSum.r / fallbackCount,
                          g: fallbackSum.g / fallbackCount,
                          b: fallbackSum.b / fallbackCount).normalizedForGlow()
        }

        let w = weights[best]
        return Accent(r: sums[best].r / w, g: sums[best].g / w, b: sums[best].b / w)
            .normalizedForGlow()
    }

    private static func hue(r: Double, g: Double, b: Double,
                            maxC: Double, minC: Double) -> Double {
        let d = maxC - minC
        guard d > 0 else { return 0 }
        var h: Double
        if maxC == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if maxC == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }

    /// Keeps the hue but lands the colour in a range that reads as a glow rather than
    /// a flat wash: a mid-bright, clearly saturated version of itself.
    private func normalizedForGlow() -> Accent {
        let maxC = max(r, g, b), minC = min(r, g, b)
        guard maxC > 0 else { return .fallback }
        let value = maxC / 255
        let sat = (maxC - minC) / maxC

        // Lift dim colours, tame blown-out ones.
        let targetValue = min(max(value, 0.55), 0.82)
        var out = scaled(targetValue / value)

        // Deepen washed-out colours so pale covers still tint the room.
        if sat < 0.45 {
            let mid = (out.r + out.g + out.b) / 3
            let grey = Accent(r: mid, g: mid, b: mid)
            out = grey.mixed(with: out, 1.55)   // extrapolate away from grey
            out = Accent(r: min(255, max(0, out.r)),
                         g: min(255, max(0, out.g)),
                         b: min(255, max(0, out.b)))
        }
        return out
    }
}
