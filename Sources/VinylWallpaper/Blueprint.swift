import AppKit
import CoreGraphics

/// The Blueprint theme draws the deck as a technical drawing rather than an object.
/// It replaces the whole scene rather than restyling it, because line work shares no
/// primitives with the photoreal path.
///
/// The point of it is that the geometry is already real: the stylus position is solved
/// as a circle–circle intersection, so the construction arcs shown here are the actual
/// working, not decoration.
extension VinylRenderer {

    // Cyanotype: white line work on Prussian blue.
    private var inkStrong: CGColor { rgb(232, 242, 255, 0.92) }
    private var inkNormal: CGColor { rgb(214, 232, 252, 0.66) }
    private var inkFaint: CGColor { rgb(200, 224, 250, 0.34) }
    private var inkGuide: CGColor { rgb(188, 216, 248, 0.22) }

    // MARK: Paper

    func drawBlueprintPaper(into px: UnsafeMutablePointer<UInt8>,
                            width w: Int, height h: Int, bytesPerRow: Int) {
        let fw = Double(w), fh = Double(h)
        let base = (r: 16.0, g: 52.0, b: 96.0)

        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bytesPerRow
            for x in 0..<w {
                let u = Double(x) / fw

                // Uneven wash, as though the paper were developed by hand.
                let mottle = fbm(u * 4 + v * 2.4, octaves: 3, seed: 91) - 0.5
                let fine = valueNoise((u * fw + v * 97) * 0.7, seed: 13) - 0.5
                var r = base.r + mottle * 11 + fine * 4
                var g = base.g + mottle * 16 + fine * 5
                var b = base.b + mottle * 22 + fine * 6

                // Light falls off toward the sheet's edges.
                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                let rad = sqrt(vx * vx * 0.85 + vy * vy)
                let fade = 1 - 0.40 * smoothstep(0.45, 1.40, rad)
                r *= fade; g *= fade; b *= fade

                let o = row + x * 4
                o[0] = UInt8(min(max(r, 0), 255))
                o[1] = UInt8(min(max(g, 0), 255))
                o[2] = UInt8(min(max(b, 0), 255))
                o[3] = 255
            }
        }
    }

    // MARK: Backdrop — grid, sleeve, plinth outline, dimensions, title block

    func drawBlueprintBackdrop(_ ctx: CGContext, _ scene: Scene,
                               artwork: CGImage, options: RenderOptions) {
        let size = options.pixelSize
        let unit = size.height
        let hair = max(1, unit * 0.0011)

        drawGrid(ctx, size: size, hair: hair)

        // Sheet border, inset like a real plate.
        let margin = unit * 0.028
        let sheet = CGRect(x: margin, y: margin,
                           width: size.width - margin * 2, height: size.height - margin * 2)
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 2.2)
            ctx.stroke(sheet)
        }

        drawSleevePlate(ctx, scene, artwork: artwork, unit: unit, hair: hair)
        // A portable player has no plinth to sit on, so the deck plate is omitted for it.
        if options.medium != .walkman {
            drawPlinthPlate(ctx, scene, unit: unit, hair: hair)
        }
        drawTitleBlock(ctx, sheet: sheet, unit: unit, hair: hair, options: options)
    }

    private func drawGrid(_ ctx: CGContext, size: CGSize, hair: CGFloat) {
        let cell = size.height * 0.0235
        ctx.withState {
            ctx.setLineWidth(hair)
            ctx.setStrokeColor(inkGuide)
            var x = 0.0
            var i = 0
            while x <= size.width {
                // Every fifth line is heavier, as on graph paper.
                let major = i % 5 == 0
                ctx.setStrokeColor(major ? inkFaint : inkGuide)
                ctx.setLineWidth(major ? hair * 1.4 : hair)
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: size.height))
                ctx.strokePath()
                x += cell; i += 1
            }
            var y = 0.0
            i = 0
            while y <= size.height {
                let major = i % 5 == 0
                ctx.setStrokeColor(major ? inkFaint : inkGuide)
                ctx.setLineWidth(major ? hair * 1.4 : hair)
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: size.width, y: y))
                ctx.strokePath()
                y += cell; i += 1
            }
        }
    }

    /// The sleeve stays in full colour — it's the reason the app exists, and one
    /// photographic element against pure line work is the whole appeal of the theme.
    private func drawSleevePlate(_ ctx: CGContext, _ scene: Scene, artwork: CGImage,
                                 unit: CGFloat, hair: CGFloat) {
        let side = scene.sleeveSide
        let rect = CGRect(x: scene.sleeveCenter.x - side / 2,
                          y: scene.sleeveCenter.y - side / 2,
                          width: side, height: side)
        ctx.withState {
            ctx.addRect(rect)
            ctx.clip()
            ctx.draw(artwork, in: rect)
            // Knocked back so it sits inside the drawing rather than on top of it.
            ctx.setFillColor(rgb(16, 52, 96, 0.22))
            ctx.fill(rect)
        }
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.4)
            ctx.stroke(rect)
        }
        // Corner ticks, the way a plate marks a trimmed element.
        let tick = side * 0.045
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 1.6)
            for (cx, cy, sx, sy) in [(rect.minX, rect.minY, 1.0, 1.0),
                                     (rect.maxX, rect.minY, -1.0, 1.0),
                                     (rect.minX, rect.maxY, 1.0, -1.0),
                                     (rect.maxX, rect.maxY, -1.0, -1.0)] {
                ctx.move(to: CGPoint(x: cx - tick * 0.4 * sx, y: cy + tick * 0.9 * sy))
                ctx.addLine(to: CGPoint(x: cx - tick * 0.4 * sx, y: cy - tick * 0.4 * sy))
                ctx.addLine(to: CGPoint(x: cx + tick * 0.9 * sx, y: cy - tick * 0.4 * sy))
            }
            ctx.strokePath()
        }

        hDimension(ctx, from: CGPoint(x: rect.minX, y: rect.minY),
                   to: CGPoint(x: rect.maxX, y: rect.minY),
                   offset: -unit * 0.055, text: "310", unit: unit, hair: hair)
        label(ctx, "SLEEVE — 310 × 310", at: CGPoint(x: rect.minX, y: rect.maxY + unit * 0.026),
              unit: unit, weight: .semibold)
    }

    private func drawPlinthPlate(_ ctx: CGContext, _ scene: Scene,
                                 unit: CGFloat, hair: CGFloat) {
        let p = scene.plinth
        let radius = p.height * 0.035

        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.4)
            ctx.addPath(CGPath(roundedRect: p, cornerWidth: radius, cornerHeight: radius,
                               transform: nil))
            ctx.strokePath()
        }
        // Section hatch in the bottom-left corner, indicating material.
        ctx.withState {
            let patch = CGRect(x: p.minX, y: p.minY, width: p.width * 0.16, height: p.height * 0.10)
            ctx.addRect(patch)
            ctx.clip()
            ctx.setStrokeColor(inkFaint)
            ctx.setLineWidth(hair * 1.2)
            var x = patch.minX - patch.height
            while x < patch.maxX + patch.height {
                ctx.move(to: CGPoint(x: x, y: patch.minY))
                ctx.addLine(to: CGPoint(x: x + patch.height, y: patch.maxY))
                x += unit * 0.011
            }
            ctx.strokePath()
        }

        // Centre marks through the platter axis.
        ctx.centreMark(at: scene.platterCenter, size: scene.discRadius * 1.30,
                       width: hair * 1.5, color: inkNormal)

        hDimension(ctx, from: CGPoint(x: p.minX, y: p.minY), to: CGPoint(x: p.maxX, y: p.minY),
                   offset: -unit * 0.055, text: "420", unit: unit, hair: hair)
        vDimension(ctx, from: CGPoint(x: p.maxX, y: p.minY), to: CGPoint(x: p.maxX, y: p.maxY),
                   offset: unit * 0.050, text: "365", unit: unit, hair: hair)
        // Inside the top-left corner, not above the plinth: the band above it belongs to
        // the lyric line, and a label there gets run over.
        label(ctx, "PLINTH", at: CGPoint(x: p.minX + unit * 0.018, y: p.maxY - unit * 0.026),
              unit: unit, weight: .semibold)
    }

    private func drawTitleBlock(_ ctx: CGContext, sheet: CGRect, unit: CGFloat,
                                hair: CGFloat, options: RenderOptions) {
        let w = unit * 0.44, h = unit * 0.105
        let box = CGRect(x: sheet.maxX - w - unit * 0.014,
                         y: sheet.minY + unit * 0.014, width: w, height: h)
        ctx.withState {
            ctx.setFillColor(rgb(11, 38, 72, 0.55))
            ctx.fill(box)
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.2)
            ctx.stroke(box)
            // Divider between the identity band and the data rows.
            ctx.setLineWidth(hair * 1.5)
            ctx.setStrokeColor(inkNormal)
            let split = box.minY + h * 0.52
            ctx.move(to: CGPoint(x: box.minX, y: split))
            ctx.addLine(to: CGPoint(x: box.maxX, y: split))
            ctx.move(to: CGPoint(x: box.minX + w * 0.62, y: box.minY))
            ctx.addLine(to: CGPoint(x: box.minX + w * 0.62, y: split))
            ctx.strokePath()
        }

        let pad = unit * 0.012
        let titleSize = unit * 0.0225
        ctx.drawText("VINYL FOR MAC", centeredAt: CGPoint(x: box.minX + pad,
                                                          y: box.maxY - h * 0.24),
                     size: titleSize, weight: .bold, color: inkStrong,
                     kern: titleSize * 0.14, maxWidth: w * 0.5,
                     monospaced: true, align: .left)
        let plate: String
        switch options.medium {
        case .cassette: plate = "PLATE 2 — CASSETTE, PLAN"
        case .walkman: plate = "PLATE 3 — PORTABLE PLAYER, PLAN"
        case .vinyl: plate = "PLATE 1 — TURNTABLE, PLAN"
        }
        ctx.drawText(plate, centeredAt: CGPoint(x: box.maxX - pad, y: box.maxY - h * 0.24),
                     size: unit * 0.0135, weight: .medium, color: inkNormal,
                     maxWidth: w * 0.44, monospaced: true, align: .right)

        let album = options.album.isEmpty ? "—" : options.album.uppercased()
        let artist = options.artist.isEmpty ? "—" : options.artist.uppercased()
        ctx.drawText("SUBJECT  \(album)",
                     centeredAt: CGPoint(x: box.minX + pad, y: box.minY + h * 0.34),
                     size: unit * 0.0125, weight: .medium, color: inkNormal,
                     maxWidth: w * 0.58, monospaced: true, align: .left)
        ctx.drawText("ARTIST   \(artist)",
                     centeredAt: CGPoint(x: box.minX + pad, y: box.minY + h * 0.14),
                     size: unit * 0.0125, weight: .regular, color: inkFaint,
                     maxWidth: w * 0.58, monospaced: true, align: .left)
        ctx.drawText(options.medium.isTape ? "4.76 CM/S" : "33⅓ RPM",
                     centeredAt: CGPoint(x: box.minX + w * 0.62 + pad, y: box.minY + h * 0.34),
                     size: unit * 0.0145, weight: .semibold, color: inkStrong,
                     monospaced: true, align: .left)
        ctx.drawText("SCALE 1:1", centeredAt: CGPoint(x: box.minX + w * 0.62 + pad,
                                                      y: box.minY + h * 0.14),
                     size: unit * 0.0115, weight: .regular, color: inkFaint,
                     monospaced: true, align: .left)
    }

    // MARK: Record

    /// Concentric circles alone would look identical while spinning, so the disc carries
    /// degree ticks and a bold index line — the rotation has to be legible.
    func drawBlueprintDisc(_ ctx: CGContext, center c: CGPoint, radius R: CGFloat,
                           artwork: CGImage?, unit: CGFloat) {
        let hair = max(1, unit * 0.0011)
        let labelR = R * 0.30

        ctx.withState {
            ctx.setFillColor(rgb(16, 52, 96, 0.30))
            ctx.fillEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))
        }

        // Groove bands: a readable few, not the photoreal hundred.
        ctx.withState {
            var i = 0
            while i < 9 {
                let t = Double(i) / 8
                let r = labelR * 1.10 + (R * 0.965 - labelR * 1.10) * t
                ctx.strokeCircle(center: c, radius: r, width: hair * 1.2, color: inkFaint)
                i += 1
            }
        }
        ctx.strokeCircle(center: c, radius: R, width: hair * 2.6, color: inkStrong)
        ctx.strokeCircle(center: c, radius: labelR, width: hair * 2.0, color: inkStrong)

        // Degree ticks: every 15°, longer at the quadrants.
        ctx.withState {
            ctx.setLineCap(.butt)
            for step in 0..<24 {
                let angle = CGFloat(step) * 15
                let quadrant = step % 6 == 0
                let len = R * (quadrant ? 0.075 : 0.040)
                ctx.setStrokeColor(quadrant ? inkNormal : inkFaint)
                ctx.setLineWidth(quadrant ? hair * 1.8 : hair * 1.2)
                ctx.move(to: c + CGPoint.polar(R, angle))
                ctx.addLine(to: c + CGPoint.polar(R - len, angle))
                ctx.strokePath()
            }
        }
        // Index line — the datum that makes the spin visible.
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.4)
            ctx.move(to: c + CGPoint.polar(labelR, 90))
            ctx.addLine(to: c + CGPoint.polar(R, 90))
            ctx.strokePath()
        }

        if let artwork {
            ctx.withState {
                ctx.clipToCircle(center: c, radius: labelR * 0.94)
                let box = CGRect(x: c.x - labelR, y: c.y - labelR,
                                 width: labelR * 2, height: labelR * 2)
                ctx.drawFilling(artwork, in: box)
                ctx.setFillColor(rgb(16, 52, 96, 0.24))
                ctx.fill(box)
            }
        }
        ctx.centreMark(at: c, size: labelR * 0.52, width: hair * 1.5, color: inkStrong)

        // Radius callout on a leader line.
        // Down-left, into the open area inside the plinth: the gap between sleeve and
        // plinth is too narrow to hold a label without crowding both.
        let leaderEnd = c + CGPoint.polar(R * 1.02, 218)
        let leaderTip = c + CGPoint.polar(R * 1.22, 218)
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 1.6)
            ctx.move(to: leaderEnd)
            ctx.addLine(to: leaderTip)
            ctx.addLine(to: leaderTip + CGPoint(x: -unit * 0.05, y: 0))
            ctx.strokePath()
        }
        ctx.drawText("R150", centeredAt: leaderTip + CGPoint(x: -unit * 0.056, y: unit * 0.010),
                     size: unit * 0.0155, weight: .medium, color: inkStrong,
                     monospaced: true, align: .right)
    }

    // MARK: Tonearm, with its construction geometry exposed

    func drawBlueprintArm(_ ctx: CGContext, _ scene: Scene, options: RenderOptions) {
        let c = scene.platterCenter, R = scene.discRadius
        let unit = options.pixelSize.height
        let hair = max(1, unit * 0.0011)
        // Construction arcs are large enough to run off the plate; clip them to the
        // sheet so the drawing stays tidy at its edges.
        let margin = unit * 0.028
        let sheet = CGRect(x: margin, y: margin,
                           width: options.pixelSize.width - margin * 2,
                           height: options.pixelSize.height - margin * 2)

        let pivot = c + CGPoint.polar(R * 1.45, 33)
        let L = R * 1.20
        let radius: CGFloat = options.parked
            ? R * 1.12
            : R * CGFloat(lerp(0.93, 0.40, clamp01(options.progress)))
        let tip = stylusPoint(center: c, pivot: pivot, armLength: L, radius: radius)

        // The two loci whose intersection *is* the stylus position. Showing them is the
        // whole conceit of the theme: the drawing states its own working.
        ctx.withState {
            ctx.addRect(sheet.insetBy(dx: hair * 2, dy: hair * 2))
            ctx.clip()
            ctx.dashedCircle(center: pivot, radius: L, width: hair * 1.4,
                             dash: unit * 0.010, color: inkFaint)
            ctx.dashedCircle(center: c, radius: radius, width: hair * 1.4,
                             dash: unit * 0.010, color: inkFaint)
            ctx.dashedLine(from: c, to: pivot, width: hair * 1.3,
                           dash: unit * 0.008, color: inkGuide)
        }

        // Arm centreline.
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.6)
            ctx.setLineCap(.round)
            ctx.move(to: pivot)
            ctx.addLine(to: tip)
            ctx.strokePath()
        }
        // Counterweight stub behind the pivot.
        let back = (tip - pivot).normalized * -1
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 2.2)
            ctx.move(to: pivot)
            ctx.addLine(to: pivot + back * (L * 0.30))
            ctx.strokePath()
            let cw = pivot + back * (L * 0.30)
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.2)
            ctx.strokeEllipse(in: CGRect(x: cw.x - R * 0.075, y: cw.y - R * 0.075,
                                         width: R * 0.15, height: R * 0.15))
        }

        // Pivot and stylus, called out as located features.
        ctx.strokeCircle(center: pivot, radius: R * 0.085, width: hair * 2.4, color: inkStrong)
        ctx.centreMark(at: pivot, size: R * 0.15, width: hair * 1.5, color: inkNormal)
        ctx.strokeCircle(center: tip, radius: R * 0.030, width: hair * 2.4, color: inkStrong)
        ctx.centreMark(at: tip, size: R * 0.075, width: hair * 1.4, color: inkStrong)

        // Headshell offset angle, annotated where it actually applies.
        let armDir = (tip - pivot).normalized
        let offsetDir = CGPoint.polar(1, armDir.angleDegrees() - 21)
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 2.0)
            ctx.move(to: tip)
            ctx.addLine(to: tip + offsetDir * (R * 0.19))
            ctx.strokePath()
            ctx.setStrokeColor(inkFaint)
            ctx.setLineWidth(hair * 1.3)
            ctx.addArc(center: tip, radius: R * 0.13,
                       startAngle: (armDir.angleDegrees() - 21) * .pi / 180,
                       endAngle: armDir.angleDegrees() * .pi / 180,
                       clockwise: false)
            ctx.strokePath()
        }
        ctx.drawText("21°", centeredAt: tip + CGPoint.polar(R * 0.235,
                                                            armDir.angleDegrees() - 10.5),
                     size: unit * 0.0135, weight: .medium, color: inkNormal, monospaced: true)

        // Leaders naming the two features.
        leader(ctx, from: pivot, angle: 68, text: "PIVOT", unit: unit, hair: hair, R: R)
        leader(ctx, from: tip, angle: -52, text: "STYLUS", unit: unit, hair: hair, R: R)
        ctx.drawText("ARM L = \(Int((L / R * 150).rounded()))",
                     centeredAt: pivot + CGPoint.polar(R * 0.60, 118),
                     size: unit * 0.0135, weight: .regular, color: inkFaint, monospaced: true)
    }

    // MARK: Annotation helpers

    private func leader(_ ctx: CGContext, from p: CGPoint, angle: CGFloat, text: String,
                        unit: CGFloat, hair: CGFloat, R: CGFloat) {
        let bend = p + CGPoint.polar(R * 0.22, angle)
        let goesLeft = cos(angle * .pi / 180) < 0
        let end = bend + CGPoint(x: goesLeft ? -unit * 0.035 : unit * 0.035, y: 0)
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 1.6)
            ctx.move(to: p)
            ctx.addLine(to: bend)
            ctx.addLine(to: end)
            ctx.strokePath()
        }
        ctx.drawText(text, centeredAt: end + CGPoint(x: goesLeft ? -unit * 0.008 : unit * 0.008,
                                                     y: 0),
                     size: unit * 0.0135, weight: .medium, color: inkStrong,
                     monospaced: true, align: goesLeft ? .right : .left)
    }

    private func label(_ ctx: CGContext, _ text: String, at p: CGPoint,
                       unit: CGFloat, weight: NSFont.Weight) {
        ctx.drawText(text, centeredAt: p, size: unit * 0.0145, weight: weight,
                     color: inkNormal, kern: unit * 0.0004, monospaced: true, align: .left)
    }

    private func hDimension(_ ctx: CGContext, from a: CGPoint, to b: CGPoint,
                            offset: CGFloat, text: String, unit: CGFloat, hair: CGFloat) {
        let y = a.y + offset
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 1.4)
            // Extension lines.
            ctx.move(to: CGPoint(x: a.x, y: a.y + offset * 0.12))
            ctx.addLine(to: CGPoint(x: a.x, y: y + (offset > 0 ? unit * 0.008 : -unit * 0.008)))
            ctx.move(to: CGPoint(x: b.x, y: b.y + offset * 0.12))
            ctx.addLine(to: CGPoint(x: b.x, y: y + (offset > 0 ? unit * 0.008 : -unit * 0.008)))
            ctx.strokePath()
            ctx.move(to: CGPoint(x: a.x, y: y))
            ctx.addLine(to: CGPoint(x: b.x, y: y))
            ctx.strokePath()
        }
        let head = unit * 0.014
        ctx.arrowHead(at: CGPoint(x: a.x, y: y), pointing: CGPoint(x: -1, y: 0),
                      size: head, color: inkNormal)
        ctx.arrowHead(at: CGPoint(x: b.x, y: y), pointing: CGPoint(x: 1, y: 0),
                      size: head, color: inkNormal)
        ctx.drawText(text, centeredAt: CGPoint(x: (a.x + b.x) / 2, y: y + unit * 0.014),
                     size: unit * 0.0145, weight: .medium, color: inkStrong, monospaced: true)
    }

    private func vDimension(_ ctx: CGContext, from a: CGPoint, to b: CGPoint,
                            offset: CGFloat, text: String, unit: CGFloat, hair: CGFloat) {
        let x = a.x + offset
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 1.4)
            ctx.move(to: CGPoint(x: a.x + offset * 0.12, y: a.y))
            ctx.addLine(to: CGPoint(x: x + unit * 0.008, y: a.y))
            ctx.move(to: CGPoint(x: b.x + offset * 0.12, y: b.y))
            ctx.addLine(to: CGPoint(x: x + unit * 0.008, y: b.y))
            ctx.strokePath()
            ctx.move(to: CGPoint(x: x, y: a.y))
            ctx.addLine(to: CGPoint(x: x, y: b.y))
            ctx.strokePath()
        }
        let head = unit * 0.014
        ctx.arrowHead(at: CGPoint(x: x, y: a.y), pointing: CGPoint(x: 0, y: -1),
                      size: head, color: inkNormal)
        ctx.arrowHead(at: CGPoint(x: x, y: b.y), pointing: CGPoint(x: 0, y: 1),
                      size: head, color: inkNormal)
        ctx.drawText(text, centeredAt: CGPoint(x: x + unit * 0.020, y: (a.y + b.y) / 2),
                     size: unit * 0.0145, weight: .medium, color: inkStrong, monospaced: true)
    }
}

