import AppKit
import CoreGraphics

struct RenderOptions {
    var pixelSize: CGSize
    /// 0...1 through the track — drives how far in the needle has tracked.
    var progress: Double = 0
    /// Arm lifted to its rest when nothing is playing.
    var parked: Bool = false
    var theme: Theme = .walnut
    /// Colour pulled from the cover; tints the dark theme.
    var accent: Accent = .fallback
    /// Shown in the Blueprint theme's title block.
    var album: String = ""
    var artist: String = ""
    var medium: Medium = .vinyl
    var placement: ScenePlacement = .full
    /// The user's own wallpaper, for `Theme.custom`.
    var background: CGImage? = nil
    /// True when that wallpaper is bright, so the lyric line can switch to dark ink.
    var backgroundIsLight = false
}

/// Draws the turntable scene: wood desk, album sleeve, plinth, record, tonearm.
/// Everything is procedural — no image assets besides the album cover itself.
struct VinylRenderer {

    // MARK: Layout

    struct Scene {
        var plinth: CGRect
        var sleeveCenter: CGPoint
        var sleeveSide: CGFloat
        var sleeveAngle: CGFloat
        var platterCenter: CGPoint
        var discRadius: CGFloat
    }

    /// Placement is applied here rather than at draw time on purpose: the record frame,
    /// the arm pivot, the cassette shell and Blueprint's dimension lines are all derived
    /// from `Scene`, so transforming it once carries the whole scene with it.
    func layout(for size: CGSize, placement: ScenePlacement = .full) -> Scene {
        let scene = fullLayout(for: size)
        guard let corner = placement.corner else { return scene }

        // Shrink about the group's own bounds, then pin it to the chosen corner.
        let sleeveRect = CGRect(x: scene.sleeveCenter.x - scene.sleeveSide / 2,
                                y: scene.sleeveCenter.y - scene.sleeveSide / 2,
                                width: scene.sleeveSide, height: scene.sleeveSide)
        let group = sleeveRect.union(scene.plinth)
        let s = placement.scale
        let margin = size.height * 0.045
        let target = CGPoint(
            x: corner.right ? size.width - margin - group.width * s : margin,
            y: corner.top ? size.height - margin - group.height * s : margin)

        func move(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - group.minX) * s + target.x,
                    y: (p.y - group.minY) * s + target.y)
        }
        let plinthOrigin = move(scene.plinth.origin)
        return Scene(
            plinth: CGRect(x: plinthOrigin.x, y: plinthOrigin.y,
                           width: scene.plinth.width * s,
                           height: scene.plinth.height * s),
            sleeveCenter: move(scene.sleeveCenter),
            sleeveSide: scene.sleeveSide * s,
            sleeveAngle: scene.sleeveAngle,
            platterCenter: move(scene.platterCenter),
            discRadius: scene.discRadius * s
        )
    }

    private func fullLayout(for size: CGSize) -> Scene {
        var plinthH = size.height * 0.58
        var plinthW = plinthH * 1.15
        var sleeve = plinthH * 0.83
        var gap = plinthH * 0.019

        // Shrink to fit ultra-wide-but-short or portrait displays.
        let maxW = size.width * 0.86
        let total = sleeve + gap + plinthW
        if total > maxW {
            let k = maxW / total
            plinthH *= k; plinthW *= k; sleeve *= k; gap *= k
        }

        let groupW = sleeve + gap + plinthW
        let left = (size.width - groupW) / 2
        let centerY = size.height * 0.53

        let plinth = CGRect(x: left + sleeve + gap, y: centerY - plinthH / 2,
                            width: plinthW, height: plinthH)
        return Scene(
            plinth: plinth,
            sleeveCenter: CGPoint(x: left + sleeve / 2, y: centerY - plinthH * 0.093),
            sleeveSide: sleeve,
            sleeveAngle: 1.4 * .pi / 180,
            platterCenter: CGPoint(x: plinth.minX + plinthW * 0.36, y: plinth.midY),
            discRadius: plinthH * 0.365
        )
    }

    /// Layer frames are snapped to whole pixels. A fractional frame makes every blit
    /// resample, which visibly softens the grooves — and the record has to land on the
    /// same rect whether it came from a full scene render or an arm-only update.
    func recordFrame(_ scene: Scene) -> CGRect {
        let side = (scene.discRadius * 2).rounded(.up) + 2
        return CGRect(x: (scene.platterCenter.x - side / 2).rounded(),
                      y: (scene.platterCenter.y - side / 2).rounded(),
                      width: side, height: side)
    }

    func armFrame(_ scene: Scene) -> CGRect {
        scene.plinth.insetBy(dx: -scene.plinth.height * 0.06,
                             dy: -scene.plinth.height * 0.06).integral
    }

    // MARK: Entry point

    func render(artwork: CGImage, options: RenderOptions) -> CGImage? {
        let w = Int(options.pixelSize.width.rounded())
        let h = Int(options.pixelSize.height.rounded())
        guard w > 64, h > 64 else { return nil }

        let bytesPerRow = w * 4
        guard let buffer = calloc(h * bytesPerRow, 1) else { return nil }
        defer { free(buffer) }

        let scene = layout(for: CGSize(width: w, height: h), placement: options.placement)
        drawDesk(into: buffer.assumingMemoryBound(to: UInt8.self),
                 width: w, height: h, bytesPerRow: bytesPerRow,
                 scene: scene, options: options, artwork: artwork)

        guard let ctx = CGContext(
            data: buffer, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                        CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }

        ctx.setAllowsAntialiasing(true)
        ctx.interpolationQuality = .high
        drawBackgroundImage(ctx, options: options)

        // Hidden: background only. Everything the scene would draw is skipped, leaving the
        // wallpaper and whatever the lyric layer adds.
        if options.placement.isHidden {
            guard let bare = ctx.makeImage() else { return nil }
            return finishFlat(bare, options: options, scene: scene)
        }

        if options.theme.drawsAsLineWork {
            drawBlueprintBackdrop(ctx, scene, artwork: artwork, options: options)
            if options.medium.isTape {
                let hubs: (left: CGPoint, right: CGPoint, hub: CGFloat, maxTape: CGFloat)
                if options.medium == .walkman {
                    drawBlueprintWalkman(ctx, scene, artwork: artwork, options: options)
                    let l = walkmanLayout(scene)
                    hubs = (l.leftHub, l.rightHub, l.hubRadius, l.maxTapeRadius)
                } else {
                    drawBlueprintCassette(ctx, scene, artwork: artwork, options: options)
                    let l = cassetteLayout(scene)
                    hubs = (l.leftHub, l.rightHub, l.hubRadius, l.maxTapeRadius)
                }
                let radii = tapeRadii(hub: hubs.hub, maxTape: hubs.maxTape,
                                      progress: options.parked ? 0 : options.progress)
                for (centre, radius) in [(hubs.left, radii.supply), (hubs.right, radii.takeUp)] {
                    if let reel = renderBlueprintReel(hub: hubs.hub, maxTape: hubs.maxTape,
                                                      tapeRadius: radius,
                                                      unit: options.pixelSize.height) {
                        let side = reel.frame.width
                        ctx.draw(reel.image, in: CGRect(x: centre.x - side / 2,
                                                        y: centre.y - side / 2,
                                                        width: side, height: side))
                    }
                }
            } else {
                drawBlueprintDisc(ctx, center: scene.platterCenter, radius: scene.discRadius,
                                  artwork: artwork, unit: options.pixelSize.height)
                drawBlueprintArm(ctx, scene, options: options)
            }
            return ctx.makeImage()
        }

        if options.theme == .webs { drawWebs(ctx, size: options.pixelSize) }
        drawSleeve(ctx, scene, artwork: artwork, options: options)
        drawPlinth(ctx, scene, options: options)
        if options.medium.isTape {
            let hubs: (left: CGPoint, right: CGPoint, hub: CGFloat, maxTape: CGFloat)
            if options.medium == .walkman {
                drawWalkman(ctx, scene, artwork: artwork, options: options)
                let l = walkmanLayout(scene)
                hubs = (l.leftHub, l.rightHub, l.hubRadius, l.maxTapeRadius)
            } else {
                drawCassetteDeck(ctx, scene, artwork: artwork, options: options)
                drawCassetteWindow(ctx, scene, below: true)
                let l = cassetteLayout(scene)
                hubs = (l.leftHub, l.rightHub, l.hubRadius, l.maxTapeRadius)
            }
            let radii = tapeRadii(hub: hubs.hub, maxTape: hubs.maxTape,
                                  progress: options.parked ? 0 : options.progress)
            for (centre, radius) in [(hubs.left, radii.supply), (hubs.right, radii.takeUp)] {
                if let reel = renderReel(hub: hubs.hub, maxTape: hubs.maxTape,
                                         tapeRadius: radius) {
                    let side = reel.frame.width
                    ctx.draw(reel.image, in: CGRect(x: centre.x - side / 2,
                                                    y: centre.y - side / 2,
                                                    width: side, height: side))
                }
            }
            if options.medium == .walkman {
                drawWalkmanWindow(ctx, walkmanLayout(scene), artwork: nil,
                                  options: options, below: false)
            } else {
                drawCassetteWindow(ctx, scene, below: false)
            }
        } else {
            drawRecordShadow(ctx, scene)
            drawDisc(ctx, center: scene.platterCenter, radius: scene.discRadius,
                     artwork: artwork, options: options)
            drawTonearm(ctx, scene, options: options)
        }
        drawControls(ctx, scene, options: options)

        guard let flat = ctx.makeImage() else { return nil }
        return finishFlat(flat, options: options, scene: scene)
    }

    /// The theme treatments for the single-image path, shared with the hidden-scene case so
    /// a bare wallpaper still gets dithered, screened or toned like everything else.
    private func finishFlat(_ flat: CGImage, options: RenderOptions,
                            scene: Scene) -> CGImage? {
        if options.theme.isOneBit {
            return macDither(flat, sceneOrigin: .zero,
                             sceneHeight: options.pixelSize.height) ?? flat
        }
        if options.theme.isLeadedGlass {
            guard let leaded = glassify(flat, accent: options.accent,
                                        lightFrom: CGPoint(x: 0.34, y: 0.74)) else { return flat }
            guard let lattice = renderGlassLattice(pixelSize: options.pixelSize),
                  let out = CGContext(data: nil, width: Int(options.pixelSize.width), height: Int(options.pixelSize.height), bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return leaded }
            let full = CGRect(origin: .zero, size: options.pixelSize)
            out.draw(leaded, in: full)
            out.draw(lattice, in: full)
            return out.makeImage() ?? leaded
        }
        if options.theme == .frontPage {
            return renderFrontPage(scene: flat, pixelSize: options.pixelSize,
                                   album: options.album, artist: options.artist) ?? flat
        }
        if options.theme.compositesFlat {
            return renderTerminal(scene: flat, pixelSize: options.pixelSize) ?? flat
        }
        guard options.theme.isMonochrome else { return flat }
        guard let toned = noirTone(flat),
              let lit = CGContext(data: nil, width: Int(options.pixelSize.width), height: Int(options.pixelSize.height), bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return flat }
        let full = CGRect(origin: .zero, size: options.pixelSize)
        lit.draw(toned, in: full)
        if let overlay = renderNoirLight(pixelSize: options.pixelSize, scene: scene) {
            lit.draw(overlay, in: full)
        }
        return lit.makeImage() ?? flat
    }

    /// The same scene split into three pieces so Core Animation can spin the record
    /// on its own, without redrawing anything else.
    struct SceneLayers {
        var backdrop: CGImage
        /// Square, transparent outside the disc; rotates about its own centre.
        var record: CGImage
        var recordFrame: CGRect
        var arm: CGImage
        var armFrame: CGRect
        /// Full-screen lighting pass drawn above the scene — Noir's blind shadows. Static,
        /// so the bars don't turn with the record.
        var overlay: CGImage?
        /// Cassette reels. Each turns at its own rate, so they can't share the record's
        /// single rotation.
        var reels: [Reel] = []
    }

    struct Reel {
        var image: CGImage
        /// Centre in scene pixels; the layer is square and rotates about its middle.
        var center: CGPoint
        var side: CGFloat
        var secondsPerTurn: Double
    }

    /// The cassette scene. Shares the desk, sleeve and deck plate with the turntable — only
    /// the object on the plinth differs.
    private func cassetteLayers(_ scene: Scene, backdropCtx: CGContext, artwork: CGImage,
                                options: RenderOptions) -> [Reel] {
        let lineWork = options.theme.drawsAsLineWork
        // Hub geometry comes from whichever tape body is loaded; the spool maths is shared.
        let hubs: (left: CGPoint, right: CGPoint, hub: CGFloat, maxTape: CGFloat)
        if options.medium == .walkman {
            let l = walkmanLayout(scene)
            hubs = (l.leftHub, l.rightHub, l.hubRadius, l.maxTapeRadius)
        } else {
            let l = cassetteLayout(scene)
            hubs = (l.leftHub, l.rightHub, l.hubRadius, l.maxTapeRadius)
            if !lineWork {
                // The dark cavity the spools sit in. Blueprint outlines the window instead.
                drawCassetteWindow(backdropCtx, scene, below: true)
            }
        }
        let radii = tapeRadii(hub: hubs.hub, maxTape: hubs.maxTape,
                              progress: options.parked ? 0 : options.progress)

        var reels: [Reel] = []
        for (center, radius) in [(hubs.left, radii.supply), (hubs.right, radii.takeUp)] {
            let drawn = lineWork
                ? renderBlueprintReel(hub: hubs.hub, maxTape: hubs.maxTape,
                                      tapeRadius: radius, unit: options.pixelSize.height)
                : renderReel(hub: hubs.hub, maxTape: hubs.maxTape, tapeRadius: radius)
            guard let drawn else { continue }
            reels.append(Reel(image: drawn.image, center: center, side: drawn.frame.width,
                              secondsPerTurn: reelSecondsPerTurn(maxTape: hubs.maxTape,
                                                                 radius: radius)))
        }
        return reels
    }

    func renderLayers(artwork: CGImage, options: RenderOptions) -> SceneLayers? {
        let w = Int(options.pixelSize.width.rounded())
        let h = Int(options.pixelSize.height.rounded())
        guard w > 64, h > 64 else { return nil }
        let scene = layout(for: CGSize(width: w, height: h), placement: options.placement)

        // Checked before the desk pass, not after: this branch calls `render`, which draws
        // its own desk, so doing it later meant paying for the expensive per-pixel surface
        // twice per scene.
        if options.theme.compositesFlat {
            guard let composite = render(artwork: artwork, options: options),
                  let blank = transparentContext(width: 1, height: 1)?.makeImage()
            else { return nil }
            return SceneLayers(backdrop: composite, record: blank, recordFrame: .zero,
                               arm: blank, armFrame: .zero, overlay: nil)
        }

        // --- backdrop: everything that never moves ---
        let bytesPerRow = w * 4
        guard let buffer = calloc(h * bytesPerRow, 1) else { return nil }
        defer { free(buffer) }
        drawDesk(into: buffer.assumingMemoryBound(to: UInt8.self),
                 width: w, height: h, bytesPerRow: bytesPerRow,
                 scene: scene, options: options, artwork: artwork)
        guard let backdropCtx = CGContext(
            data: buffer, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                        CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        backdropCtx.setAllowsAntialiasing(true)
        backdropCtx.interpolationQuality = .high
        drawBackgroundImage(backdropCtx, options: options)

        if options.placement.isHidden {
            guard let bare = backdropCtx.makeImage(),
                  let blank = transparentContext(width: 1, height: 1)?.makeImage()
            else { return nil }
            return finish(options: options, scene: scene, backdrop: bare,
                          record: blank, recordFrame: .zero, arm: blank, armFrame: .zero,
                          reels: [], mediumOverlay: nil)
        }

        if options.theme.drawsAsLineWork {
            drawBlueprintBackdrop(backdropCtx, scene, artwork: artwork, options: options)
            switch options.medium {
            case .cassette:
                drawBlueprintCassette(backdropCtx, scene, artwork: artwork, options: options)
            case .walkman:
                drawBlueprintWalkman(backdropCtx, scene, artwork: artwork, options: options)
            case .vinyl:
                break
            }
        } else {
            if options.theme == .webs {
                drawWebs(backdropCtx, size: CGSize(width: w, height: h))
            }
            drawSleeve(backdropCtx, scene, artwork: artwork, options: options)
            drawPlinth(backdropCtx, scene, options: options)
            switch options.medium {
            case .cassette:
                drawCassetteDeck(backdropCtx, scene, artwork: artwork, options: options)
            case .walkman:
                drawWalkman(backdropCtx, scene, artwork: artwork, options: options)
            case .vinyl:
                drawRecordShadow(backdropCtx, scene)
            }
            drawControls(backdropCtx, scene, options: options)
        }
        // The cassette contributes its reels and the glass over its window, but must *not*
        // return here: the theme post-processes below (screen, glassify, tone) have to run
        // whatever medium is loaded. Returning early was why Front page, Stained glass and
        // Noir all lost their treatment on cassette.
        var reels: [Reel] = []
        var mediumOverlay: CGImage?
        let onCassette = options.medium.isTape
        if onCassette {
            reels = cassetteLayers(scene, backdropCtx: backdropCtx, artwork: artwork,
                                   options: options)
            // A drawing has no window glass to catch the light, so Blueprint skips the
            // overlay the photoreal shell needs.
            if !options.theme.drawsAsLineWork {
                guard let glassCtx = transparentContext(width: w, height: h) else { return nil }
                if options.medium == .walkman {
                    drawWalkmanWindow(glassCtx, walkmanLayout(scene), artwork: nil,
                                      options: options, below: false)
                } else {
                    drawCassetteWindow(glassCtx, scene, below: false)
                }
                mediumOverlay = glassCtx.makeImage()
            }
        }
        guard let backdrop = backdropCtx.makeImage() else { return nil }

        // --- the record, drawn centred in its own square canvas ---
        let discRect = onCassette ? .zero : recordFrame(scene)
        let armRectFinal = onCassette ? CGRect.zero : armFrame(scene)
        if onCassette {
            guard let blank = transparentContext(width: 1, height: 1)?.makeImage()
            else { return nil }
            return finish(options: options, scene: scene, backdrop: backdrop,
                          record: blank, recordFrame: discRect,
                          arm: blank, armFrame: armRectFinal,
                          reels: reels, mediumOverlay: mediumOverlay)
        }
        let _ = armRectFinal
        guard let discCtx = transparentContext(width: Int(discRect.width),
                                              height: Int(discRect.height)) else { return nil }
        // Draw the disc about the frame's true centre, so rotation stays concentric even
        // after the frame is snapped to the pixel grid.
        let discCentre = CGPoint(x: scene.platterCenter.x - discRect.minX,
                                 y: scene.platterCenter.y - discRect.minY)
        if options.theme.drawsAsLineWork {
            drawBlueprintDisc(discCtx, center: discCentre, radius: scene.discRadius,
                              artwork: artwork, unit: options.pixelSize.height)
        } else {
            drawDisc(discCtx, center: discCentre, radius: scene.discRadius,
                     artwork: artwork, options: options)
        }
        guard let record = discCtx.makeImage() else { return nil }

        // --- the tonearm, in a canvas the size of the plinth ---
        let armRect = armFrame(scene)
        guard let armCtx = transparentContext(width: Int(armRect.width),
                                              height: Int(armRect.height))
        else { return nil }
        armCtx.translateBy(x: -armRect.minX, y: -armRect.minY)
        if options.theme.drawsAsLineWork {
            drawBlueprintArm(armCtx, scene, options: options)
        } else {
            var armOptions = options
            if options.theme.armRotates {
                armOptions.progress = Self.armReferenceProgress
                armOptions.parked = false
            }
            drawTonearm(armCtx, scene, options: armOptions)
        }
        guard let arm = armCtx.makeImage() else { return nil }

        return finish(options: options, scene: scene, backdrop: backdrop,
                      record: record, recordFrame: discRect,
                      arm: arm, armFrame: armRect,
                      reels: reels, mediumOverlay: mediumOverlay)
    }

    /// Applies the theme's treatment to every moving part, whatever the medium supplied, and
    /// stacks the medium's own overlay under the theme's. One place, so adding a medium can't
    /// silently bypass a theme again.
    private func finish(options: RenderOptions, scene: Scene, backdrop: CGImage,
                        record: CGImage, recordFrame: CGRect,
                        arm: CGImage, armFrame: CGRect,
                        reels: [Reel], mediumOverlay: CGImage?) -> SceneLayers? {
        var backdrop = backdrop, record = record, arm = arm
        var reels = reels
        var mediumOverlay = mediumOverlay
        var themeOverlay: CGImage?

        /// Applies a treatment to a layer, but leaves placeholders alone. On cassette the
        /// record and arm are 1x1 stand-ins with zero frames, and `glassify` refuses images
        /// that small — which aborted the whole scene and left the desktop black.
        func treat(_ image: CGImage, _ frame: CGRect,
                   _ transform: (CGImage) -> CGImage?) -> CGImage {
            guard frame != .zero else { return image }
            return transform(image) ?? image
        }

        switch options.theme {
        case .frontPage:
            let height = options.pixelSize.height
            guard let sBackdrop = frontPageScreen(backdrop, sceneOrigin: .zero,
                                                  sceneHeight: height) else { return nil }
            let sRecord = treat(record, recordFrame) {
                frontPageScreen($0, sceneOrigin: recordFrame.origin, sceneHeight: height)
            }
            let sArm = treat(arm, armFrame) {
                frontPageScreen($0, sceneOrigin: armFrame.origin, sceneHeight: height)
            }
            // Masthead is line art, set on top of the screened backdrop.
            guard let plate = transparentContext(width: Int(options.pixelSize.width),
                                                 height: Int(options.pixelSize.height))
            else { return nil }
            plate.draw(sBackdrop, in: CGRect(origin: .zero, size: options.pixelSize))
            drawFrontPageFurniture(plate, pixelSize: options.pixelSize,
                                   album: options.album, artist: options.artist)
            guard let pressed = plate.makeImage() else { return nil }
            backdrop = pressed; record = sRecord; arm = sArm
            reels = reels.map { reel in
                let origin = CGPoint(x: reel.center.x - reel.side / 2,
                                     y: reel.center.y - reel.side / 2)
                var out = reel
                if let screened = frontPageScreen(reel.image, sceneOrigin: origin,
                                                  sceneHeight: height) { out.image = screened }
                return out
            }
            if let glass = mediumOverlay {
                mediumOverlay = frontPageScreen(glass, sceneOrigin: .zero, sceneHeight: height)
            }

        case .glass:
            let light = CGPoint(x: 0.34, y: 0.74)
            guard let gBackdrop = glassify(backdrop, accent: options.accent, lightFrom: light)
            else { return nil }
            let gRecord = treat(record, recordFrame) {
                glassify($0, accent: options.accent, lightFrom: light)
            }
            let gArm = treat(arm, armFrame) {
                glassify($0, accent: options.accent, lightFrom: light)
            }
            backdrop = gBackdrop; record = gRecord; arm = gArm
            reels = reels.map { reel in
                var out = reel
                if let leaded = glassify(reel.image, accent: options.accent,
                                         lightFrom: light) { out.image = leaded }
                return out
            }
            themeOverlay = renderGlassLattice(pixelSize: options.pixelSize)

        case .macBits:
            let height = options.pixelSize.height
            guard let dBackdrop = macDither(backdrop, sceneOrigin: .zero,
                                           sceneHeight: height) else { return nil }
            let dRecord = treat(record, recordFrame) {
                macDither($0, sceneOrigin: recordFrame.origin, sceneHeight: height)
            }
            let dArm = treat(arm, armFrame) {
                macDither($0, sceneOrigin: armFrame.origin, sceneHeight: height)
            }
            backdrop = dBackdrop; record = dRecord; arm = dArm
            reels = reels.map { reel in
                var out = reel
                let origin = CGPoint(x: reel.center.x - reel.side / 2,
                                     y: reel.center.y - reel.side / 2)
                if let dithered = macDither(reel.image, sceneOrigin: origin,
                                            sceneHeight: height) { out.image = dithered }
                return out
            }
            if let glass = mediumOverlay {
                mediumOverlay = macDither(glass, sceneOrigin: .zero, sceneHeight: height)
            }

        case .noir:
            guard let tBackdrop = noirTone(backdrop) else { return nil }
            let tRecord = treat(record, recordFrame) { noirTone($0) }
            let tArm = treat(arm, armFrame) { noirTone($0) }
            backdrop = tBackdrop; record = tRecord; arm = tArm
            reels = reels.map { reel in
                var out = reel
                if let toned = noirTone(reel.image) { out.image = toned }
                return out
            }
            if let glass = mediumOverlay { mediumOverlay = noirTone(glass) }
            themeOverlay = renderNoirLight(pixelSize: options.pixelSize, scene: scene)

        default:
            break
        }

        // Both overlays are full-screen and transparent, so they stack: the medium's glass
        // sits over its own moving parts, and the theme's light or leading sits over
        // everything.
        var overlay = mediumOverlay ?? themeOverlay
        if let mediumOverlay, let themeOverlay,
           let ctx = transparentContext(width: Int(options.pixelSize.width),
                                        height: Int(options.pixelSize.height)) {
            let full = CGRect(origin: .zero, size: options.pixelSize)
            ctx.draw(mediumOverlay, in: full)
            ctx.draw(themeOverlay, in: full)
            overlay = ctx.makeImage()
        }

        return SceneLayers(backdrop: backdrop, record: record, recordFrame: recordFrame,
                           arm: arm, armFrame: armFrame, overlay: overlay, reels: reels)
    }

    /// Renders the current lyric line (and a dimmer preview of the next) into the empty
    /// band above the turntable. That strip is chosen deliberately: the bottom of the
    /// screen belongs to the Dock, and the middle is the scene itself.
    func renderLyrics(current: String, next: String?, pixelSize: CGSize,
                      theme: Theme = .walnut, placement: ScenePlacement = .full,
                      background: CGImage? = nil, lyricPlacement: LyricPlacement = .auto,
                      sizeScale: CGFloat = 1, fontName: String? = nil)
        -> (image: CGImage, frame: CGRect)? {
        let w = Int(pixelSize.width.rounded()), h = Int(pixelSize.height.rounded())
        guard w > 64, h > 64 else { return nil }
        let scene = layout(for: pixelSize, placement: placement)

        // `h` is already the integer pixel height above; this is the float form.
        let screenH = pixelSize.height
        let menuBarAllowance = screenH * 0.028
        let bandBottom: CGFloat
        let bandTop: CGFloat
        switch lyricPlacement {
        case .auto:
            // With the deck shrunk into a corner — or gone — there is no plinth to sit
            // above, and anchoring to one would drop the line into the middle of the
            // wallpaper. Fall back to an upper band clear of the menu bar and the Dock.
            bandBottom = placement == .full ? scene.plinth.maxY : screenH * 0.60
            bandTop = screenH - menuBarAllowance
        case .top:
            bandBottom = screenH * 0.74
            bandTop = screenH - menuBarAllowance
        case .centre:
            bandBottom = screenH * 0.42
            bandTop = screenH * 0.60
        case .bottom:
            // Above the Dock, which sits along the bottom edge.
            bandBottom = screenH * 0.045
            bandTop = screenH * 0.235
        }
        guard bandTop - bandBottom > screenH * 0.045 else { return nil }

        let frame = CGRect(x: 0, y: bandBottom,
                           width: pixelSize.width, height: bandTop - bandBottom).integral
        guard let ctx = transparentContext(width: Int(frame.width),
                                           height: Int(frame.height))
        else { return nil }

        let bodySize = min(pixelSize.height * 0.0345 * sizeScale, frame.height * 0.34)
        let nextSize = bodySize * 0.66
        let centerX = frame.width / 2

        // Anchor the block to the bottom of the band — just above the turntable — rather
        // than centring it. Sitting near the deck reads as part of the scene; floating
        // mid-band reads as a caption stuck under the menu bar.
        let padding = bodySize * 0.85
        let nextY = padding + nextSize / 2
        let currentY = next == nil ? nextY : nextY + bodySize * 1.24

        // White type with a dark halo works on every dark theme, but would disappear on
        // marble — so the light theme inverts to dark ink with a light halo.
        // A custom wallpaper can be any brightness, and a single average over the whole
        // image is the wrong question — what matters is what sits *behind the line*. A photo
        // of dark trees under a bright sky averages mid-grey while the band itself is pale.
        let darkInk = theme.prefersDarkText
            || (background.map { brightnessBehind($0, band: frame, screen: pixelSize) > 0.58 }
                ?? false)
        let mainColor = darkInk ? rgb(30, 26, 22, 0.94) : rgb(255, 253, 247, 0.98)
        let nextColor = darkInk ? rgb(48, 42, 36, 0.58) : rgb(255, 252, 245, 0.52)
        let halo = darkInk ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.80)
                           : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.70)
        let haloNext = darkInk ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.70)
                               : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.60)

        ctx.withState {
            ctx.setShadow(offset: CGSize(width: 0, height: darkInk ? 0 : -bodySize * 0.05),
                          blur: bodySize * 0.50, color: halo)
            ctx.drawText(current, centeredAt: CGPoint(x: centerX, y: currentY),
                         size: bodySize, weight: .semibold,
                         color: mainColor, kern: bodySize * 0.005,
                         maxWidth: frame.width * 0.78, fontName: fontName)
        }
        if let next {
            ctx.withState {
                ctx.setShadow(offset: CGSize(width: 0, height: darkInk ? 0 : -nextSize * 0.05),
                              blur: nextSize * 0.50, color: haloNext)
                ctx.drawText(next, centeredAt: CGPoint(x: centerX, y: nextY),
                             size: nextSize, weight: .medium,
                             color: nextColor, maxWidth: frame.width * 0.72,
                             fontName: fontName)
            }
        }

        // Deliberately not toned for Noir: the lyric line is the one element that has to
        // stay legible regardless of what the lighting pass is doing.
        guard let image = ctx.makeImage() else { return nil }
        return (image, frame)
    }

    // MARK: Tonearm as a rotation

    /// The arm bitmap is drawn once at this progress; every other position is reached by
    /// rotating the layer about the pivot, which is what a real pivoted arm does anyway.
    static let armReferenceProgress: Double = 0

    func armPivot(_ scene: Scene) -> CGPoint {
        scene.platterCenter + CGPoint.polar(scene.discRadius * 1.45, 33)
    }

    /// Bearing of the arm, pivot → stylus, for a given groove position.
    private func armBearing(_ scene: Scene, progress: Double, parked: Bool) -> CGFloat {
        let R = scene.discRadius
        let pivot = armPivot(scene)
        let radius: CGFloat = parked
            ? R * 1.12
            : R * CGFloat(lerp(0.93, 0.40, clamp01(progress)))
        let tip = stylusPoint(center: scene.platterCenter, pivot: pivot,
                              armLength: R * 1.20, radius: radius)
        return atan2(tip.y - pivot.y, tip.x - pivot.x)
    }

    /// Rotation to apply to the arm layer, relative to the bitmap's reference orientation.
    func armRotation(pixelSize: CGSize, progress: Double, parked: Bool) -> CGFloat {
        let scene = layout(for: pixelSize)
        return armBearing(scene, progress: progress, parked: parked)
             - armBearing(scene, progress: Self.armReferenceProgress, parked: false)
    }

    /// The pivot expressed as a unit position inside the arm layer, for its anchorPoint.
    func armAnchor(pixelSize: CGSize) -> CGPoint {
        let scene = layout(for: pixelSize)
        let frame = armFrame(scene)
        let pivot = armPivot(scene)
        return CGPoint(x: (pivot.x - frame.minX) / frame.width,
                       y: (pivot.y - frame.minY) / frame.height)
    }

    /// Mean luminance of the wallpaper *within the lyric band*, with the same cover-crop
    /// the background is drawn with.
    private func brightnessBehind(_ image: CGImage, band: CGRect, screen: CGSize) -> Double {
        let cols = 40, rows = 10
        let bpr = cols * 4
        var buf = [UInt8](repeating: 0, count: rows * bpr)
        buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: cols, height: rows,
                                      bitsPerComponent: 8, bytesPerRow: bpr,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return }
            ctx.interpolationQuality = .medium
            // Place the whole screen in band-local coordinates, so only the band is sampled.
            let sx = CGFloat(cols) / band.width, sy = CGFloat(rows) / band.height
            ctx.drawFilling(image, in: CGRect(x: -band.minX * sx, y: -band.minY * sy,
                                              width: screen.width * sx,
                                              height: screen.height * sy))
        }
        var sum = 0.0
        for i in stride(from: 0, to: buf.count, by: 4) {
            sum += (0.28 * Double(buf[i]) + 0.62 * Double(buf[i + 1])
                    + 0.10 * Double(buf[i + 2])) / 255
        }
        return sum / Double(cols * rows)
    }

    /// Just the tonearm. Redrawn on its own as the needle tracks inward, which keeps
    /// the spinning record layer untouched.
    func renderArm(options: RenderOptions) -> (image: CGImage, frame: CGRect)? {
        let w = Int(options.pixelSize.width.rounded())
        let h = Int(options.pixelSize.height.rounded())
        guard w > 64, h > 64 else { return nil }
        let scene = layout(for: CGSize(width: w, height: h), placement: options.placement)
        let frame = armFrame(scene)
        var options = options
        if options.theme.armRotates {
            // Always the reference pose; the layer's rotation supplies the position.
            options.progress = Self.armReferenceProgress
            options.parked = false
        }
        guard let ctx = transparentContext(width: Int(frame.width),
                                           height: Int(frame.height))
        else { return nil }
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        if options.theme.drawsAsLineWork {
            drawBlueprintArm(ctx, scene, options: options)
        } else {
            drawTonearm(ctx, scene, options: options)
        }
        guard let image = ctx.makeImage() else { return nil }
        if options.theme.isMonochrome, let toned = noirTone(image) { return (toned, frame) }
        return (image, frame)
    }

    /// The app icon: a record on a linen plinth, drawn at whatever size is asked for
    /// rather than downscaled, so the small sizes stay crisp.
    func renderIcon(side: Int) -> CGImage? {
        guard let ctx = transparentContext(width: side, height: side) else { return nil }
        let s = Double(side)
        let plate = CGRect(x: s * 0.055, y: s * 0.055, width: s * 0.89, height: s * 0.89)
        let radius = plate.width * 0.225

        ctx.withState {
            ctx.dropShadow(dx: 0, dy: -s * 0.012, blur: s * 0.030, alpha: 0.28)
            ctx.fillRoundedRect(plate, radius: radius, color: rgb(232, 228, 218))
        }
        ctx.withState {
            ctx.clipToRoundedRect(plate, radius: radius)
            if side >= 128, let weave = Self.linenTile {
                ctx.withState {
                    ctx.setAlpha(0.5)
                    ctx.draw(weave, in: CGRect(x: plate.minX, y: plate.minY,
                                               width: 256, height: 256), byTiling: true)
                }
            }
            ctx.axialGradient(from: CGPoint(x: plate.minX, y: plate.maxY),
                              to: CGPoint(x: plate.maxX, y: plate.minY),
                              colors: [rgb(255, 255, 255, 0.55), rgb(255, 255, 255, 0.0),
                                       rgb(90, 76, 58, 0.10), rgb(90, 76, 58, 0.26)],
                              locations: [0, 0.40, 0.76, 1])
        }

        let c = CGPoint(x: plate.midX, y: plate.midY)
        let R = plate.width * 0.385
        ctx.fillCircle(center: c, radius: R * 1.055, color: rgb(198, 192, 180))
        ctx.withState {
            ctx.dropShadow(dx: R * 0.02, dy: -R * 0.05, blur: R * 0.09, alpha: 0.45)
            ctx.fillCircle(center: c, radius: R, color: rgb(17, 17, 21))
        }
        drawDisc(ctx, center: c, radius: R, artwork: nil)
        return ctx.makeImage()
    }

    /// Flattens already-rendered layers into one image for the still desktop picture.
    /// Compositing three finished layers is a handful of blits; re-running `render` would
    /// repeat the per-pixel desk pass, which is the expensive part of the whole scene.
    /// This also makes the still frame match the live stage exactly, since it stacks the
    /// same layers in the same order.
    func flatten(_ layers: SceneLayers, pixelSize: CGSize) -> CGImage? {
        let w = Int(pixelSize.width.rounded()), h = Int(pixelSize.height.rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(layers.backdrop, in: CGRect(origin: .zero, size: pixelSize))
        ctx.draw(layers.record, in: layers.recordFrame)
        ctx.draw(layers.arm, in: layers.armFrame)
        if let overlay = layers.overlay {
            ctx.draw(overlay, in: CGRect(origin: .zero, size: pixelSize))
        }
        return ctx.makeImage()
    }

    func transparentContext(width: Int, height: Int) -> CGContext? {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                        CGBitmapInfo.byteOrder32Big.rawValue)
        ctx?.setAllowsAntialiasing(true)
        ctx?.interpolationQuality = .high
        return ctx
    }

    // MARK: Desk — per-pixel wood, light shafts, vignette

    private func drawDesk(into px: UnsafeMutablePointer<UInt8>,
                          width w: Int, height h: Int, bytesPerRow: Int,
                          scene: Scene, options: RenderOptions, artwork: CGImage?) {
        switch options.theme {
        case .walnut, .terminal:
            drawWoodDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow)
        case .frontPage:
            drawPaperDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow)
        case .glass:
            drawGlassDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow)
        case .noir:
            drawNoirDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow)
        case .marble:
            drawMarbleDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow)
        case .macBits:
            // Flat 50% grey. Under an ordered dither that becomes an exact checkerboard —
            // which is precisely the old desktop pattern, for free.
            for y in 0..<h {
                let row = px + y * bytesPerRow
                for x in 0..<w {
                    let o = row + x * 4
                    o[0] = 128; o[1] = 128; o[2] = 128; o[3] = 255
                }
            }
        case .synthwave:
            drawSynthDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow, scene: scene)
        case .custom:
            // Just a floor. The user's image needs a CGContext to draw into, so it goes on
            // in `drawBackgroundImage` once one exists; this only shows if that fails.
            for y in 0..<h {
                let row = px + y * bytesPerRow
                for x in 0..<w {
                    let o = row + x * 4
                    o[0] = 16; o[1] = 16; o[2] = 20; o[3] = 255
                }
            }
        case .midnight:
            drawMidnightDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow,
                             scene: scene, accent: options.accent)
        case .webs:
            drawWebDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow, scene: scene)
        case .blueprint:
            drawBlueprintPaper(into: px, width: w, height: h, bytesPerRow: bytesPerRow)
        case .ambient:
            drawAmbientDesk(into: px, width: w, height: h, bytesPerRow: bytesPerRow,
                            scene: scene, artwork: artwork, accent: options.accent)
        }
    }

    /// Comic-book night: a deep navy field with Ben-Day halftone dots and a red spotlight
    /// on the deck. The webs themselves are vector work, added in `drawWebs` once the
    /// bitmap pass is wrapped in a context.
    private func drawWebDesk(into px: UnsafeMutablePointer<UInt8>,
                             width w: Int, height h: Int, bytesPerRow: Int, scene: Scene) {
        let fw = Double(w), fh = Double(h)
        let aspect = fw / fh

        // Halftone cell scales with the display so the dots stay the same visual size.
        let cell = max(6.0, fh * 0.0085)
        let dotRadius = cell * 0.30

        let deep = (r: 8.0, g: 11.0, b: 26.0)        // ink-dark navy
        let lift = (r: 30.0, g: 46.0, b: 104.0)      // comic blue in the lit areas
        let red = (r: 226.0, g: 40.0, b: 48.0)

        let glowX = scene.platterCenter.x / fw
        let glowY = scene.platterCenter.y / fh

        for y in 0..<h {
            let v = 1 - Double(y) / fh              // bottom-origin, matching `scene`
            let row = px + y * bytesPerRow

            for x in 0..<w {
                let u = Double(x) / fw

                // --- blue wash strongest toward the top, like a night sky ---
                let sky = pow(smoothstep(-0.15, 1.0, v), 1.5)
                var r = lerp(deep.r, lift.r, sky * 0.85)
                var g = lerp(deep.g, lift.g, sky * 0.85)
                var b = lerp(deep.b, lift.b, sky * 0.85)

                // --- red spotlight on the deck ---
                let dx = (u - glowX) * aspect
                let dy = v - glowY
                // Wide on purpose: a tight glow centred on the platter is completely
                // hidden by the plinth sitting on top of it, so it has to spill past
                // the deck's edges to read at all.
                let dist = sqrt(dx * dx + dy * dy) / 1.25
                let spot = pow(1 - clamp01(dist), 2.0)
                r += red.r * spot * 0.52
                g += red.g * spot * 0.30
                b += red.b * spot * 0.26

                // --- Ben-Day dots: denser where the field is brighter, as in print ---
                let cx = Double(x).truncatingRemainder(dividingBy: cell) - cell / 2
                let cy = Double(y).truncatingRemainder(dividingBy: cell) - cell / 2
                let d = sqrt(cx * cx + cy * cy)
                let ink = 1 - smoothstep(dotRadius - 0.9, dotRadius + 0.9, d)
                let dotStrength = (0.035 + sky * 0.075 + spot * 0.10) * ink
                r += 255 * dotStrength * 0.42
                g += 255 * dotStrength * 0.50
                b += 255 * dotStrength * 0.62

                // --- vignette ---
                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                let rad = sqrt(vx * vx * 0.9 + vy * vy)
                let fade = 1 - 0.58 * smoothstep(0.50, 1.42, rad)
                r *= fade; g *= fade; b *= fade

                let o = row + x * 4
                o[0] = UInt8(min(max(r, 0), 255))
                o[1] = UInt8(min(max(g, 0), 255))
                o[2] = UInt8(min(max(b, 0), 255))
                o[3] = 255
            }
        }
    }

    private func drawWoodDesk(into px: UnsafeMutablePointer<UInt8>,
                              width w: Int, height h: Int, bytesPerRow: Int) {
        let fw = Double(w), fh = Double(h)
        let shaftPeriod = 0.62                   // in fractions of the width
        let shaftSin = 0.891, shaftCos = 0.454   // ~63° bars, top-left → bottom-right

        // Wood palette: deep walnut through to sunlit teak.
        let dark = (r: 132.0, g: 72.0, b: 30.0)
        let mid = (r: 176.0, g: 103.0, b: 45.0)
        let light = (r: 208.0, g: 136.0, b: 70.0)

        for y in 0..<h {
            let fy = Double(y)
            let v = fy / fh
            let row = px + y * bytesPerRow

            // Grain wanders slightly down the length of the board.
            let wobble = (sin(v * 5.2) * 0.010 + fbm(v * 3.1, octaves: 2, seed: 41) * 0.014)

            for x in 0..<w {
                let fx = Double(x)
                let u = fx / fw

                // --- grain: broad bands, fine streaks, the odd dark growth ring ---
                let gx = u + wobble
                var g = fbm(gx * 14, octaves: 3, seed: 3) * 0.54
                     + fbm(gx * 76, octaves: 2, seed: 9) * 0.28
                     + valueNoise(gx * 300, seed: 23) * 0.18     // hairline grain
                g = 0.5 + (g - 0.5) * 1.05
                let ribbon = smoothstep(0.64, 0.88, fbm(gx * 30, octaves: 2, seed: 17))
                g = clamp01(g - ribbon * 0.34)

                var r: Double, gg: Double, b: Double
                if g < 0.5 {
                    let t = g / 0.5
                    r = lerp(dark.r, mid.r, t); gg = lerp(dark.g, mid.g, t); b = lerp(dark.b, mid.b, t)
                } else {
                    let t = (g - 0.5) / 0.5
                    r = lerp(mid.r, light.r, t); gg = lerp(mid.g, light.g, t); b = lerp(mid.b, light.b, t)
                }

                // --- ambient shape: daylight from the upper left, plus a vignette ---
                var lightness = 1.0
                lightness += 0.13 * (1 - clamp01(u * 0.6 + (1 - v) * 0.4))
                lightness -= 0.09 * clamp01(u * 0.6 + v * 0.4 - 0.45)
                let dx = (u - 0.5) * 2, dy = (v - 0.5) * 2
                let rad = sqrt(dx * dx * 0.85 + dy * dy)
                lightness -= 0.30 * smoothstep(0.50, 1.35, rad)

                // --- diagonal window-blind shadows ---
                // Shade isn't just darker wood: it loses saturation and cools off,
                // while the sunlit stretches gain warmth. That contrast is what makes
                // the bars read as light rather than as more grain.
                let s = (u * shaftSin - (fy / fw) * shaftCos) / shaftPeriod
                let t = s - floor(s)
                let bar = 1 - smoothstep(0.06, 0.23, abs(t - 0.5))
                let sun = 1 - bar

                let lum = 0.30 * r + 0.59 * gg + 0.11 * b
                let sat = 1 - 0.34 * bar
                r = lum + (r - lum) * sat
                gg = lum + (gg - lum) * sat
                b = lum + (b - lum) * sat

                lightness *= 1 - 0.38 * bar
                r *= lightness * (1 + 0.07 * sun)
                gg *= lightness * (1 + 0.02 * sun)
                b *= lightness * (1 - 0.07 * sun + 0.10 * bar)

                let o = row + x * 4
                o[0] = UInt8(min(max(r, 0), 255))
                o[1] = UInt8(min(max(gg, 0), 255))
                o[2] = UInt8(min(max(b, 0), 255))
                o[3] = 255
            }
        }
    }

    /// The dark theme. Kept as a physical surface rather than a flat gradient — a faint
    /// brushed grain and a vignette are what stop a near-black desktop reading as "screen
    /// off" — then tinted with a bloom in the cover's own colour, the way Spotify's
    /// now-playing view takes its gradient from the artwork.
    private func drawMidnightDesk(into px: UnsafeMutablePointer<UInt8>,
                                  width w: Int, height h: Int, bytesPerRow: Int,
                                  scene: Scene, accent: Accent) {
        let fw = Double(w), fh = Double(h)

        // Bloom centred on the platter: the record is the light source of the scene.
        // Note the buffer is indexed top-down while `scene` is in Core Graphics'
        // bottom-origin space, so rows are converted before comparing against it.
        let glowX = scene.platterCenter.x / fw
        let glowY = scene.platterCenter.y / fh
        let glowRadius = 0.82
        let aspect = fw / fh

        let base = (r: 15.0, g: 15.0, b: 18.0)

        for y in 0..<h {
            let v = 1 - Double(y) / fh          // 0 at the bottom, matching `scene`
            let row = px + y * bytesPerRow

            // Vertical wash: colour gathers toward the top, like Spotify's gradient.
            let vertical = smoothstep(0.05, 0.95, v)

            for x in 0..<w {
                let u = Double(x) / fw

                // --- brushed surface: broad sweeps plus fine tooth ---
                let sweep = fbm(u * 6 + v * 1.5, octaves: 3, seed: 61)
                let tooth = valueNoise((u * fw + v * 140) * 0.9, seed: 77)
                let grain = (sweep - 0.5) * 5.0 + (tooth - 0.5) * 4.0

                var r = base.r + grain
                var g = base.g + grain
                var b = base.b + grain * 1.15      // shadows lean cool

                // --- vertical accent wash ---
                let washStrength = vertical * 0.34
                r += accent.r * washStrength * 0.46
                g += accent.g * washStrength * 0.44
                b += accent.b * washStrength * 0.52

                // --- radial bloom behind the deck ---
                let dx = (u - glowX) * aspect
                let dy = v - glowY
                let dist = sqrt(dx * dx + dy * dy) / glowRadius
                let bloom = pow(1 - clamp01(dist), 2.2) * 0.52
                r += accent.r * bloom
                g += accent.g * bloom
                b += accent.b * bloom

                // --- vignette, so the edges fall away into the room ---
                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                let rad = sqrt(vx * vx * 0.9 + vy * vy)
                let fade = 1 - 0.55 * smoothstep(0.55, 1.45, rad)
                r *= fade; g *= fade; b *= fade

                let o = row + x * 4
                o[0] = UInt8(min(max(r, 0), 255))
                o[1] = UInt8(min(max(g, 0), 255))
                o[2] = UInt8(min(max(b, 0), 255))
                o[3] = 255
            }
        }
    }

    /// A marble slab. The veins come from domain-warped 2D noise: warping the sample
    /// point by another noise field is what turns concentric blobs into the wandering,
    /// branching lines stone actually has. Thresholding near a contour keeps them thin.
    private func drawMarbleDesk(into px: UnsafeMutablePointer<UInt8>,
                                width w: Int, height h: Int, bytesPerRow: Int) {
        let fw = Double(w), fh = Double(h)
        let base = (r: 240.0, g: 238.0, b: 234.0)
        let cool = (r: 150.0, g: 152.0, b: 156.0)      // grey vein
        let warm = (r: 190.0, g: 168.0, b: 132.0)      // ochre seam

        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bytesPerRow
            for x in 0..<w {
                let u = Double(x) / fw
                // Scale by aspect so the veining doesn't stretch on wide displays.
                let sx = u * 3.2 * (fw / fh), sy = v * 3.2

                // Domain warp.
                let wx = sx + fbm2(sx * 0.6, sy * 0.6, octaves: 3, seed: 5) * 2.6
                let wy = sy + fbm2(sx * 0.6 + 11, sy * 0.6 + 7, octaves: 3, seed: 9) * 2.6

                // Primary vein network: a thin band either side of a contour.
                let q = fbm2(wx * 1.15, wy * 1.15, octaves: 5, seed: 13)
                let major = 1 - smoothstep(0.0, 0.052, abs(q - 0.5))
                // Finer secondary threads, offset so they cross the majors.
                let q2 = fbm2(wx * 3.1 + 4, wy * 3.1 - 2, octaves: 4, seed: 27)
                let minor = (1 - smoothstep(0.0, 0.030, abs(q2 - 0.46))) * 0.55
                // Broad tonal drift, so the slab isn't uniformly white between veins.
                let drift = (fbm2(sx * 0.45, sy * 0.45, octaves: 3, seed: 41) - 0.5) * 10

                var r = base.r + drift, g = base.g + drift, b = base.b + drift
                let veinAmount = clamp01(major * 0.72 + minor * 0.42)
                r = lerp(r, cool.r, veinAmount)
                g = lerp(g, cool.g, veinAmount)
                b = lerp(b, cool.b, veinAmount)
                // A few seams run warm, which is what keeps it from reading as concrete.
                let ochre = clamp01(minor * smoothstep(0.55, 0.85,
                                    fbm2(sx * 0.7 + 20, sy * 0.7, octaves: 2, seed: 55)))
                r = lerp(r, warm.r, ochre * 0.55)
                g = lerp(g, warm.g, ochre * 0.55)
                b = lerp(b, warm.b, ochre * 0.55)

                // Polished stone: a soft sheen from the upper left, gentle falloff.
                var light = 1.0
                light += 0.045 * (1 - clamp01(u * 0.6 + (1 - v) * 0.4))
                light -= 0.05 * clamp01(u * 0.55 + v * 0.45 - 0.5)
                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                light -= 0.10 * smoothstep(0.55, 1.40, sqrt(vx * vx * 0.9 + vy * vy))
                r *= light; g *= light; b *= light

                let grain = (hashToUnit(y &* 4093 &+ x) - 0.5) * 2.6
                let o = row + x * 4
                o[0] = UInt8(min(max(r + grain, 0), 255))
                o[1] = UInt8(min(max(g + grain, 0), 255))
                o[2] = UInt8(min(max(b + grain, 0), 255))
                o[3] = 255
            }
        }
    }

    /// The user's own wallpaper, scaled to cover without distorting.
    private func drawBackgroundImage(_ ctx: CGContext, options: RenderOptions) {
        guard options.theme == .custom, let background = options.background else { return }
        ctx.drawFilling(background, in: CGRect(origin: .zero, size: options.pixelSize))
    }

    /// A neon grid seen flat. A receding perspective grid would fight the scene, which is
    /// drawn looking straight down at a desk — so the horizon is dropped and the grid stays
    /// planar, with the glow doing the synthwave work instead.
    private func drawSynthDesk(into px: UnsafeMutablePointer<UInt8>,
                               width w: Int, height h: Int, bytesPerRow: Int, scene: Scene) {
        let fw = Double(w), fh = Double(h)
        let aspect = fw / fh
        let cell = fh * 0.052
        let lineWidth = max(1.1, fh * 0.0013)
        let magenta = (r: 244.0, g: 42.0, b: 172.0)
        let cyan = (r: 86.0, g: 240.0, b: 248.0)

        let glowX = scene.platterCenter.x / fw
        let glowY = scene.platterCenter.y / fh

        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let fy = Double(y)
            let row = px + y * bytesPerRow

            // Distance to the nearest horizontal rule. Measuring from the nearest *multiple*
            // of the cell is the whole trick — measuring from cell centres, as the first
            // attempt did, puts the lines in the gaps and inverts them.
            let gy = abs(fy - (fy / cell).rounded() * cell)
            let ruleY = 1 - smoothstep(lineWidth * 0.5, lineWidth * 1.8, gy)
            let haloY = pow(1 - clamp01(gy / (cell * 0.38)), 3.0)

            for x in 0..<w {
                let u = Double(x) / fw
                let fx = Double(x)
                let gx = abs(fx - (fx / cell).rounded() * cell)
                let ruleX = 1 - smoothstep(lineWidth * 0.5, lineWidth * 1.8, gx)
                let haloX = pow(1 - clamp01(gx / (cell * 0.38)), 3.0)

                // Deep indigo ground with magenta gathering toward the top.
                let sky = pow(clamp01(v), 1.9)
                var r = 10 + magenta.r * sky * 0.13
                var g = 5 + magenta.g * sky * 0.05
                var b = 24 + magenta.b * sky * 0.17

                // Emissive grid: a hard core plus a wide halo, which is what makes a line
                // read as glowing rather than drawn.
                let core = max(ruleX, ruleY)
                let halo = max(haloX, haloY)
                r += cyan.r * (core * 0.72 + halo * 0.16)
                g += cyan.g * (core * 0.72 + halo * 0.16)
                b += cyan.b * (core * 0.72 + halo * 0.16)

                // The deck sits in its own pool of magenta light.
                let dx = (u - glowX) * aspect, dy = v - glowY
                let glow = pow(1 - clamp01(sqrt(dx * dx + dy * dy) / 0.95), 2.2)
                r += magenta.r * glow * 0.30
                g += magenta.g * glow * 0.08
                b += magenta.b * glow * 0.24

                // Scanlines.
                if Int(fy) % 3 == 0 { r *= 0.78; g *= 0.78; b *= 0.78 }

                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                let fade = 1 - 0.50 * smoothstep(0.52, 1.38, sqrt(vx * vx * 0.9 + vy * vy))
                r *= fade; g *= fade; b *= fade

                let o = row + x * 4
                o[0] = UInt8(min(max(r, 0), 255))
                o[1] = UInt8(min(max(g, 0), 255))
                o[2] = UInt8(min(max(b, 0), 255))
                o[3] = 255
            }
        }
    }

    /// Near-white ground for Front page. The wood desk halftoned to about 50% dot
    /// coverage, i.e. flat mid-grey across the whole sheet, which left the black type with
    /// no contrast to sit against. A newspaper page is mostly bare paper with the
    /// photograph as the dark element, so the desk *is* the paper here.
    private func drawPaperDesk(into px: UnsafeMutablePointer<UInt8>,
                               width w: Int, height h: Int, bytesPerRow: Int) {
        let fw = Double(w), fh = Double(h)
        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bytesPerRow
            for x in 0..<w {
                let u = Double(x) / fw
                // Just enough variation to keep the screen from being perfectly empty.
                let tone = 246.0 - fbm2(u * 2.2, v * 2.2, octaves: 2, seed: 29) * 12
                let o = row + x * 4
                let level = UInt8(min(max(tone, 0), 255))
                o[0] = level; o[1] = level; o[2] = level; o[3] = 255
            }
        }
    }

    /// The row of transport keys along the front of a tape deck, standing in for the
    /// turntable's speed knob. Play is picked out in the accent colour so there is one lit
    /// control, the way a deck shows what it's doing.
    private func drawTransportKeys(_ ctx: CGContext, _ s: Scene, options: RenderOptions) {
        let p = s.plinth
        let dark = options.theme.isDark
        let keyW = p.width * 0.058, keyH = p.height * 0.048
        let gap = keyW * 0.22
        let count = 5
        let total = CGFloat(count) * keyW + CGFloat(count - 1) * gap
        let originX = p.maxX - p.width * 0.065 - total
        let y = p.minY + p.height * 0.075

        for i in 0..<count {
            let rect = CGRect(x: originX + CGFloat(i) * (keyW + gap), y: y,
                              width: keyW, height: keyH)
            let radius = keyH * 0.22
            ctx.withState {
                ctx.dropShadow(dx: 0, dy: -keyH * 0.10, blur: keyH * 0.22, alpha: 0.35)
                ctx.fillRoundedRect(rect, radius: radius,
                                    color: dark ? rgb(44, 44, 50) : rgb(216, 211, 200))
            }
            ctx.withState {
                ctx.clipToRoundedRect(rect, radius: radius)
                ctx.axialGradient(from: CGPoint(x: 0, y: rect.maxY),
                                  to: CGPoint(x: 0, y: rect.minY),
                                  colors: dark ? [rgb(255, 255, 255, 0.14), rgb(0, 0, 0, 0.26)]
                                               : [rgb(255, 255, 255, 0.65), rgb(120, 112, 98, 0.22)],
                                  locations: [0, 1])
            }
            // Deck order: rewind, play, fast-forward, pause, stop.
            let cx = rect.midX, cy = rect.midY
            let g = keyH * 0.26
            let lit = i == 1
            ctx.setFillColor(lit ? options.accent.scaled(0.85).cg(0.95)
                                 : (dark ? rgb(180, 178, 186, 0.8) : rgb(78, 72, 62, 0.75)))

            /// A triangle pointing `dir` (+1 right, -1 left), centred on `ox`.
            func wedge(_ ox: CGFloat, _ dir: CGFloat, _ scale: CGFloat) {
                // Flat edge behind, apex ahead — getting these the wrong way round is what
                // had rewind pointing forwards.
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
                wedge(cx, 1, g * 1.15)
                ctx.fillPath()
            case 3:
                ctx.fill(CGRect(x: cx - g * 0.46, y: cy - g * 0.58,
                                width: g * 0.34, height: g * 1.16))
                ctx.fill(CGRect(x: cx + g * 0.12, y: cy - g * 0.58,
                                width: g * 0.34, height: g * 1.16))
            default:
                ctx.fill(CGRect(x: cx - g * 0.5, y: cy - g * 0.5,
                                width: g, height: g))
            }
        }
    }

    /// Source material for the leaded-glass pass: a smooth, low-frequency colour field
    /// with no fine texture at all. Quantising this yields a handful of large organic
    /// panes; quantising the wood desk yielded scribbles, because every grain streak is a
    /// band boundary.
    private func drawGlassDesk(into px: UnsafeMutablePointer<UInt8>,
                               width w: Int, height h: Int, bytesPerRow: Int) {
        let fw = Double(w), fh = Double(h)
        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bytesPerRow
            for x in 0..<w {
                let u = Double(x) / fw
                let sx = u * 2.1 * (fw / fh), sy = v * 2.1
                // Two low-frequency fields only — enough to make pane shapes wander,
                // nothing fine enough to fragment them.
                let a = fbm2(sx, sy, octaves: 2, seed: 3)
                let b = fbm2(sx * 1.6 + 9, sy * 1.6 - 4, octaves: 2, seed: 17)
                let level = 70 + a * 150 + b * 40
                let warm = 26 * b
                let o = row + x * 4
                o[0] = UInt8(min(max(level + warm, 0), 255))
                o[1] = UInt8(min(max(level * 0.86, 0), 255))
                o[2] = UInt8(min(max(level * 0.72 + 24 * a, 0), 255))
                o[3] = 255
            }
        }
    }

    /// A plain surface for Noir. The wood desk's strong vertical grain fought the
    /// diagonal blind bars — two competing directional textures read as curtains — so this
    /// stays deliberately smooth and lets the lighting pass supply all the drama.
    private func drawNoirDesk(into px: UnsafeMutablePointer<UInt8>,
                              width w: Int, height h: Int, bytesPerRow: Int) {
        let fw = Double(w), fh = Double(h)
        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bytesPerRow
            for x in 0..<w {
                let u = Double(x) / fw
                // Broad, non-directional mottling only — a swept concrete floor.
                let broad = fbm(u * 2.6 + v * 1.7, octaves: 3, seed: 131) - 0.5
                let fine = valueNoise((u * fw * 0.5 + v * 311), seed: 47) - 0.5
                let base = 74.0 + broad * 22 + fine * 5
                let o = row + x * 4
                let level = UInt8(min(max(base, 0), 255))
                o[0] = level; o[1] = level; o[2] = UInt8(min(max(base * 1.04, 0), 255))
                o[3] = 255
            }
        }
    }

    /// The cover itself, blurred out to fill the screen — the room is lit by the record
    /// on the deck. The blur is a 20×20 downsample sampled bilinearly, which is both far
    /// cheaper than a real Gaussian and indistinguishable at this scale.
    private func drawAmbientDesk(into px: UnsafeMutablePointer<UInt8>,
                                 width w: Int, height h: Int, bytesPerRow: Int,
                                 scene: Scene, artwork: CGImage?, accent: Accent) {
        let fw = Double(w), fh = Double(h)
        guard let artwork else {
            // No cover yet: a plain dark field rather than a flash of black.
            for y in 0..<h {
                let row = px + y * bytesPerRow
                for x in 0..<w {
                    let o = row + x * 4
                    o[0] = 18; o[1] = 18; o[2] = 22; o[3] = 255
                }
            }
            return
        }
        let wash = CoverWash(artwork)

        // Cover-crop the square artwork into the display's aspect, so the wash fills the
        // screen without letterboxing or squashing.
        let landscape = fw >= fh
        let shrink = landscape ? fh / fw : fw / fh

        for y in 0..<h {
            let v = 1 - Double(y) / fh
            let row = px + y * bytesPerRow
            let sv = landscape ? (v - 0.5) * shrink + 0.5 : v

            for x in 0..<w {
                let u = Double(x) / fw
                let su = landscape ? u : (u - 0.5) * shrink + 0.5

                var (r, g, b) = wash.sample(su, sv)

                // Averaging washes colour out, so put some back before darkening.
                let lum = 0.30 * r + 0.59 * g + 0.11 * b
                let saturation = 1.35
                r = lum + (r - lum) * saturation
                g = lum + (g - lum) * saturation
                b = lum + (b - lum) * saturation

                // Dim hard: the scene and the lyric line have to read on top of this.
                // Deeper toward the bottom, so the desk feels like it recedes.
                let depth = 0.30 + 0.24 * smoothstep(0.0, 1.0, v)
                r *= depth; g *= depth; b *= depth

                // A pale cover would otherwise light the room brightly enough that the
                // dimmed next-lyric loses contrast. Compress above a ceiling rather than
                // clamping, so bright covers still read as brighter — just not unusably.
                let lit = 0.30 * r + 0.59 * g + 0.11 * b
                let ceiling = 78.0
                if lit > ceiling {
                    let k = (ceiling + (lit - ceiling) * 0.22) / lit
                    r *= k; g *= k; b *= k
                }

                // Lift a little behind the deck, as though the record catches the light.
                let dx = (u - scene.platterCenter.x / fw) * (fw / fh)
                let dy = v - scene.platterCenter.y / fh
                let bloom = pow(1 - clamp01(sqrt(dx * dx + dy * dy) / 0.95), 2.2) * 0.30
                r += accent.r * bloom * 0.30
                g += accent.g * bloom * 0.30
                b += accent.b * bloom * 0.32

                // Vignette.
                let vx = (u - 0.5) * 2, vy = (v - 0.5) * 2
                let rad = sqrt(vx * vx * 0.88 + vy * vy)
                let fade = 1 - 0.52 * smoothstep(0.48, 1.40, rad)
                r *= fade; g *= fade; b *= fade

                // Fine dither. A 20-cell wash stretched over 4K bands badly in 8-bit,
                // and a little noise is what hides the steps.
                let grain = (hashToUnit(y &* 5051 &+ x) - 0.5) * 3.4
                r += grain; g += grain; b += grain

                let o = row + x * 4
                o[0] = UInt8(min(max(r, 0), 255))
                o[1] = UInt8(min(max(g, 0), 255))
                o[2] = UInt8(min(max(b, 0), 255))
                o[3] = 255
            }
        }
    }

    /// Corner webs. Radial spokes from an anchor, with each cross-strand sagging back
    /// toward the anchor — that catenary droop is what separates a web from a dartboard.
    /// Spoke lengths are jittered from a fixed hash so no two corners look stamped.
    private func drawWebs(_ ctx: CGContext, size: CGSize) {
        let unit = min(size.width, size.height)
        struct Corner {
            var anchor: CGPoint
            var startAngle: CGFloat
            var radius: CGFloat
            var seed: Int
        }
        // Deliberately uneven: equal webs in four corners read as wallpaper repeat
        // rather than as something spun in the room.
        let corners: [Corner] = [
            Corner(anchor: CGPoint(x: 0, y: size.height), startAngle: -90, radius: unit * 0.66, seed: 3),
            Corner(anchor: CGPoint(x: size.width, y: size.height), startAngle: 180, radius: unit * 0.38, seed: 11),
            Corner(anchor: CGPoint(x: size.width, y: 0), startAngle: 90, radius: unit * 0.52, seed: 37),
        ]

        for corner in corners {
            let spokes = 7
            let rings = 6
            // Jittered spoke directions and lengths.
            var directions: [CGFloat] = []
            var lengths: [CGFloat] = []
            for i in 0...spokes {
                let t = CGFloat(i) / CGFloat(spokes)
                let jitter = (hashToUnit(corner.seed &* 31 &+ i) - 0.5) * 7
                directions.append(corner.startAngle + t * 90 + jitter)
                lengths.append(corner.radius * (0.80 + hashToUnit(corner.seed &* 71 &+ i) * 0.34))
            }

            let strand = max(1.2, unit * 0.0016)

            // Radial spokes.
            for i in 0...spokes {
                ctx.withState {
                    ctx.setLineCap(.round)
                    ctx.setLineWidth(strand)
                    // Fade along the spoke so strands dissolve instead of stopping dead.
                    let tip = corner.anchor + CGPoint.polar(lengths[i], directions[i])
                    ctx.addPath({
                        let p = CGMutablePath()
                        p.move(to: corner.anchor)
                        p.addLine(to: tip)
                        return p
                    }())
                    ctx.replacePathWithStrokedPath()
                    ctx.clip()
                    ctx.axialGradient(from: corner.anchor, to: tip,
                                      colors: [rgb(198, 214, 245, 0.30),
                                               rgb(198, 214, 245, 0.16),
                                               rgb(198, 214, 245, 0.0)],
                                      locations: [0, 0.6, 1])
                }
            }

            // Cross-strands, sagging toward the anchor and fading out with distance.
            for ring in 1...rings {
                let f = pow(CGFloat(ring) / CGFloat(rings), 1.25)
                let alpha = 0.34 * Double(1 - f * 0.72)
                for i in 0..<spokes {
                    let a = corner.anchor + CGPoint.polar(lengths[i] * f, directions[i])
                    let b = corner.anchor + CGPoint.polar(lengths[i + 1] * f, directions[i + 1])
                    let mid = (a + b) * 0.5
                    // Pull the control point back toward the anchor for the droop.
                    let sag = 0.16 + hashToUnit(corner.seed &+ ring &* 13 &+ i) * 0.10
                    let control = mid + (corner.anchor - mid) * sag
                    ctx.withState {
                        ctx.setLineCap(.round)
                        ctx.setLineWidth(strand * 0.85)
                        ctx.setStrokeColor(rgb(198, 214, 245, alpha))
                        ctx.move(to: a)
                        ctx.addQuadCurve(to: b, control: control)
                        ctx.strokePath()
                    }
                }
            }
        }
    }

    // MARK: Album sleeve

    private func drawSleeve(_ ctx: CGContext, _ s: Scene, artwork: CGImage,
                            options: RenderOptions) {
        let side = s.sleeveSide
        let dark = options.theme.isDark
        ctx.withState {
            ctx.translateBy(x: s.sleeveCenter.x, y: s.sleeveCenter.y)
            ctx.rotate(by: s.sleeveAngle)
            let r = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)

            ctx.dropShadow(dx: side * 0.018, dy: -side * 0.028, blur: side * 0.075,
                           alpha: dark ? 0.72 : 0.46)
            ctx.setFillColor(rgb(250, 248, 244))
            ctx.fill(r)
            ctx.clearShadow()

            ctx.drawFilling(artwork, in: r)

            // Cardboard sheen: lit from the upper left, falling off to the lower right.
            ctx.withState {
                ctx.addRect(r); ctx.clip()
                if dark {
                    ctx.axialGradient(
                        from: CGPoint(x: r.minX, y: r.maxY), to: CGPoint(x: r.maxX, y: r.minY),
                        colors: [options.accent.cg(0.20), rgb(0, 0, 0, 0.10),
                                 rgb(0, 0, 0, 0.30), rgb(0, 0, 0, 0.46)],
                        locations: [0, 0.30, 0.66, 1])
                } else {
                    ctx.axialGradient(
                        from: CGPoint(x: r.minX, y: r.maxY), to: CGPoint(x: r.maxX, y: r.minY),
                        colors: [rgb(255, 255, 255, 0.16), rgb(255, 255, 255, 0.03),
                                 rgb(0, 0, 0, 0.05), rgb(0, 0, 0, 0.16)],
                        locations: [0, 0.34, 0.68, 1])
                }
            }

            // Printed-edge highlight and the shaded fore-edge.
            ctx.setStrokeColor(rgb(255, 255, 255, 0.34))
            ctx.setLineWidth(max(1, side * 0.0022))
            ctx.stroke(r.insetBy(dx: side * 0.001, dy: side * 0.001))
            ctx.setFillColor(rgb(40, 26, 16, 0.22))
            ctx.fill(CGRect(x: r.maxX - side * 0.006, y: r.minY, width: side * 0.006, height: side))
        }
    }

    // MARK: Turntable body

    private func drawPlinth(_ ctx: CGContext, _ s: Scene, options: RenderOptions) {
        // The Walkman is a portable player: it sits straight on the desk, so there is no
        // plinth under it and no badge on one.
        guard options.medium != .walkman else { return }
        let p = s.plinth
        let radius = p.height * 0.035
        let dark = options.theme.isDark
        let accent = options.accent

        // Base peeking out along the right and bottom edges.
        let base = p.insetBy(dx: -p.height * 0.014, dy: -p.height * 0.014)
            .offsetBy(dx: p.height * 0.010, dy: -p.height * 0.012)
        ctx.withState {
            ctx.dropShadow(dx: p.height * 0.012, dy: -p.height * 0.030,
                           blur: p.height * 0.070, alpha: dark ? 0.78 : 0.52)
            ctx.fillRoundedRect(base, radius: radius * 1.2,
                                color: dark ? rgb(8, 8, 10)
                                            : (options.theme == .marble ? rgb(96, 76, 44)
                                                                        : rgb(88, 48, 21)))
        }
        ctx.withState {
            ctx.clipToRoundedRect(base, radius: radius * 1.2)
            ctx.axialGradient(from: CGPoint(x: base.minX, y: base.maxY),
                              to: CGPoint(x: base.maxX, y: base.minY),
                              colors: dark ? [accent.cg(0.16), rgb(0, 0, 0, 0.40)]
                                           : [rgb(255, 255, 255, 0.16), rgb(0, 0, 0, 0.22)],
                              locations: [0, 1])
        }

        // Top plate: linen in daylight, a dark soft-touch finish at night.
        ctx.withState {
            ctx.dropShadow(dx: 0, dy: -p.height * 0.006, blur: p.height * 0.016,
                           alpha: dark ? 0.45 : 0.30)
            ctx.fillRoundedRect(p, radius: radius,
                                color: dark ? rgb(30, 30, 34) : rgb(232, 228, 218))
        }
        ctx.withState {
            ctx.clipToRoundedRect(p, radius: radius)
            if let weave = Self.linenTile {
                ctx.withState {
                    ctx.setAlpha(dark ? 0.16 : 0.5)
                    ctx.draw(weave, in: CGRect(x: p.minX, y: p.minY, width: 256, height: 256),
                             byTiling: true)
                }
            }
            if options.theme.isLeadedGlass {
                // Flat: any gradient here gets sliced into diagonal bands by the glass
                // quantiser, and the plinth stops reading as one object.
            } else if dark {
                // A cool sheen off the top-left, plus a hint of the cover's colour.
                ctx.axialGradient(from: CGPoint(x: p.minX, y: p.maxY),
                                  to: CGPoint(x: p.maxX, y: p.minY),
                                  colors: [rgb(255, 255, 255, 0.14), accent.cg(0.07),
                                           rgb(0, 0, 0, 0.18), rgb(0, 0, 0, 0.34)],
                                  locations: [0, 0.34, 0.72, 1])
            } else {
                ctx.axialGradient(from: CGPoint(x: p.minX, y: p.maxY),
                                  to: CGPoint(x: p.maxX, y: p.minY),
                                  colors: [rgb(255, 255, 255, 0.42), rgb(255, 255, 255, 0.0),
                                           rgb(90, 76, 58, 0.10), rgb(90, 76, 58, 0.20)],
                                  locations: [0, 0.38, 0.75, 1])
            }
        }
        // Edge: a bright hairline is what separates a dark plinth from a dark desk.
        ctx.setStrokeColor(dark ? rgb(255, 255, 255, 0.16) : rgb(120, 106, 86, 0.32))
        ctx.setLineWidth(max(1, p.height * (dark ? 0.0030 : 0.0022)))
        ctx.addPath(CGPath(roundedRect: p, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.strokePath()

        // Recessed well the platter sits in — a turntable feature, so not for the deck.
        guard options.medium == .vinyl else { return }
        let c = s.platterCenter, dr = s.discRadius
        ctx.fillCircle(center: c, radius: dr * 1.062,
                       color: dark ? rgb(52, 52, 58) : rgb(198, 192, 180))
        ctx.withState {
            ctx.clipToCircle(center: c, radius: dr * 1.062)
            ctx.radialGradient(center: c, innerRadius: dr * 0.90, outerRadius: dr * 1.062,
                               colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.34)],
                               locations: [0, 1])
        }
        ctx.strokeCircle(center: c, radius: dr * 1.062, width: max(1, dr * 0.005),
                         color: rgb(255, 255, 255, dark ? 0.14 : 0.30))
        // Platter rim just under the record.
        ctx.fillCircle(center: c, radius: dr * 1.028,
                       color: dark ? rgb(126, 128, 138) : rgb(154, 152, 147))
    }

    /// 256×256 tileable fabric weave, built once.
    private static let linenTile: CGImage? = {
        let n = 256, bpr = n * 4
        guard let buf = calloc(n * bpr, 1) else { return nil }
        defer { free(buf) }
        let px = buf.assumingMemoryBound(to: UInt8.self)
        for y in 0..<n {
            for x in 0..<n {
                let thread = sin(Double(x) * .pi / 2) * 0.5 + sin(Double(y) * .pi / 2) * 0.5
                let speck = hashToUnit(y * 977 + x) - 0.5
                let v = thread * 0.4 + speck * 0.9
                let o = px + y * bpr + x * 4
                let a = UInt8(clamp01(abs(v) * 0.30) * 255)
                let lightThread = v > 0
                let level: UInt8 = lightThread ? 255 : 90
                // premultiplied
                o[0] = UInt8(Double(level) * Double(a) / 255)
                o[1] = o[0]; o[2] = o[0]; o[3] = a
            }
        }
        guard let ctx = CGContext(data: buf, width: n, height: n, bitsPerComponent: 8,
                                  bytesPerRow: bpr, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        return ctx.makeImage()
    }()

    // MARK: The record

    /// The record's cast shadow belongs to the backdrop, not to the spinning disc:
    /// an offset shadow rotating with the record would visibly orbit it.
    private func drawRecordShadow(_ ctx: CGContext, _ s: Scene) {
        let R = s.discRadius
        ctx.withState {
            ctx.dropShadow(dx: R * 0.012, dy: -R * 0.030, blur: R * 0.070, alpha: 0.55)
            ctx.fillCircle(center: s.platterCenter, radius: R, color: rgb(17, 17, 21))
        }
    }

    private func drawDisc(_ ctx: CGContext, center c: CGPoint, radius R: CGFloat,
                          artwork: CGImage?, options: RenderOptions = RenderOptions(pixelSize: .zero)) {
        let dark = options.theme.isDark
        let labelR = R * 0.30
        ctx.fillCircle(center: c, radius: R, color: rgb(17, 17, 21))

        ctx.withState {
            ctx.clipToCircle(center: c, radius: R)

            // Base: slightly domed black. Lifted on the dark theme, or the disc merges
            // into the plinth behind it.
            if options.theme.isLeadedGlass {
                ctx.setFillColor(rgb(28, 28, 34))
                ctx.fill(CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))
            } else {
                ctx.radialGradient(center: c, innerRadius: 0, outerRadius: R,
                                   colors: dark ? [rgb(54, 54, 64), rgb(34, 34, 42), rgb(20, 20, 26)]
                                                : [rgb(38, 38, 46), rgb(24, 24, 30), rgb(13, 13, 17)],
                                   locations: [0, 0.68, 1])
            }

            // Grooves.
            ctx.setLineCap(.round)
            let lineW = max(0.6, R * 0.0022)
            var r = labelR * 1.04
            // Below ~1.5px pitch the grooves blur into a flat grey, which is what the
            // record would look like at icon sizes. Glass needs far coarser bands: at the
            // normal pitch every groove boundary falls inside the lead's reach and the
            // whole disc turns solid black.
            let step = options.theme.isLeadedGlass
                ? max(R * 0.055, 6)
                : max(R * 0.0048, 1.5)
            var i = 0
            while r < R * 0.988 {
                let n = fbm(Double(i) * 0.35, octaves: 2, seed: 5)
                let grooveAlpha = dark ? 0.075 + n * 0.115 : 0.045 + n * 0.075
                ctx.strokeCircle(center: c, radius: r, width: lineW,
                                 color: rgb(255, 255, 255, grooveAlpha))
                r += step
                i += 1
            }
            // Wider gaps where one track ends and the next begins.
            for f in [0.42, 0.57, 0.71, 0.84] as [CGFloat] {
                let gr = labelR + (R - labelR) * f
                ctx.strokeCircle(center: c, radius: gr, width: R * 0.010, color: rgb(6, 6, 9, 0.85))
                ctx.strokeCircle(center: c, radius: gr + R * 0.008, width: lineW,
                                 color: rgb(255, 255, 255, 0.16))
            }

            // Two opposing specular sweeps. Skipped for glass, where they would be
            // quantised into slashes across the disc instead of reading as sheen.
            for angle in (options.theme.isLeadedGlass ? [] : [-32.0, 148.0]) as [CGFloat] {
                ctx.withState {
                    ctx.translateBy(x: c.x, y: c.y)
                    ctx.rotate(by: angle * .pi / 180)
                    let peak = dark ? 0.20 : 0.11
                    ctx.axialGradient(from: CGPoint(x: -R, y: 0), to: CGPoint(x: R, y: 0),
                                      colors: [rgb(255, 255, 255, 0.0), rgb(255, 255, 255, peak),
                                               rgb(255, 255, 255, 0.0)],
                                      locations: [0.18, 0.5, 0.82])
                }
            }
            // On dark, the room's colour catches the vinyl.
            if dark {
                ctx.withState {
                    ctx.translateBy(x: c.x, y: c.y)
                    ctx.rotate(by: 116 * .pi / 180)
                    ctx.axialGradient(from: CGPoint(x: -R, y: 0), to: CGPoint(x: R, y: 0),
                                      colors: [options.accent.cg(0.0), options.accent.cg(0.16),
                                               options.accent.cg(0.0)],
                                      locations: [0.22, 0.52, 0.84])
                }
            }
            // Faint iridescence, the way light splits on vinyl.
            if !options.theme.isLeadedGlass { ctx.withState {
                ctx.translateBy(x: c.x, y: c.y)
                ctx.rotate(by: 62 * .pi / 180)
                ctx.axialGradient(from: CGPoint(x: -R, y: 0), to: CGPoint(x: R, y: 0),
                                  colors: [rgb(90, 200, 255, 0.0), rgb(120, 220, 255, 0.055),
                                           rgb(190, 255, 200, 0.045), rgb(255, 190, 140, 0.04),
                                           rgb(255, 140, 200, 0.0)],
                                  locations: [0.22, 0.38, 0.5, 0.62, 0.8])
            } }
        }

        // Outer edge: raised lip.
        ctx.strokeCircle(center: c, radius: R * 0.995, width: R * 0.010,
                         color: dark ? rgb(120, 122, 134, 0.75) : rgb(70, 70, 80, 0.55))
        ctx.strokeCircle(center: c, radius: R, width: max(1, R * 0.004),
                         color: dark ? rgb(0, 0, 0, 0.35) : rgb(0, 0, 0, 0.6))

        // Paper label printed with the cover.
        ctx.withState {
            ctx.clipToCircle(center: c, radius: labelR)
            let box = CGRect(x: c.x - labelR, y: c.y - labelR, width: labelR * 2, height: labelR * 2)
            ctx.setFillColor(rgb(248, 246, 240))
            ctx.fill(box)
            if let artwork {
                ctx.drawFilling(artwork, in: box)
            } else {
                // No cover to print — used by the app icon.
                ctx.radialGradient(center: c, innerRadius: 0, outerRadius: labelR,
                                   colors: [rgb(233, 160, 74), rgb(206, 116, 44), rgb(166, 82, 28)],
                                   locations: [0, 0.6, 1])
            }
            // Ink on paper reads lighter and flatter than a screen.
            ctx.setFillColor(rgb(255, 253, 246, 0.12))
            ctx.fill(box)
            ctx.radialGradient(center: c, innerRadius: labelR * 0.7, outerRadius: labelR,
                               colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.18)],
                               locations: [0, 1])
        }
        ctx.strokeCircle(center: c, radius: labelR, width: max(1, R * 0.0035), color: rgb(0, 0, 0, 0.35))

        // Spindle.
        ctx.fillCircle(center: c, radius: R * 0.020, color: rgb(58, 58, 64))
        ctx.fillCircle(center: c + CGPoint(x: -R * 0.004, y: R * 0.004),
                       radius: R * 0.012, color: rgb(120, 120, 128))
    }

    // MARK: Tonearm

    /// The point at `radius` from the platter centre that a pivot-mounted arm of
    /// length `armLength` can actually reach — real geometry, so the needle sweeps
    /// on an arc the way it does on a deck.
    func stylusPoint(center c: CGPoint, pivot p: CGPoint,
                             armLength L: CGFloat, radius d: CGFloat) -> CGPoint {
        let delta = p - c
        let D = delta.length
        guard D > 0 else { return c }
        let a = (d * d - L * L + D * D) / (2 * D)
        let hSq = d * d - a * a
        let h = hSq > 0 ? sqrt(hSq) : 0
        let unit = delta.normalized
        let base = c + unit * a
        // Lower-right branch: where a tonearm actually sits.
        return base - unit.perpendicular * h
    }

    private func drawTonearm(_ ctx: CGContext, _ s: Scene, options: RenderOptions) {
        let c = s.platterCenter, R = s.discRadius
        let pivot = c + CGPoint.polar(R * 1.45, 33)
        let L = R * 1.20

        let radius: CGFloat = options.parked
            ? R * 1.12                                              // resting off the record
            : R * CGFloat(lerp(0.93, 0.40, clamp01(options.progress)))
        let tip = stylusPoint(center: c, pivot: pivot, armLength: L, radius: radius)

        let v = tip - pivot
        let dir = v.normalized
        let perp = dir.perpendicular
        let tube = R * 0.040

        // Gentle S-bend, as on a real arm tube.
        let path = CGMutablePath()
        path.move(to: pivot)
        path.addCurve(to: tip - dir * (R * 0.13),
                      control1: pivot + v * 0.30 + perp * (L * 0.10),
                      control2: pivot + v * 0.76 - perp * (L * 0.045))

        // Arm shadow on the record.
        ctx.withState {
            ctx.setShadow(offset: CGSize(width: R * 0.022, height: -R * 0.040),
                          blur: R * 0.032, color: rgb(0, 0, 0, 0.50))
            ctx.setStrokeColor(rgb(0, 0, 0, 0.9))
            ctx.setLineWidth(tube)
            ctx.setLineCap(.round)
            ctx.addPath(path)
            ctx.strokePath()
        }

        // Chrome tube. The highlight has to run *along* the tube, so light each
        // short segment across its own width rather than the arm's overall axis.
        let chrome = [rgb(74, 78, 84), rgb(168, 175, 183), rgb(250, 251, 252),
                      rgb(186, 192, 199), rgb(108, 113, 120), rgb(58, 61, 66)]
        let stops: [CGFloat] = [0, 0.14, 0.34, 0.60, 0.86, 1]
        let curve = bezierPoints(pivot,
                                 pivot + v * 0.30 + perp * (L * 0.10),
                                 pivot + v * 0.76 - perp * (L * 0.045),
                                 tip - dir * (R * 0.13), steps: 48)
        for i in 0..<(curve.count - 1) {
            let a = curve[i], b = curve[i + 1]
            let segPerp = (b - a).perpendicular.normalized
            let mid = (a + b) * 0.5
            ctx.withState {
                let seg = CGMutablePath()
                seg.move(to: a)
                seg.addLine(to: b)
                ctx.addPath(seg)
                ctx.setLineWidth(tube)
                ctx.setLineCap(.round)
                ctx.replacePathWithStrokedPath()
                ctx.clip()
                ctx.axialGradient(from: mid + segPerp * (tube * 0.5),
                                  to: mid - segPerp * (tube * 0.5),
                                  colors: chrome, locations: stops)
            }
        }
        // Crisp outline so the tube reads against both the record and the plinth.
        ctx.withState {
            ctx.setStrokeColor(rgb(28, 28, 32, 0.35))
            ctx.setLineWidth(max(1, R * 0.0035))
            ctx.setLineCap(.round)
            ctx.addPath(path)
            ctx.setLineWidth(tube)
            ctx.replacePathWithStrokedPath()
            ctx.setLineWidth(max(1, R * 0.0035))
            ctx.strokePath()
        }

        drawHeadshell(ctx, at: tip, direction: dir, scale: R)
        drawPivot(ctx, at: pivot, direction: dir, armLength: L, scale: R)
    }

    private func drawHeadshell(_ ctx: CGContext, at tip: CGPoint,
                               direction dir: CGPoint, scale R: CGFloat) {
        let len = R * 0.285, wide = R * 0.128
        ctx.withState {
            ctx.translateBy(x: tip.x, y: tip.y)
            // Real headshells are offset from the arm tube — that angle is what keeps
            // the stylus tangent to the groove.
            ctx.rotate(by: atan2(dir.y, dir.x) - 21 * .pi / 180)
            let body = CGRect(x: -len * 0.82, y: -wide / 2, width: len, height: wide)
            let corner = wide * 0.22

            ctx.dropShadow(dx: R * 0.018, dy: -R * 0.030, blur: R * 0.030, alpha: 0.5)
            ctx.fillRoundedRect(body, radius: corner, color: rgb(190, 194, 199))
            ctx.clearShadow()

            ctx.withState {
                ctx.clipToRoundedRect(body, radius: corner)
                ctx.axialGradient(from: CGPoint(x: 0, y: body.maxY), to: CGPoint(x: 0, y: body.minY),
                                  colors: [rgb(252, 253, 254), rgb(206, 211, 217),
                                           rgb(150, 156, 163), rgb(224, 228, 232)],
                                  locations: [0, 0.42, 0.78, 1])
                // Perforations.
                for col in 0..<3 {
                    for row in 0..<2 {
                        let cx = body.minX + len * (0.26 + Double(col) * 0.24)
                        let cy = body.minY + wide * (0.34 + Double(row) * 0.32)
                        ctx.fillCircle(center: CGPoint(x: cx, y: cy), radius: wide * 0.075,
                                       color: rgb(70, 74, 80, 0.75))
                    }
                }
            }
            ctx.strokeCircle(center: CGPoint(x: body.minX + len * 0.86, y: 0), radius: wide * 0.16,
                             width: R * 0.004, color: rgb(90, 94, 100, 0.6))

            // Cartridge and stylus, meeting the groove.
            ctx.fillRoundedRect(CGRect(x: -len * 0.05, y: -wide * 0.30,
                                       width: len * 0.20, height: wide * 0.60),
                                radius: wide * 0.10, color: rgb(38, 38, 44))
            ctx.setFillColor(rgb(20, 20, 24))
            ctx.fill(CGRect(x: len * 0.10, y: -wide * 0.06, width: len * 0.10, height: wide * 0.12))
        }
    }

    private func drawPivot(_ ctx: CGContext, at pivot: CGPoint, direction dir: CGPoint,
                          armLength L: CGFloat, scale R: CGFloat) {
        // Counterweight sits behind the pivot, opposite the headshell.
        let back = dir * -1
        let cwCenter = pivot + back * (L * 0.26)
        ctx.withState {
            ctx.translateBy(x: cwCenter.x, y: cwCenter.y)
            ctx.rotate(by: atan2(back.y, back.x))
            let cw = CGRect(x: -L * 0.15, y: -R * 0.088, width: L * 0.30, height: R * 0.176)

            // Stub of tube joining pivot to weight.
            ctx.setFillColor(rgb(150, 156, 163))
            ctx.fill(CGRect(x: -L * 0.28, y: -R * 0.028, width: L * 0.28, height: R * 0.056))

            ctx.dropShadow(dx: R * 0.015, dy: -R * 0.028, blur: R * 0.035, alpha: 0.45)
            ctx.fillRoundedRect(cw, radius: R * 0.05, color: rgb(60, 60, 66))
            ctx.clearShadow()
            ctx.withState {
                ctx.clipToRoundedRect(cw, radius: R * 0.05)
                ctx.axialGradient(from: CGPoint(x: 0, y: cw.maxY), to: CGPoint(x: 0, y: cw.minY),
                                  colors: [rgb(248, 249, 250), rgb(180, 185, 191),
                                           rgb(78, 82, 88), rgb(206, 210, 215)],
                                  locations: [0, 0.38, 0.80, 1])
                for i in 0..<2 {
                    let x = cw.minX + cw.width * (0.34 + Double(i) * 0.30)
                    ctx.setFillColor(rgb(40, 42, 46, 0.20))
                    ctx.fill(CGRect(x: x, y: cw.minY, width: R * 0.005, height: cw.height))
                }
            }
        }

        // Pivot housing.
        ctx.withState {
            ctx.dropShadow(dx: R * 0.018, dy: -R * 0.032, blur: R * 0.040, alpha: 0.5)
            ctx.fillCircle(center: pivot, radius: R * 0.145, color: rgb(26, 26, 30))
        }
        ctx.withState {
            ctx.clipToCircle(center: pivot, radius: R * 0.145)
            ctx.axialGradient(from: CGPoint(x: pivot.x, y: pivot.y + R * 0.145),
                              to: CGPoint(x: pivot.x, y: pivot.y - R * 0.145),
                              colors: [rgb(90, 92, 98), rgb(30, 30, 36), rgb(12, 12, 16)],
                              locations: [0, 0.5, 1])
        }
        ctx.strokeCircle(center: pivot, radius: R * 0.145, width: R * 0.008, color: rgb(0, 0, 0, 0.5))
        ctx.fillCircle(center: pivot, radius: R * 0.082, color: rgb(58, 58, 64))
        ctx.withState {
            ctx.clipToCircle(center: pivot, radius: R * 0.082)
            ctx.axialGradient(from: CGPoint(x: pivot.x, y: pivot.y + R * 0.082),
                              to: CGPoint(x: pivot.x, y: pivot.y - R * 0.082),
                              colors: [rgb(236, 238, 241), rgb(140, 145, 152), rgb(70, 74, 80)],
                              locations: [0, 0.55, 1])
        }
        ctx.fillCircle(center: pivot, radius: R * 0.020, color: rgb(30, 30, 34, 0.8))
    }

    // MARK: Speed knob + badge

    private func drawControls(_ ctx: CGContext, _ s: Scene, options: RenderOptions) {
        let p = s.plinth
        let dark = options.theme.isDark
        let accent = options.accent

        if options.medium == .walkman { return }   // its controls live on the body
        if options.medium == .cassette {
            drawTransportKeys(ctx, s, options: options)
            drawBadge(ctx, s, dark: dark)
            return
        }
        let knobR = p.width * 0.059
        let knob = CGPoint(x: p.maxX - p.width * 0.097, y: p.minY + p.height * 0.235)

        ctx.withState {
            ctx.dropShadow(dx: knobR * 0.14, dy: -knobR * 0.22, blur: knobR * 0.40, alpha: 0.45)
            ctx.fillCircle(center: knob, radius: knobR,
                           color: dark ? rgb(58, 58, 64) : rgb(150, 116, 68))
        }
        ctx.withState {
            ctx.clipToCircle(center: knob, radius: knobR)
            ctx.radialGradient(center: knob + CGPoint(x: -knobR * 0.35, y: knobR * 0.35),
                               innerRadius: 0, outerRadius: knobR * 1.8,
                               colors: dark ? [rgb(104, 104, 112), rgb(62, 62, 68), rgb(32, 32, 36)]
                                            : [rgb(214, 182, 130), rgb(166, 130, 78), rgb(104, 76, 40)],
                               locations: [0, 0.55, 1])
            // Brushed metal.
            for i in 0..<28 {
                let a = Double(i) / 28 * .pi * 2
                ctx.setStrokeColor(dark ? rgb(235, 240, 250, 0.030) : rgb(255, 245, 220, 0.035))
                ctx.setLineWidth(max(1, knobR * 0.03))
                ctx.move(to: knob + CGPoint.polar(knobR * 0.28, CGFloat(a * 180 / .pi)))
                ctx.addLine(to: knob + CGPoint.polar(knobR, CGFloat(a * 180 / .pi)))
                ctx.strokePath()
            }
        }
        ctx.strokeCircle(center: knob, radius: knobR * 0.985, width: knobR * 0.05,
                         color: dark ? rgb(0, 0, 0, 0.55) : rgb(70, 48, 22, 0.55))
        // Position indicator, pointing at 33⅓.
        ctx.withState {
            if dark {
                ctx.setShadow(offset: .zero, blur: knobR * 0.30, color: accent.cg(0.9))
                ctx.setStrokeColor(accent.scaled(1.25).cg(0.95))
            } else {
                ctx.setStrokeColor(rgb(48, 32, 14, 0.75))
            }
            ctx.setLineWidth(knobR * 0.09)
            ctx.setLineCap(.round)
            ctx.move(to: knob + CGPoint.polar(knobR * 0.20, 128))
            ctx.addLine(to: knob + CGPoint.polar(knobR * 0.78, 128))
            ctx.strokePath()
        }
        for (angle, label) in [(CGFloat(146), "33"), (CGFloat(38), "45")] {
            let at = knob + CGPoint.polar(knobR * 1.42, angle)
            ctx.drawText(label, centeredAt: at, size: knobR * 0.36, weight: .medium,
                         color: dark ? rgb(190, 194, 204, 0.70) : rgb(112, 100, 82, 0.85),
                         kern: knobR * 0.02)
        }

        drawBadge(ctx, s, dark: dark)
    }

    private func drawBadge(_ ctx: CGContext, _ s: Scene, dark: Bool) {
        let p = s.plinth
        // Maker's badge.
        let badge = CGRect(x: p.minX + p.width * 0.043,
                           y: p.minY + p.height * 0.035,
                           width: p.width * 0.145, height: p.height * 0.030)
        ctx.withState {
            ctx.dropShadow(dx: 0, dy: -badge.height * 0.12, blur: badge.height * 0.30, alpha: 0.35)
            ctx.fillRoundedRect(badge, radius: badge.height * 0.18,
                                color: dark ? rgb(14, 14, 16) : rgb(40, 40, 44))
        }
        ctx.withState {
            ctx.clipToRoundedRect(badge, radius: badge.height * 0.18)
            ctx.axialGradient(from: CGPoint(x: 0, y: badge.maxY), to: CGPoint(x: 0, y: badge.minY),
                              colors: [rgb(255, 255, 255, 0.14), rgb(0, 0, 0, 0.18)],
                              locations: [0, 1])
        }
        ctx.drawText("VINYL FOR MAC", centeredAt: CGPoint(x: badge.midX, y: badge.midY),
                     size: badge.height * 0.44, weight: .semibold,
                     color: rgb(236, 234, 230, 0.92), kern: badge.height * 0.09)
    }
}
