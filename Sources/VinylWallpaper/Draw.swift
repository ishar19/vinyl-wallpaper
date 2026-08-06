import AppKit
import CoreGraphics
import CoreText

// MARK: - Small drawing helpers

func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
    guard edge1 != edge0 else { return x < edge0 ? 0 : 1 }
    let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
    return t * t * (3 - 2 * t)
}

func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }

// MARK: - Deterministic value noise

func hashToUnit(_ n: Int) -> Double {
    var x = UInt64(bitPattern: Int64(n &* 747796405 &+ 2891336453))
    x ^= x >> 30; x = x &* 0xBF58476D1CE4E5B9
    x ^= x >> 27; x = x &* 0x94D049BB133111EB
    x ^= x >> 31
    return Double(x & 0xFFFFFF) / Double(0xFFFFFF)
}

func valueNoise(_ x: Double, seed: Int = 0) -> Double {
    let i = Int(floor(x))
    let f = x - floor(x)
    let u = f * f * (3 - 2 * f)
    return lerp(hashToUnit(i &+ seed &* 7919), hashToUnit(i &+ 1 &+ seed &* 7919), u)
}

func fbm(_ x: Double, octaves: Int = 4, seed: Int = 0) -> Double {
    var sum = 0.0, amp = 0.5, freq = 1.0, norm = 0.0
    for o in 0..<octaves {
        sum += amp * valueNoise(x * freq, seed: seed &+ o)
        norm += amp
        amp *= 0.5
        freq *= 2.07
    }
    return sum / norm
}

/// 2D value noise. The 1D helpers above suit linear grain; veining needs a field that
/// varies in both directions so it can be domain-warped.
func hashToUnit2(_ x: Int, _ y: Int) -> Double {
    hashToUnit((x &* 73856093) ^ (y &* 19349663))
}

func valueNoise2(_ x: Double, _ y: Double, seed: Int = 0) -> Double {
    let xi = Int(floor(x)), yi = Int(floor(y))
    let fx = x - floor(x), fy = y - floor(y)
    let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
    let s = seed &* 6151
    let a = hashToUnit2(xi, yi &+ s)
    let b = hashToUnit2(xi &+ 1, yi &+ s)
    let c = hashToUnit2(xi, yi &+ 1 &+ s)
    let d = hashToUnit2(xi &+ 1, yi &+ 1 &+ s)
    return lerp(lerp(a, b, ux), lerp(c, d, ux), uy)
}

func fbm2(_ x: Double, _ y: Double, octaves: Int = 4, seed: Int = 0) -> Double {
    var sum = 0.0, amp = 0.5, freq = 1.0, norm = 0.0
    for o in 0..<octaves {
        sum += amp * valueNoise2(x * freq, y * freq, seed: seed &+ o &* 17)
        norm += amp
        amp *= 0.5
        freq *= 2.03
    }
    return sum / norm
}

// MARK: - CGContext conveniences

extension CGContext {
    func withState(_ body: () -> Void) {
        saveGState()
        body()
        restoreGState()
    }

    func clearShadow() {
        setShadow(offset: .zero, blur: 0, color: nil)
    }