// MARK: - Cassette, as a drawing

extension VinylRenderer {

    /// The cassette in line work. Dimensions are the real ones — a Compact Cassette shell is
    /// 100.4 × 63.8 mm — which gives the plate something true to annotate.
    func drawBlueprintCassette(_ ctx: CGContext, _ scene: Scene, artwork: CGImage,
                               options: RenderOptions) {
        let unit = options.pixelSize.height
        let hair = max(1, unit * 0.0011)
        let layout = cassetteLayout(scene)
        let shell = layout.shell

        // Shell outline.
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.4)
            ctx.addPath(CGPath(roundedRect: shell, cornerWidth: shell.height * 0.055,
                               cornerHeight: shell.height * 0.055, transform: nil))
            ctx.strokePath()
        }

        // Label: the one element left in colour, knocked into the paper.
        let label = layout.label
        ctx.withState {
            ctx.addRect(label)
            ctx.clip()
            ctx.drawFilling(artwork, in: label)
            ctx.setFillColor(rgb(16, 52, 96, 0.24))
            ctx.fill(label)
        }
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.0)
            ctx.stroke(label)
        }

        // Tape window.
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.0)
            ctx.addPath(CGPath(roundedRect: layout.window,
                               cornerWidth: layout.window.height * 0.16,
                               cornerHeight: layout.window.height * 0.16, transform: nil))
            ctx.strokePath()
        }

        // Capstan and pinch-roller holes along the bottom edge, and the hub axes.
        for x in [0.34, 0.5, 0.66] as [CGFloat] {
            let hole = CGPoint(x: shell.minX + shell.width * x,
                               y: shell.minY + shell.height * 0.055)
            ctx.strokeCircle(center: hole, radius: shell.height * 0.022,
                             width: hair * 1.6, color: inkNormal)
        }
        for hub in [layout.leftHub, layout.rightHub] {
            ctx.centreMark(at: hub, size: layout.maxTapeRadius * 1.35,
                           width: hair * 1.5, color: inkNormal)
            ctx.strokeCircle(center: hub, radius: layout.hubRadius,
                             width: hair * 2.0, color: inkStrong)
        }

        // Real shell dimensions.
        hDimension(ctx, from: CGPoint(x: shell.minX, y: shell.minY),
                   to: CGPoint(x: shell.maxX, y: shell.minY),
                   offset: -unit * 0.052, text: "100.4", unit: unit, hair: hair)
        vDimension(ctx, from: CGPoint(x: shell.maxX, y: shell.minY),
                   to: CGPoint(x: shell.maxX, y: shell.maxY),
                   offset: unit * 0.048, text: "63.8", unit: unit, hair: hair)

        // The wind diameters *are* the progress readout, so the plate states them.
        let radii = tapeRadii(layout, progress: options.parked ? 0 : options.progress)
        let scale = 100.4 / Double(shell.width)
        for (hub, radius, name, bearing) in [(layout.leftHub, radii.supply, "SUPPLY", CGFloat(214)),
                                             (layout.rightHub, radii.takeUp, "TAKE-UP", CGFloat(-34))] {
            let goesLeft = cos(bearing * .pi / 180) < 0
            let tip = hub + CGPoint.polar(radius, bearing)
            let end = tip + CGPoint.polar(unit * 0.048, bearing)
            let flat = end + CGPoint(x: goesLeft ? -unit * 0.026 : unit * 0.026, y: 0)
            ctx.withState {
                ctx.setStrokeColor(inkNormal)
                ctx.setLineWidth(hair * 1.6)
                ctx.move(to: tip)
                ctx.addLine(to: end)
                ctx.addLine(to: flat)
                ctx.strokePath()
            }
            ctx.drawText(String(format: "%@ ⌀%.1f", name, Double(radius) * 2 * scale),
                         centeredAt: flat + CGPoint(x: goesLeft ? -unit * 0.006 : unit * 0.006,
                                                    y: 0),
                         size: unit * 0.0122, weight: .medium, color: inkStrong,
                         monospaced: true, align: goesLeft ? .right : .left)
        }

        label3(ctx, "CASSETTE — TYPE I", at: CGPoint(x: shell.minX, y: shell.maxY + unit * 0.026),
               unit: unit)
    }

    private func label3(_ ctx: CGContext, _ text: String, at p: CGPoint, unit: CGFloat) {
        ctx.drawText(text, centeredAt: p, size: unit * 0.0145, weight: .semibold,
                     color: inkNormal, kern: unit * 0.0004, monospaced: true, align: .left)
    }

    /// A spool in line work. Concentric rings would turn invisibly, so the hub keeps its six
    /// teeth and one radius is drawn bold as a datum.
    func renderBlueprintReel(_ scene: Scene, tapeRadius: CGFloat,
                             unit: CGFloat) -> (image: CGImage, frame: CGRect)? {
        let layout = cassetteLayout(scene)
        return renderBlueprintReel(hub: layout.hubRadius, maxTape: layout.maxTapeRadius,
                                   tapeRadius: tapeRadius, unit: unit)
    }

    func renderBlueprintReel(hub: CGFloat, maxTape: CGFloat, tapeRadius: CGFloat,
                             unit: CGFloat) -> (image: CGImage, frame: CGRect)? {
        let side = Int((maxTape * 2).rounded(.up)) + 2
        guard let ctx = transparentContext(width: side, height: side) else { return nil }
        let c = CGPoint(x: Double(side) / 2, y: Double(side) / 2)
        let hair = max(1, unit * 0.0011)

        // Wound tape as a hatched annulus.
        ctx.withState {
            ctx.clipToCircle(center: c, radius: tapeRadius)
            ctx.setFillColor(rgb(16, 52, 96, 0.35))
            ctx.fill(CGRect(x: c.x - tapeRadius, y: c.y - tapeRadius,
                            width: tapeRadius * 2, height: tapeRadius * 2))
            var r = hub * 1.12
            while r < tapeRadius {
                ctx.strokeCircle(center: c, radius: r, width: hair * 1.1, color: inkFaint)
                r += max(2.0, maxTape * 0.075)
            }
        }
        ctx.strokeCircle(center: c, radius: tapeRadius, width: hair * 2.4, color: inkStrong)

        // Hub with teeth.
        ctx.strokeCircle(center: c, radius: hub, width: hair * 2.0, color: inkStrong)
        for i in 0..<6 {
            ctx.withState {
                ctx.translateBy(x: c.x, y: c.y)
                ctx.rotate(by: CGFloat(i) * 60 * .pi / 180)
                ctx.setStrokeColor(inkNormal)
                ctx.setLineWidth(hair * 1.6)
                ctx.stroke(CGRect(x: hub * 0.34, y: -hub * 0.13,
                                  width: hub * 0.58, height: hub * 0.26))
            }
        }
        // Datum radius — without it the rings are rotationally symmetric and the spin is lost.
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.6)
            ctx.move(to: c + CGPoint.polar(hub, 90))
            ctx.addLine(to: c + CGPoint.polar(tapeRadius, 90))
            ctx.strokePath()
        }
        ctx.centreMark(at: c, size: hub * 0.9, width: hair * 1.4, color: inkStrong)

        guard let image = ctx.makeImage() else { return nil }
        return (image, CGRect(x: 0, y: 0, width: Double(side), height: Double(side)))
    }
}

