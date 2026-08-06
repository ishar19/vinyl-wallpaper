import AppKit
import CoreGraphics

/// What the album is playing on. Orthogonal to `Theme`, which styles the surroundings.
enum Medium: String, CaseIterable {
    case vinyl
    case cassette
    case walkman

    var displayName: String {
        switch self {
        case .vinyl: return "Vinyl"
        case .cassette: return "Cassette deck"
        case .walkman: return "Walkman"
        }
    }

    /// Both tape media share the spool machinery; only the body around them differs.
    var isTape: Bool { self == .cassette || self == .walkman }
}

/// A cassette in a deck. The reels are the point of it: the supply spool empties into the
/// take-up spool, so the tape itself shows how far through the track you are — a more direct
/// reading than the tonearm gives.
extension VinylRenderer {

    struct CassetteLayout {
        var shell: CGRect
        var label: CGRect
        var window: CGRect
        var leftHub: CGPoint
        var rightHub: CGPoint
        var hubRadius: CGFloat
        var maxTapeRadius: CGFloat
    }

    func cassetteLayout(_ scene: Scene) -> CassetteLayout {
        let deck = scene.plinth
        // A cassette is close to 1.62:1 — near enough to the golden ratio that it looks
        // right at any size.
        let width = deck.width * 0.80
        let height = width / 1.62
        let shell = CGRect(x: deck.midX - width / 2, y: deck.midY - height / 2,
                           width: width, height: height).integral

        // Everything below is proportioned against the shell *height*, including the
        // spools. Sizing the window off the width while the reels also scaled with it meant
        // a full spool was simply taller than the window it sits in, and it spilled over the
        // label.
        let label = CGRect(x: shell.minX + width * 0.055, y: shell.minY + height * 0.545,
                           width: width * 0.89, height: height * 0.385)
        let window = CGRect(x: shell.minX + width * 0.135, y: shell.minY + height * 0.075,
                            width: width * 0.73, height: height * 0.415)
        let hubY = window.midY
        let maxTape = height * 0.192
        return CassetteLayout(
            shell: shell,
            label: label,
            window: window,
            leftHub: CGPoint(x: shell.midX - height * 0.332, y: hubY),
            rightHub: CGPoint(x: shell.midX + height * 0.332, y: hubY),
            hubRadius: height * 0.076,
            maxTapeRadius: maxTape
        )
    }

    /// Tape radii for a given progress. Total tape length is fixed, so the wound *area* is
    /// conserved between the two spools — which is why the radii move as square roots and
    /// the supply reel appears to shrink slowly at first and then quickly.
    func tapeRadii(hub: CGFloat, maxTape: CGFloat, progress: Double)
        -> (supply: CGFloat, takeUp: CGFloat) {
        let r0 = hub * 1.06
        let span = maxTape * maxTape - r0 * r0
        let p = CGFloat(clamp01(progress))
        return (supply: sqrt(r0 * r0 + (1 - p) * span),
                takeUp: sqrt(r0 * r0 + p * span))
    }

    func tapeRadii(_ layout: CassetteLayout, progress: Double)
        -> (supply: CGFloat, takeUp: CGFloat) {
        tapeRadii(hub: layout.hubRadius, maxTape: layout.maxTapeRadius, progress: progress)
    }

    /// Constant linear tape speed means angular speed goes inversely with radius, so a full
    /// spool turns slowly and an empty one races. This is the detail that sells the reels.
    func reelSecondsPerTurn(maxTape: CGFloat, radius: CGFloat) -> Double {
        let reference = 2.6                     // seconds per turn at a full spool
        return max(0.55, reference * Double(radius / maxTape))
    }

    func reelSecondsPerTurn(_ layout: CassetteLayout, radius: CGFloat) -> Double {
        reelSecondsPerTurn(maxTape: layout.maxTapeRadius, radius: radius)
    }

    // MARK: Deck body and shell

