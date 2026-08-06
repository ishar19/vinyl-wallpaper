import AppKit
import CoreGraphics

/// A personal cassette player with headphones beside it. The tape mechanism is shared with
/// the deck — same conserved-area spools, same per-reel speeds — so only the body, the keys
/// and the headphones are new.
extension VinylRenderer {

    struct WalkmanLayout {
        var body: CGRect
        var window: CGRect
        var label: CGRect
        var leftHub: CGPoint
        var rightHub: CGPoint
        var hubRadius: CGFloat
        var maxTapeRadius: CGFloat
        var keys: CGRect
        var jack: CGPoint
        /// Headphones lie flat beside the player: two cups joined by a band.
        var leftCup: CGPoint
        var rightCup: CGPoint
        var cupRadius: CGFloat
    }

    func walkmanLayout(_ scene: Scene) -> WalkmanLayout {
        let p = scene.plinth
        // No plinth is drawn for this medium, so the player can use the whole area: it takes
        // the right, with the headphones resting to its left.
        let bodyW = p.width * 0.58
        let bodyH = bodyW / 1.20
        let body = CGRect(x: p.maxX - p.width * 0.02 - bodyW,
                          y: p.midY - bodyH / 2 + p.height * 0.11,
                          width: bodyW, height: bodyH).integral

        // Window over the cassette, keys in the strip beneath it.
        let window = CGRect(x: body.minX + bodyW * 0.085, y: body.minY + bodyH * 0.30,
                            width: bodyW * 0.83, height: bodyH * 0.55)
        let label = CGRect(x: window.minX + window.width * 0.05,
                           y: window.midY + window.height * 0.06,
                           width: window.width * 0.90, height: window.height * 0.38)
        let hubY = window.minY + window.height * 0.31
        let maxTape = window.height * 0.27

        // Cups deliberately large against the span between them. The first pass had small
        // cups on a wide thin band and the whole thing read as a pair of sunglasses.
        let cupR = bodyW * 0.245
        let cupY = p.minY + p.height * 0.26
        return WalkmanLayout(
            body: body,
            window: window,
            label: label,
            leftHub: CGPoint(x: window.midX - window.width * 0.22, y: hubY),
            rightHub: CGPoint(x: window.midX + window.width * 0.22, y: hubY),
            hubRadius: maxTape * 0.38,
            maxTapeRadius: maxTape,
            keys: CGRect(x: body.minX + bodyW * 0.085, y: body.minY + bodyH * 0.075,
                         width: bodyW * 0.83, height: bodyH * 0.155),
            jack: CGPoint(x: body.minX + bodyW * 0.04, y: body.minY + bodyH * 0.62),
            // Level with each other: headphones lying flat are symmetric, and offsetting
            // one cup made the band read as a lopsided loop.
            leftCup: CGPoint(x: p.minX + p.width * 0.10, y: cupY),
            rightCup: CGPoint(x: p.minX + p.width * 0.10 + cupR * 3.0, y: cupY),
            cupRadius: cupR
        )
    }

    // MARK: Player body