// MARK: - Walkman, as a drawing

extension VinylRenderer {

    /// The portable player in line work. Same reasoning as the cassette plate: Blueprint
    /// draws its own body for each medium, because falling back to another one silently
    /// shows the wrong machine.
    func drawBlueprintWalkman(_ ctx: CGContext, _ scene: Scene, artwork: CGImage,
                              options: RenderOptions) {
        let unit = options.pixelSize.height
        let hair = max(1, unit * 0.0011)
        let l = walkmanLayout(scene)
        let body = l.body

        // Headphones first, so the lead passes under the body outline.
        let mid = CGPoint(x: (l.leftCup.x + l.rightCup.x) / 2, y: l.leftCup.y)
        let bandR = (l.rightCup.x - l.leftCup.x) / 2
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.2)
            ctx.addArc(center: mid, radius: bandR, startAngle: 0, endAngle: .pi,
                       clockwise: false)
            ctx.strokePath()
        }
        for cup in [l.leftCup, l.rightCup] {
            ctx.strokeCircle(center: cup, radius: l.cupRadius, width: hair * 2.4,
                             color: inkStrong)
            ctx.strokeCircle(center: cup, radius: l.cupRadius * 0.72, width: hair * 1.8,
                             color: inkNormal)
            ctx.centreMark(at: cup, size: l.cupRadius * 0.5, width: hair * 1.4,
                           color: inkNormal)
        }
        ctx.dashedLine(from: CGPoint(x: l.rightCup.x + l.cupRadius * 0.6, y: l.rightCup.y),
                       to: l.jack, width: hair * 1.4, dash: unit * 0.008, color: inkFaint)

        // Body, window and keys.
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.4)
            ctx.addPath(CGPath(roundedRect: body, cornerWidth: body.height * 0.075,
                               cornerHeight: body.height * 0.075, transform: nil))
            ctx.strokePath()
        }
        ctx.withState {
            ctx.addRect(l.label)
            ctx.clip()
            ctx.drawFilling(artwork, in: l.label)
            ctx.setFillColor(rgb(16, 52, 96, 0.24))
            ctx.fill(l.label)
        }
        ctx.withState {
            ctx.setStrokeColor(inkStrong)
            ctx.setLineWidth(hair * 2.0)
            ctx.stroke(l.label)
            ctx.addPath(CGPath(roundedRect: l.window, cornerWidth: l.window.height * 0.10,
                               cornerHeight: l.window.height * 0.10, transform: nil))
            ctx.strokePath()
        }
        for hub in [l.leftHub, l.rightHub] {
            ctx.centreMark(at: hub, size: l.maxTapeRadius * 1.3, width: hair * 1.5,
                           color: inkNormal)
        }
        // Key row.
        let count = 5
        let gap = l.keys.width * 0.022
        let keyW = (l.keys.width - gap * CGFloat(count - 1)) / CGFloat(count)
        ctx.withState {
            ctx.setStrokeColor(inkNormal)
            ctx.setLineWidth(hair * 1.8)
            for i in 0..<count {
                ctx.stroke(CGRect(x: l.keys.minX + CGFloat(i) * (keyW + gap), y: l.keys.minY,
                                  width: keyW, height: l.keys.height))
            }
        }
        ctx.strokeCircle(center: l.jack, radius: body.height * 0.030, width: hair * 2.0,
                         color: inkStrong)

        // Dropped well clear: at the default offset the witness line ran straight through
        // the right earcup.
        hDimension(ctx, from: CGPoint(x: body.minX, y: body.minY),
                   to: CGPoint(x: body.maxX, y: body.minY),
                   offset: -unit * 0.125, text: "113.5", unit: unit, hair: hair)
        vDimension(ctx, from: CGPoint(x: body.maxX, y: body.minY),
                   to: CGPoint(x: body.maxX, y: body.maxY),
                   offset: unit * 0.045, text: "90", unit: unit, hair: hair)
        ctx.drawText("PORTABLE PLAYER",
                     centeredAt: CGPoint(x: body.minX, y: body.maxY + unit * 0.026),
                     size: unit * 0.0145, weight: .semibold, color: inkNormal,
                     kern: unit * 0.0004, monospaced: true, align: .left)
        ctx.drawText("HEADPHONES",
                     centeredAt: CGPoint(x: l.leftCup.x - l.cupRadius,
                                         y: mid.y + bandR + unit * 0.026),
                     size: unit * 0.0135, weight: .medium, color: inkNormal,
                     monospaced: true, align: .left)
    }
}