    func drawCassetteDeck(_ ctx: CGContext, _ scene: Scene, artwork: CGImage,
                          options: RenderOptions) {
        let dark = options.theme.isDark
        let layout = cassetteLayout(scene)
        let shell = layout.shell
        let corner = shell.height * 0.055

        // Recessed bay in the deck, so the cassette reads as loaded rather than resting.
        let bay = shell.insetBy(dx: -shell.width * 0.030, dy: -shell.height * 0.055)
        ctx.withState {
            ctx.clipToRoundedRect(bay, radius: corner * 1.3)
            ctx.setFillColor(dark ? rgb(14, 14, 17) : rgb(176, 170, 158))
            ctx.fill(bay)
            ctx.radialGradient(center: CGPoint(x: bay.midX, y: bay.midY),
                               innerRadius: bay.height * 0.35, outerRadius: bay.width * 0.62,
                               colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.34)],
                               locations: [0, 1])
        }
        ctx.strokeCircle(center: .zero, radius: 0, width: 0, color: rgb(0, 0, 0, 0))

        // The shell: translucent smoke-grey plastic.
        ctx.withState {
            ctx.dropShadow(dx: shell.width * 0.004, dy: -shell.height * 0.016,
                           blur: shell.height * 0.05, alpha: dark ? 0.7 : 0.45)
            ctx.fillRoundedRect(shell, radius: corner, color: rgb(48, 46, 52))
        }
        ctx.withState {
            ctx.clipToRoundedRect(shell, radius: corner)
            ctx.axialGradient(from: CGPoint(x: shell.minX, y: shell.maxY),
                              to: CGPoint(x: shell.maxX, y: shell.minY),
                              colors: [rgb(96, 94, 104, 0.95), rgb(58, 56, 64),
                                       rgb(40, 38, 44), rgb(30, 28, 34)],
                              locations: [0, 0.35, 0.72, 1])
            // Moulding ribs, the shallow ridges down a real shell.
            for i in 0..<7 {
                let x = shell.minX + shell.width * (0.10 + Double(i) * 0.132)
                ctx.setFillColor(rgb(255, 255, 255, 0.045))
                ctx.fill(CGRect(x: x, y: shell.minY + shell.height * 0.055,
                                width: shell.width * 0.006, height: shell.height * 0.055))
            }
        }
        ctx.setStrokeColor(rgb(255, 255, 255, 0.20))
        ctx.setLineWidth(max(1, shell.height * 0.004))
        ctx.addPath(CGPath(roundedRect: shell, cornerWidth: corner, cornerHeight: corner,
                           transform: nil))
        ctx.strokePath()

        // Five screws: four corners and one between the hubs, as on the real thing.
        let screwR = shell.height * 0.017
        for point in [CGPoint(x: shell.minX + shell.width * 0.035,
                              y: shell.minY + shell.height * 0.065),
                      CGPoint(x: shell.maxX - shell.width * 0.035,
                              y: shell.minY + shell.height * 0.065),
                      CGPoint(x: shell.minX + shell.width * 0.035,
                              y: shell.maxY - shell.height * 0.065),
                      CGPoint(x: shell.maxX - shell.width * 0.035,
                              y: shell.maxY - shell.height * 0.065),
                      CGPoint(x: shell.midX, y: shell.minY + shell.height * 0.075)] {
            ctx.fillCircle(center: point, radius: screwR, color: rgb(24, 23, 27))
            ctx.fillCircle(center: point + CGPoint(x: -screwR * 0.22, y: screwR * 0.22),
                           radius: screwR * 0.55, color: rgb(120, 118, 128, 0.55))
        }

        drawCassetteLabel(ctx, layout: layout, artwork: artwork, options: options)
    }

    private func drawCassetteLabel(_ ctx: CGContext, layout: CassetteLayout,
                                   artwork: CGImage, options: RenderOptions) {
        let label = layout.label
        ctx.withState {
            ctx.dropShadow(dx: 0, dy: -label.height * 0.02, blur: label.height * 0.05,
                           alpha: 0.35)
            ctx.setFillColor(rgb(246, 242, 232))
            ctx.fill(label)
        }
        ctx.withState {
            ctx.addRect(label)
            ctx.clip()
            ctx.drawFilling(artwork, in: label)
            // Paper, not screen: knock the cover back the way the record label is.
            ctx.setFillColor(rgb(255, 252, 244, 0.10))
            ctx.fill(label)
        }
        // Ruled lines along the bottom of the label, where a track list would be written.
        ctx.withState {
            ctx.setStrokeColor(rgb(255, 255, 255, 0.22))
            ctx.setLineWidth(max(1, label.height * 0.008))
            for i in 0..<2 {
                let y = label.minY + label.height * (0.16 + Double(i) * 0.15)
                ctx.move(to: CGPoint(x: label.minX + label.width * 0.06, y: y))
                ctx.addLine(to: CGPoint(x: label.maxX - label.width * 0.06, y: y))
            }
            ctx.strokePath()
        }
        ctx.setStrokeColor(rgb(90, 84, 74, 0.35))
        ctx.setLineWidth(max(1, label.height * 0.006))
        ctx.stroke(label)

        // Side marker, as on a real inlay.
        ctx.drawText("A", centeredAt: CGPoint(x: label.minX + label.width * 0.030,
                                              y: label.maxY - label.height * 0.15),
                     size: label.height * 0.19, weight: .bold,
                     color: rgb(40, 36, 30, 0.60))
    }

    /// The tape window: the dark cavity the spools turn inside. Drawn after the reels so its
    /// inner shadow falls over them.
    func drawCassetteWindow(_ ctx: CGContext, _ scene: Scene, below: Bool) {
        let layout = cassetteLayout(scene)
        let window = layout.window
        let corner = window.height * 0.16
        if below {
            ctx.withState {
                ctx.clipToRoundedRect(window, radius: corner)
                ctx.setFillColor(rgb(18, 17, 21))
                ctx.fill(window)
            }
        } else {
            ctx.withState {
                ctx.clipToRoundedRect(window, radius: corner)
                // Inner shadow, so the spools sit down inside the shell.
                ctx.radialGradient(center: CGPoint(x: window.midX, y: window.midY),
                                   innerRadius: window.height * 0.30,
                                   outerRadius: window.width * 0.56,
                                   colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.55)],
                                   locations: [0, 1])
                // A glint on the window plastic.
                ctx.axialGradient(from: CGPoint(x: window.minX, y: window.maxY),
                                  to: CGPoint(x: window.midX, y: window.minY),
                                  colors: [rgb(255, 255, 255, 0.16), rgb(255, 255, 255, 0.0)],
                                  locations: [0, 1])
            }
            ctx.setStrokeColor(rgb(0, 0, 0, 0.55))
            ctx.setLineWidth(max(1, window.height * 0.030))
            ctx.addPath(CGPath(roundedRect: window, cornerWidth: corner, cornerHeight: corner,
                               transform: nil))
            ctx.strokePath()
        }
    }

    // MARK: Reels

    /// One spool, drawn centred in a fixed-size square so the layer's frame never changes as
    /// the tape winds on — only its contents. The hub teeth are what make rotation legible;
    /// a plain annulus turning is invisible.
    func renderReel(_ scene: Scene, tapeRadius: CGFloat) -> (image: CGImage, frame: CGRect)? {
        let layout = cassetteLayout(scene)
        return renderReel(hub: layout.hubRadius, maxTape: layout.maxTapeRadius,
                          tapeRadius: tapeRadius)
    }

    func renderReel(hub: CGFloat, maxTape: CGFloat,
                    tapeRadius: CGFloat) -> (image: CGImage, frame: CGRect)? {
        let side = Int((maxTape * 2).rounded(.up)) + 2
        guard let ctx = transparentContext(width: side, height: side) else { return nil }
        let c = CGPoint(x: Double(side) / 2, y: Double(side) / 2)

        // Wound tape: dark brown, with fine radial banding so the wind shows.
        ctx.fillCircle(center: c, radius: tapeRadius, color: rgb(58, 40, 30))
        ctx.withState {
            ctx.clipToCircle(center: c, radius: tapeRadius)
            ctx.radialGradient(center: c, innerRadius: hub, outerRadius: tapeRadius,
                               colors: [rgb(40, 27, 20), rgb(74, 52, 38), rgb(52, 36, 27)],
                               locations: [0, 0.6, 1])
            var r = hub
            var i = 0
            while r < tapeRadius {
                ctx.strokeCircle(center: c, radius: r, width: max(0.6, hub * 0.012),
                                 color: rgb(255, 226, 200, i % 2 == 0 ? 0.045 : 0.015))
                r += max(1.6, maxTape * 0.021)
                i += 1
            }
            // Highlight along the top edge of the wind.
            ctx.axialGradient(from: CGPoint(x: c.x, y: c.y + tapeRadius),
                              to: CGPoint(x: c.x, y: c.y - tapeRadius),
                              colors: [rgb(255, 214, 180, 0.14), rgb(0, 0, 0, 0.0),
                                       rgb(0, 0, 0, 0.22)],
                              locations: [0, 0.45, 1])
        }
        // A radial splice mark from hub to edge. Without something asymmetric the wound
        // tape is a set of concentric bands, and concentric bands look identical while they
        // turn — which is exactly what happened under Stained glass, where quantising smooths
        // the hub teeth away and left the reels apparently static. The same reason Blueprint's
        // disc carries an index line.
        ctx.withState {
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: 34 * .pi / 180)
            ctx.setFillColor(rgb(196, 168, 132, 0.55))
            ctx.fill(CGRect(x: hub * 0.9, y: -max(1.2, hub * 0.075),
                            width: tapeRadius - hub * 0.9, height: max(2.4, hub * 0.15)))
        }
        ctx.strokeCircle(center: c, radius: tapeRadius, width: max(1, hub * 0.05),
                         color: rgb(22, 15, 11, 0.7))

        // Hub: pale plastic with six teeth. These are the moving reference.
        ctx.fillCircle(center: c, radius: hub, color: rgb(228, 224, 216))
        ctx.withState {
            ctx.clipToCircle(center: c, radius: hub)
            ctx.axialGradient(from: CGPoint(x: c.x - hub, y: c.y + hub),
                              to: CGPoint(x: c.x + hub, y: c.y - hub),
                              colors: [rgb(255, 255, 252), rgb(206, 202, 194)],
                              locations: [0, 1])
        }
        for i in 0..<6 {
            let angle = CGFloat(i) * 60
            ctx.withState {
                ctx.translateBy(x: c.x, y: c.y)
                ctx.rotate(by: angle * .pi / 180)
                ctx.setFillColor(rgb(38, 36, 40))
                ctx.fill(CGRect(x: hub * 0.30, y: -hub * 0.115,
                                width: hub * 0.62, height: hub * 0.23))
            }
        }
        ctx.fillCircle(center: c, radius: hub * 0.26, color: rgb(30, 28, 32))
        ctx.strokeCircle(center: c, radius: hub, width: max(1, hub * 0.06),
                         color: rgb(120, 116, 110, 0.6))

        guard let image = ctx.makeImage() else { return nil }
        return (image, CGRect(x: 0, y: 0, width: Double(side), height: Double(side)))
    }
}