    func drawWalkman(_ ctx: CGContext, _ scene: Scene, artwork: CGImage,
                     options: RenderOptions) {
        let dark = options.theme.isDark
        let l = walkmanLayout(scene)
        let body = l.body
        let corner = body.height * 0.075

        drawHeadphones(ctx, l, options: options)

        // Brushed aluminium shell.
        ctx.withState {
            ctx.dropShadow(dx: body.width * 0.010, dy: -body.height * 0.026,
                           blur: body.height * 0.075, alpha: dark ? 0.72 : 0.48)
            ctx.fillRoundedRect(body, radius: corner,
                                color: dark ? rgb(58, 60, 66) : rgb(198, 200, 206))
        }
        ctx.withState {
            ctx.clipToRoundedRect(body, radius: corner)
            ctx.axialGradient(from: CGPoint(x: body.minX, y: body.maxY),
                              to: CGPoint(x: body.maxX, y: body.minY),
                              colors: dark
                                  ? [rgb(104, 108, 118), rgb(62, 64, 72), rgb(40, 42, 48)]
                                  : [rgb(246, 247, 250), rgb(196, 199, 206), rgb(150, 153, 162)],
                              locations: [0, 0.45, 1])
            // Fine brushing along the shell.
            for i in 0..<70 {
                let y = body.minY + body.height * (Double(i) / 70)
                ctx.setStrokeColor(rgb(255, 255, 255, 0.030))
                ctx.setLineWidth(max(1, body.height * 0.0022))
                ctx.move(to: CGPoint(x: body.minX, y: y))
                ctx.addLine(to: CGPoint(x: body.maxX, y: y))
                ctx.strokePath()
            }
        }
        ctx.setStrokeColor(rgb(255, 255, 255, dark ? 0.18 : 0.55))
        ctx.setLineWidth(max(1, body.height * 0.005))
        ctx.addPath(CGPath(roundedRect: body, cornerWidth: corner, cornerHeight: corner,
                           transform: nil))
        ctx.strokePath()

        // Brand strip along the top, in the accent so each theme tints it.
        let strip = CGRect(x: body.minX + body.width * 0.085, y: body.maxY - body.height * 0.135,
                           width: body.width * 0.30, height: body.height * 0.055)
        ctx.fillRoundedRect(strip, radius: strip.height * 0.3,
                            color: options.accent.scaled(0.9).cg(0.85))
        ctx.drawText("WALKMAC", centeredAt: CGPoint(x: strip.midX, y: strip.midY),
                     size: strip.height * 0.62, weight: .bold,
                     color: rgb(255, 255, 255, 0.92), kern: strip.height * 0.08)

        // Headphone jack.
        ctx.fillCircle(center: l.jack, radius: body.height * 0.030, color: rgb(30, 30, 34))
        ctx.strokeCircle(center: l.jack, radius: body.height * 0.030,
                         width: max(1, body.height * 0.006), color: rgb(150, 152, 160, 0.7))

        drawWalkmanWindow(ctx, l, artwork: artwork, options: options, below: true)
        drawWalkmanKeys(ctx, l, options: options)
    }

