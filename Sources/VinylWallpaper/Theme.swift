import AppKit
import CoreGraphics

enum Theme: String, CaseIterable {
    case walnut
    case midnight
    case webs
    case blueprint

    var displayName: String {
        switch self {
        case .walnut: return "Walnut"
        case .midnight: return "Midnight"
        case .webs: return "Webs"
        case .blueprint: return "Blueprint"
        }
    }

    var isDark: Bool { self != .walnut }

    /// Midnight borrows the cover's colour; Webs commits to its own comic palette,
    /// because the point of it is the palette.
    var derivesAccentFromArtwork: Bool { self == .midnight }

    /// Fixed accent for themes that don't sample the artwork.
    var fixedAccent: Accent? {
        switch self {
        case .webs: return Accent(r: 226, g: 40, b: 48)
        case .blueprint: return Accent(r: 150, g: 200, b: 250)
        default: return nil
        }
    }

    /// Blueprint replaces the whole scene rather than restyling it, because line work
    /// shares no primitives with the photoreal path.
    var drawsAsLineWork: Bool { self == .blueprint }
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