    func dropShadow(dx: CGFloat, dy: CGFloat, blur: CGFloat, alpha: Double) {
        setShadow(offset: CGSize(width: dx, height: dy), blur: blur,
                  color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha))
    }

    /// Axial gradient between arbitrary stops, drawn into the current clip.
    func axialGradient(from p0: CGPoint, to p1: CGPoint,
                       colors: [CGColor], locations: [CGFloat]) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: locations) else { return }
        drawLinearGradient(gradient, start: p0, end: p1,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func radialGradient(center: CGPoint, innerRadius: CGFloat, outerRadius: CGFloat,
                        colors: [CGColor], locations: [CGFloat]) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: locations) else { return }
        drawRadialGradient(gradient, startCenter: center, startRadius: innerRadius,
                           endCenter: center, endRadius: outerRadius,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Fills a rounded rectangle.
    func fillRoundedRect(_ rect: CGRect, radius: CGFloat, color: CGColor) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        setFillColor(color)
        addPath(path)
        fillPath()
    }

    func clipToRoundedRect(_ rect: CGRect, radius: CGFloat) {
        addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        clip()
    }

    func clipToCircle(center: CGPoint, radius: CGFloat) {
        addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2))
        clip()
    }

    func fillCircle(center: CGPoint, radius: CGFloat, color: CGColor) {
        setFillColor(color)
        fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                               width: radius * 2, height: radius * 2))
    }

    func strokeCircle(center: CGPoint, radius: CGFloat, width: CGFloat, color: CGColor) {
        setStrokeColor(color)
        setLineWidth(width)
        strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                 width: radius * 2, height: radius * 2))
    }

    /// Draws `image` filling `rect` while preserving aspect ratio (center-crop).
    func drawFilling(_ image: CGImage, in rect: CGRect) {
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        guard iw > 0, ih > 0 else { return }
        let scale = max(rect.width / iw, rect.height / ih)
        let w = iw * scale, h = ih * scale
        let target = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        withState {
            addRect(rect)
            clip()
            draw(image, in: target)
        }
    }

    enum TextAlign { case center, left, right }

    /// `maxWidth` shrinks the type to fit (down to 62% of `size`) before falling back to
    /// truncation — a long lyric should get smaller, not lose its ending.
    func drawText(_ string: String, centeredAt point: CGPoint, size: CGFloat,
                  weight: NSFont.Weight = .regular, color: CGColor, kern: CGFloat = 0,
                  maxWidth: CGFloat? = nil, monospaced: Bool = false, serif: Bool = false,
                  align: TextAlign = .center, fontName: String? = nil) {
        func makeLine(_ text: String, _ pointSize: CGFloat) -> CTLine {
            var font = monospaced
                ? NSFont.monospacedSystemFont(ofSize: pointSize, weight: weight)
                : NSFont.systemFont(ofSize: pointSize, weight: weight)
            if serif, let descriptor = font.fontDescriptor.withDesign(.serif),
               let serifFont = NSFont(descriptor: descriptor, size: pointSize) {
                font = serifFont
            }
            // A chosen font wins over the theme's face, but only if it still resolves —
            // fonts can be uninstalled after being picked.
            if let fontName, let chosen = NSFont(name: fontName, size: pointSize) {
                font = chosen
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(cgColor: color) ?? .white,
                .kern: kern,
            ]
            return CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: attrs))
        }

        var pointSize = size
        var line = makeLine(string, pointSize)

        if let maxWidth {
            var width = CTLineGetBoundsWithOptions(line, .useOpticalBounds).width
            // Try progressively smaller type first.
            while width > maxWidth, pointSize > size * 0.62 {
                pointSize *= 0.94
                line = makeLine(string, pointSize)
                width = CTLineGetBoundsWithOptions(line, .useOpticalBounds).width
            }
            // Still too long: trim from the end and ellipsize.
            if width > maxWidth {
                var text = string
                while text.count > 4, width > maxWidth {
                    text = String(text.dropLast(2))
                    line = makeLine(text + "…", pointSize)
                    width = CTLineGetBoundsWithOptions(line, .useOpticalBounds).width
                }
            }
        }

        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        let dx: CGFloat
        switch align {
        case .center: dx = -bounds.width / 2
        case .left: dx = 0
        case .right: dx = -bounds.width
        }
        withState {
            textPosition = CGPoint(x: point.x + dx - bounds.minX,
                                   y: point.y - bounds.height / 2 - bounds.minY)
            CTLineDraw(line, self)
        }
    }
}

/// Flattens a cubic bezier into evenly-spaced points.
func bezierPoints(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p1: CGPoint,
                  steps: Int) -> [CGPoint] {
    (0...steps).map { i in
        let t = CGFloat(i) / CGFloat(steps)
        let m = 1 - t
        let a = m * m * m, b = 3 * m * m * t, c = 3 * m * t * t, d = t * t * t
        return CGPoint(x: a * p0.x + b * c1.x + c * c2.x + d * p1.x,
                       y: a * p0.y + b * c1.y + c * c2.y + d * p1.y)
    }
}

extension CGContext {
    /// A dashed run between two points — construction lines on a drawing.
    func dashedLine(from a: CGPoint, to b: CGPoint, width: CGFloat,
                    dash: CGFloat, color: CGColor) {
        withState {
            setStrokeColor(color)
            setLineWidth(width)
            setLineDash(phase: 0, lengths: [dash, dash * 0.7])
            move(to: a)
            addLine(to: b)
            strokePath()
        }
    }

    func dashedCircle(center: CGPoint, radius: CGFloat, width: CGFloat,
                      dash: CGFloat, color: CGColor) {
        withState {
            setStrokeColor(color)
            setLineWidth(width)
            setLineDash(phase: 0, lengths: [dash, dash * 0.7])
            addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                  width: radius * 2, height: radius * 2))
            strokePath()
        }
    }

    /// Centre mark: the dash-dot cross that sits on every circular feature.
    func centreMark(at c: CGPoint, size: CGFloat, width: CGFloat, color: CGColor) {
        withState {
            setStrokeColor(color)
            setLineWidth(width)
            setLineDash(phase: 0, lengths: [size * 0.34, size * 0.13, size * 0.06, size * 0.13])
            move(to: CGPoint(x: c.x - size, y: c.y)); addLine(to: CGPoint(x: c.x + size, y: c.y))
            move(to: CGPoint(x: c.x, y: c.y - size)); addLine(to: CGPoint(x: c.x, y: c.y + size))
            strokePath()
        }
    }

    func arrowHead(at tip: CGPoint, pointing direction: CGPoint, size: CGFloat, color: CGColor) {
        let d = direction.normalized
        let back = tip - d * size
        let side = d.perpendicular * (size * 0.34)
        withState {
            setFillColor(color)
            move(to: tip)
            addLine(to: back + side)
            addLine(to: back - side)
            closePath()
            fillPath()
        }
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, s: CGFloat) -> CGPoint { CGPoint(x: a.x * s, y: a.y * s) }

    var length: CGFloat { sqrt(x * x + y * y) }
    var normalized: CGPoint { let l = length; return l > 0 ? CGPoint(x: x / l, y: y / l) : .zero }
    var perpendicular: CGPoint { CGPoint(x: -y, y: x) }

    static func polar(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
        let r = degrees * .pi / 180
        return CGPoint(x: cos(r) * radius, y: sin(r) * radius)
    }

    func angleDegrees() -> CGFloat { atan2(y, x) * 180 / .pi }
}