    /// The window cavity and, on the second pass, the glass over it.
    func drawWalkmanWindow(_ ctx: CGContext, _ l: WalkmanLayout, artwork: CGImage?,
                           options: RenderOptions, below: Bool) {
        let window = l.window
        let corner = window.height * 0.10
        if below {
            ctx.withState {
                ctx.clipToRoundedRect(window, radius: corner)
                ctx.setFillColor(rgb(20, 19, 24))
                ctx.fill(window)
            }
            // The cassette's own label, seen through the window.
            if let artwork {
                ctx.withState {
                    ctx.addRect(l.label)
                    ctx.clip()
                    ctx.setFillColor(rgb(244, 240, 230))
                    ctx.fill(l.label)
                    ctx.drawFilling(artwork, in: l.label)
                    ctx.setFillColor(rgb(255, 252, 244, 0.10))
                    ctx.fill(l.label)
                }
                ctx.setStrokeColor(rgb(90, 84, 74, 0.4))
                ctx.setLineWidth(max(1, l.label.height * 0.02))
                ctx.stroke(l.label)
            }
        } else {
            ctx.withState {
                ctx.clipToRoundedRect(window, radius: corner)
                ctx.radialGradient(center: CGPoint(x: window.midX, y: window.midY),
                                   innerRadius: window.height * 0.25,
                                   outerRadius: window.width * 0.60,
                                   colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.52)],
                                   locations: [0, 1])
                ctx.axialGradient(from: CGPoint(x: window.minX, y: window.maxY),
                                  to: CGPoint(x: window.midX, y: window.minY),
                                  colors: [rgb(255, 255, 255, 0.20), rgb(255, 255, 255, 0.0)],
                                  locations: [0, 1])
            }
            ctx.setStrokeColor(rgb(0, 0, 0, 0.5))
            ctx.setLineWidth(max(1, window.height * 0.022))
            ctx.addPath(CGPath(roundedRect: window, cornerWidth: corner, cornerHeight: corner,
                               transform: nil))
            ctx.strokePath()
        }
    }

    /// The chunky piano keys along the bottom. Play takes the accent, as the orange key did
    /// on the machine everyone pictures.
    private func drawWalkmanKeys(_ ctx: CGContext, _ l: WalkmanLayout,
                                 options: RenderOptions) {
        let row = l.keys
        let count = 5
        let gap = row.width * 0.022
        let keyW = (row.width - gap * CGFloat(count - 1)) / CGFloat(count)
        let dark = options.theme.isDark

        for i in 0..<count {
            let rect = CGRect(x: row.minX + CGFloat(i) * (keyW + gap), y: row.minY,
                              width: keyW, height: row.height)
            let radius = rect.height * 0.18
            let lit = i == 1
            ctx.withState {
                ctx.dropShadow(dx: 0, dy: -rect.height * 0.10, blur: rect.height * 0.2,
                               alpha: 0.4)
                ctx.fillRoundedRect(rect, radius: radius,
                                    color: lit ? options.accent.scaled(0.85).cg(1)
                                               : (dark ? rgb(52, 54, 60) : rgb(78, 80, 88)))
            }
            ctx.withState {
                ctx.clipToRoundedRect(rect, radius: radius)
                ctx.axialGradient(from: CGPoint(x: 0, y: rect.maxY),
                                  to: CGPoint(x: 0, y: rect.minY),
                                  colors: [rgb(255, 255, 255, 0.30), rgb(0, 0, 0, 0.28)],
                                  locations: [0, 1])
            }
            // Symbols, in deck order: rewind, play, fast-forward, pause, stop.
            let cx = rect.midX, cy = rect.midY, g = rect.height * 0.24
            ctx.setFillColor(rgb(250, 250, 252, 0.92))
            func wedge(_ ox: CGFloat, _ dir: CGFloat, _ scale: CGFloat) {
                ctx.move(to: CGPoint(x: ox - dir * scale * 0.45, y: cy + scale * 0.60))
                ctx.addLine(to: CGPoint(x: ox - dir * scale * 0.45, y: cy - scale * 0.60))
                ctx.addLine(to: CGPoint(x: ox + dir * scale * 0.60, y: cy))
                ctx.closePath()
            }
            switch i {
            case 0, 2:
                let dir: CGFloat = i == 0 ? -1 : 1
                wedge(cx - dir * g * 0.42, dir, g)
                wedge(cx + dir * g * 0.42, dir, g)
                ctx.fillPath()
            case 1:
                wedge(cx, 1, g * 1.1)
                ctx.fillPath()
            case 3:
                ctx.fill(CGRect(x: cx - g * 0.44, y: cy - g * 0.55,
                                width: g * 0.32, height: g * 1.1))
                ctx.fill(CGRect(x: cx + g * 0.12, y: cy - g * 0.55,
                                width: g * 0.32, height: g * 1.1))
            default:
                ctx.fill(CGRect(x: cx - g * 0.46, y: cy - g * 0.46,
                                width: g * 0.92, height: g * 0.92))
            }
        }
    }

    // MARK: Headphones

    /// Lying flat beside the player: a sprung metal band between two foam-padded cups, with
    /// the lead curling back to the jack.
    private func drawHeadphones(_ ctx: CGContext, _ l: WalkmanLayout,
                                options: RenderOptions) {
        let dark = options.theme.isDark
        let r = l.cupRadius
        let mid = CGPoint(x: (l.leftCup.x + l.rightCup.x) / 2, y: l.leftCup.y)
        let span = l.rightCup.x - l.leftCup.x
        let bandR = span / 2

        // The band is the upper half of a circle whose diameter is the span between the
        // cups. Building it from an explicit arc rather than a guessed curve is what stops
        // it reading as a narrow loop — a bowed quad curve taller than its span looks wrong.
        let band = CGMutablePath()
        band.addArc(center: mid, radius: bandR, startAngle: 0, endAngle: .pi, clockwise: false)

        ctx.withState {
            ctx.setShadow(offset: CGSize(width: r * 0.10, height: -r * 0.18),
                          blur: r * 0.30, color: rgb(0, 0, 0, 0.48))
            ctx.setLineCap(.round)
            ctx.setLineWidth(r * 0.30)
            ctx.setStrokeColor(dark ? rgb(126, 130, 138) : rgb(172, 176, 184))
            ctx.addPath(band)
            ctx.strokePath()
        }
        // Padded section over the crown, drawn *along the same arc* so it sits on the band
        // instead of floating above it — which is exactly what went wrong first time.
        ctx.withState {
            let crown = CGMutablePath()
            crown.addArc(center: mid, radius: bandR,
                         startAngle: .pi * 0.30, endAngle: .pi * 0.70, clockwise: false)
            ctx.setLineCap(.round)
            ctx.setLineWidth(r * 0.46)
            ctx.setStrokeColor(dark ? rgb(34, 34, 40) : rgb(44, 44, 50))
            ctx.addPath(crown)
            ctx.strokePath()
            // Sheen along the crown.
            ctx.setLineWidth(r * 0.09)
            ctx.setStrokeColor(rgb(255, 255, 255, 0.22))
            let sheen = CGMutablePath()
            sheen.addArc(center: mid, radius: bandR + r * 0.13,
                         startAngle: .pi * 0.34, endAngle: .pi * 0.66, clockwise: false)
            ctx.addPath(sheen)
            ctx.strokePath()
        }
        // Metal highlight along the exposed band.
        ctx.withState {
            ctx.setLineCap(.round)
            ctx.setLineWidth(r * 0.07)
            ctx.setStrokeColor(rgb(255, 255, 255, 0.42))
            let hi = CGMutablePath()
            hi.addArc(center: mid, radius: bandR + r * 0.09,
                      startAngle: .pi * 0.04, endAngle: .pi * 0.96, clockwise: false)
            ctx.addPath(hi)
            ctx.strokePath()
        }

        // Lead: down from the left cup, then across to the jack on the body's left edge.
        ctx.withState {
            ctx.setLineCap(.round)
            ctx.setLineWidth(r * 0.075)
            ctx.setStrokeColor(dark ? rgb(26, 26, 30, 0.95) : rgb(44, 44, 50, 0.92))
            let lead = CGMutablePath()
            lead.move(to: CGPoint(x: l.rightCup.x + r * 0.55, y: l.rightCup.y - r * 0.55))
            lead.addCurve(to: l.jack,
                          control1: CGPoint(x: l.rightCup.x + r * 1.9,
                                            y: l.rightCup.y - r * 1.5),
                          control2: CGPoint(x: l.jack.x - r * 1.6, y: l.jack.y - r * 1.1))
            ctx.addPath(lead)
            ctx.strokePath()
        }

        for cup in [l.leftCup, l.rightCup] {
            // Yoke: the short stem joining band to cup.
            ctx.withState {
                ctx.setLineCap(.round)
                ctx.setLineWidth(r * 0.20)
                ctx.setStrokeColor(dark ? rgb(112, 116, 124) : rgb(152, 156, 164))
                ctx.move(to: CGPoint(x: cup.x, y: cup.y + r * 0.30))
                ctx.addLine(to: CGPoint(x: cup.x, y: cup.y + r * 1.05))
                ctx.strokePath()
            }
            // Cup shell.
            ctx.withState {
                ctx.dropShadow(dx: r * 0.12, dy: -r * 0.20, blur: r * 0.34, alpha: 0.5)
                ctx.fillCircle(center: cup, radius: r,
                               color: dark ? rgb(44, 44, 50) : rgb(64, 64, 70))
            }
            ctx.withState {
                ctx.clipToCircle(center: cup, radius: r)
                ctx.axialGradient(from: CGPoint(x: cup.x - r, y: cup.y + r),
                                  to: CGPoint(x: cup.x + r, y: cup.y - r),
                                  colors: [rgb(122, 124, 132), rgb(58, 58, 64), rgb(34, 34, 40)],
                                  locations: [0, 0.5, 1])
            }
            // Foam pad — the orange everyone remembers.
            ctx.fillCircle(center: cup, radius: r * 0.72, color: rgb(226, 104, 42))
            ctx.withState {
                ctx.clipToCircle(center: cup, radius: r * 0.72)
                ctx.radialGradient(center: CGPoint(x: cup.x - r * 0.2, y: cup.y + r * 0.2),
                                   innerRadius: 0, outerRadius: r * 0.9,
                                   colors: [rgb(248, 146, 78), rgb(214, 92, 32),
                                            rgb(166, 66, 20)],
                                   locations: [0, 0.55, 1])
                for i in 0..<80 {
                    let a = hashToUnit(i &* 37) * 360
                    let d = sqrt(hashToUnit(i &* 71)) * r * 0.70
                    let pt = cup + CGPoint.polar(d, CGFloat(a))
                    ctx.setFillColor(rgb(0, 0, 0, 0.10))
                    ctx.fillEllipse(in: CGRect(x: pt.x, y: pt.y,
                                               width: r * 0.045, height: r * 0.045))
                }
            }
            ctx.strokeCircle(center: cup, radius: r * 0.72, width: max(1, r * 0.045),
                             color: rgb(24, 20, 18, 0.45))
            ctx.strokeCircle(center: cup, radius: r, width: max(1, r * 0.05),
                             color: rgb(255, 255, 255, 0.22))
        }
    }
}
