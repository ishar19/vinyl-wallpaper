import AppKit
import CoreGraphics

/// The Noir theme is a monochrome *photograph* of the scene rather than a restyling of it,
/// which is why it works differently from the palette themes: the ordinary warm scene is
/// drawn first, then toned to silver, then lit.
///
/// The signature noir image is hard venetian-blind light falling across everything — desk,
/// sleeve, deck and record alike. That has to be a separate pass above the whole scene:
/// baking it into the record would make the bars rotate with the platter, and baking it
/// into the backdrop alone would leave them stopping dead at the record's edge.
extension VinylRenderer {

    /// Converts a rendered layer to toned monochrome, preserving alpha so the record and
    /// arm layers keep their transparent surrounds.
    func noirTone(_ image: CGImage) -> CGImage? {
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
        for i in stride(from: 0, to: h * bpr, by: 4) {
            let a = Double(px[i + 3])
            guard a > 0 else { continue }
            // Unpremultiply before doing tonal work, or dark edges skew the luminance.
            let inv = 255 / a
            let r = Double(px[i]) * inv, g = Double(px[i + 1]) * inv, b = Double(px[i + 2]) * inv

            var l = (0.28 * r + 0.62 * g + 0.10 * b) / 255
            // Hard S-curve: noir lives in crushed blacks and hot highlights.
            l = clamp01((l - 0.47) * 1.34 + 0.44)
            l = l * l * (3 - 2 * l) * 0.40 + l * 0.60

            // Split tone — cool silver shadows, warm highlights. This is what separates a
            // photograph from a greyscale conversion.
            let swing = (l - 0.5) * 2
            let outR = clamp01(l * (1 + 0.055 * swing)) * 255
            let outG = clamp01(l * (1 + 0.010 * swing)) * 255
            let outB = clamp01(l * (1 - 0.045 * swing)) * 255

            let pre = a / 255
            px[i] = UInt8(min(max(outR * pre, 0), 255))
            px[i + 1] = UInt8(min(max(outG * pre, 0), 255))
            px[i + 2] = UInt8(min(max(outB * pre, 0), 255))
        }
        return ctx.makeImage()
    }

    /// The lighting pass: hard blind shadows, a tungsten key light, film grain and a heavy
    /// vignette, as one translucent sheet laid over the finished scene.
    ///
    /// It carries both darkening and brightening in a single normal-blended image — black
    /// pixels with alpha in the shadow bars, warm-white pixels with alpha in the lit ones —
    /// which is why the values are written premultiplied.
    func renderNoirLight(pixelSize: CGSize, scene: Scene) -> CGImage? {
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

        let px = buffer.assumingMemoryBound(to: UInt8.self)
        let fw = Double(w), fh = Double(h)
        let aspect = fw / fh

        // Blinds: steeper and much harder-edged than the walnut desk's soft daylight.
        // Narrow slats, and more shadow than light — light through blinds that are mostly
        // closed, which is the noir image.
        let period = 0.118
        let blindSin = 0.965, blindCos = 0.262

        // Key light off the upper left, as though from a window just out of frame.
        let keyX = 0.20, keyY = 0.92

        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bpr
            for x in 0..<w {
                let u = Double(x) / fw

                // --- blind bars ---
                let s = (u * blindSin - (Double(y) / fw) * blindCos) / period
                let t = s - floor(s)
                let d = abs(t - 0.5)
                // Narrow transition = hard shadow edge.
                let inShadow = smoothstep(0.155, 0.215, d)
                // Slight waver so the slats don't look machined.
                let waver = (fbm(v * 5 + u * 2, octaves: 2, seed: 55) - 0.5) * 0.05
                let shadow = clamp01(inShadow + waver)

                // --- key light falloff ---
                let kx = (u - keyX) * aspect, ky = v - keyY
                let keyDist = sqrt(kx * kx + ky * ky)
                let key = pow(1 - clamp01(keyDist / 1.45), 2.0)

                // --- vignette, applied over the whole frame ---
                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                let rad = sqrt(vx * vx * 0.88 + vy * vy)
                let vignette = smoothstep(0.38, 1.32, rad)

                // Positive lifts, negative darkens.
                var light = key * (1 - shadow) * 0.13
                light -= shadow * (0.44 + 0.16 * (1 - key))
                light -= vignette * 0.42
                // Film grain, coarser than the dithers elsewhere because it should read.
                light += (hashToUnit(y &* 9176 &+ x) - 0.5) * 0.075

                let o = row + x * 4
                if light >= 0 {
                    let alpha = clamp01(light)
                    // Tungsten, not white.
                    o[0] = UInt8(min(255 * alpha, 255))
                    o[1] = UInt8(min(244 * alpha, 255))
                    o[2] = UInt8(min(214 * alpha, 255))
                    o[3] = UInt8(min(alpha * 255, 255))
                } else {
                    let alpha = clamp01(-light)
                    o[0] = 0; o[1] = 0
                    // A touch of blue left in the shadows keeps them from going flat black.
                    o[2] = UInt8(min(10 * alpha, 255))
                    o[3] = UInt8(min(alpha * 255, 255))
                }
            }
        }
        return ctx.makeImage()
    }
}
