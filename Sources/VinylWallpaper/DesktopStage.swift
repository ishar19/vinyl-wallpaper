import AppKit
import QuartzCore

/// A borderless window pinned at desktop-picture level — below your icons and every
/// app window — hosting the scene as three Core Animation layers. The record layer
/// spins on the render server, so a turning platter costs essentially no CPU.
final class DesktopStage {
    /// 33⅓ rpm.
    static let secondsPerRevolution = 60.0 / (100.0 / 3.0)

    let screenID: String
    private let window: NSWindow
    private let root = CALayer()
    private let backdropLayer = CALayer()
    private let recordLayer = CALayer()
    private let armLayer = CALayer()
    /// Two cassette reels. Kept as fixed layers rather than created on demand so z-order
    /// stays put: they must sit above the arm and below the overlay, which carries the
    /// cassette window's glass.
    private let reelLayers = [CALayer(), CALayer()]
    private var reelSpins: [Double] = []
    private let overlayLayer = CALayer()
    private let lyricLayer = CALayer()
    private var spinning = false
    /// Where the arm currently sits, so sweeps can animate from the right place.
    private var armAngle: CGFloat = 0

    init(screen: NSScreen) {
        screenID = screen.vinylID

        window = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                          backing: .buffered, defer: false, screen: screen)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isExcludedFromWindowsMenu = true

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = root
        view.layerContentsRedrawPolicy = .never
        window.contentView = view

        root.backgroundColor = NSColor.black.cgColor
        for layer in [backdropLayer, recordLayer, armLayer] + reelLayers + [overlayLayer, lyricLayer] {
            layer.masksToBounds = false
            layer.isOpaque = false
            root.addSublayer(layer)
        }
        // Bilinear on the record keeps its edge smooth while it turns.
        recordLayer.minificationFilter = .trilinear
        recordLayer.magnificationFilter = .trilinear

        window.orderBack(nil)
    }

    func show() { window.orderBack(nil) }

    func hide() { window.orderOut(nil) }

    func reposition(to screen: NSScreen) {
        window.setFrame(screen.frame, display: true)
        window.contentView?.frame = NSRect(origin: .zero, size: screen.frame.size)
        root.frame = CGRect(origin: .zero, size: screen.frame.size)
    }

    /// `layers` are in pixels; `scale` converts them to the window's point space.
    func setScene(_ layers: VinylRenderer.SceneLayers, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for layer in [root, backdropLayer, recordLayer, armLayer] + reelLayers + [overlayLayer, lyricLayer] {
            layer.contentsScale = scale
        }
        root.frame = CGRect(origin: .zero, size: window.frame.size)

        backdropLayer.frame = root.bounds
        backdropLayer.contents = layers.backdrop

        recordLayer.contents = layers.record
        recordLayer.frame = layers.recordFrame.dividedBy(scale)

        armLayer.contents = layers.arm
        armLayer.frame = layers.armFrame.dividedBy(scale)

        overlayLayer.contents = layers.overlay
        overlayLayer.frame = root.bounds

        CATransaction.commit()
    }

    /// Positions the reels. `bounds` + `position` rather than `frame`, because these layers
    /// carry a rotation transform and the frame setter reads the *transformed* bounding box.
    func setReels(_ reels: [VinylRenderer.Reel], scale: CGFloat) {
        reelSpins = reels.map(\.secondsPerTurn)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, layer) in reelLayers.enumerated() {
            guard index < reels.count else {
                layer.contents = nil
                layer.isHidden = true
                continue
            }
            let reel = reels[index]
            let side = reel.side / scale
            layer.isHidden = false
            layer.contentsScale = scale
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.position = CGPoint(x: reel.center.x / scale, y: reel.center.y / scale)
            layer.contents = reel.image
        }
        CATransaction.commit()
        applyReelSpin()
    }

    /// Each reel gets its own duration: constant tape speed means a full spool turns slowly
    /// and an empty one races, so they must not share an animation.
    private func applyReelSpin() {
        for (index, layer) in reelLayers.enumerated() {
            guard index < reelSpins.count else { layer.removeAnimation(forKey: "spin"); continue }
            let seconds = reelSpins[index]
            let existing = layer.animation(forKey: "spin") as? CABasicAnimation
            if let existing, abs((existing.duration) - seconds) < 0.02 { continue }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = seconds
            spin.repeatCount = .greatestFiniteMagnitude
            spin.isRemovedOnCompletion = false
            spin.timingFunction = CAMediaTimingFunction(name: .linear)
            layer.add(spin, forKey: "spin")
        }
        for layer in reelLayers {
            if spinning { resumeClock(layer) } else { pauseClock(layer) }
        }
    }

    /// Only the tonearm changed — leave the spinning record untouched so it doesn't
    /// jump when the needle tracks inward. Used by themes whose arm is redrawn per
    /// position rather than rotated.
    func setArm(_ image: CGImage, frame: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        armLayer.contents = image
        armLayer.frame = frame.dividedBy(scale)
        CATransaction.commit()
    }

    /// Pins the arm layer's anchor to the pivot so rotation sweeps the arm the way a real
    /// pivoted arm moves. anchorPoint has to be set *before* the frame, since the frame
    /// setter derives `position` from whatever anchor is current.
    func setArmPivot(_ anchor: CGPoint, frame: CGRect, scale: CGFloat, angle: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Identity first: `frame` reads the *transformed* bounding box, so setting it
        // while a rotation is still applied would misplace the layer.
        armLayer.transform = CATransform3DIdentity
        armLayer.anchorPoint = anchor
        armLayer.frame = frame.dividedBy(scale)
        armLayer.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        CATransaction.commit()
        armAngle = angle
    }

    /// Sweeps the arm toward `angle` over `duration`. Called once per poll with a target
    /// slightly ahead of the music, so the arm keeps moving between polls instead of
    /// stepping.
    func sweepArm(to angle: CGFloat, duration: Double, linear: Bool = true) {
        guard abs(angle - armAngle) > 0.0002 || duration <= 0 else { return }
        let from = armAngle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        armLayer.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        CATransaction.commit()
        armAngle = angle

        let sweep = CABasicAnimation(keyPath: "transform.rotation.z")
        sweep.fromValue = from
        sweep.toValue = angle
        sweep.duration = duration
        sweep.timingFunction = CAMediaTimingFunction(name: linear ? .linear : .easeInEaseOut)
        armLayer.add(sweep, forKey: "armSweep")
    }

    /// The cue: lift back to the rest, hold, then swing in and drop onto the first groove.
    /// What a person does when they put a new record on.
    func cueArm(parked: CGFloat, start: CGFloat) {
        let from = armAngle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        armLayer.transform = CATransform3DMakeRotation(start, 0, 0, 1)
        CATransaction.commit()
        armAngle = start

        let cue = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        cue.values = [from, parked, parked, start]
        cue.keyTimes = [0, 0.34, 0.58, 1.0]
        cue.timingFunctions = [
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]
        cue.duration = 1.6
        armLayer.add(cue, forKey: "armSweep")
    }

    /// Swaps the lyric line with a crossfade. Passing nil clears it — used when a track
    /// has no lyrics, or when the feature is switched off.
    func setLyric(_ image: CGImage?, frame: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lyricLayer.contentsScale = scale
        if frame != .zero { lyricLayer.frame = frame.dividedBy(scale) }
        CATransaction.commit()

        // CATransition, not CABasicAnimation: `contents` holds a CGImage, which can't be
        // interpolated — a property animation on it suppresses the layer instead of
        // fading it. A transition cross-dissolves the rendered content, which is the
        // effect we actually want.
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.34
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        lyricLayer.add(fade, forKey: "lyricFade")
        lyricLayer.contents = image
    }

    func setSpinning(_ shouldSpin: Bool) {
        guard shouldSpin != spinning else { return }
        spinning = shouldSpin

        if shouldSpin {
            if recordLayer.animation(forKey: "spin") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = -2 * Double.pi          // clockwise, seen from above
                spin.duration = Self.secondsPerRevolution
                spin.repeatCount = .greatestFiniteMagnitude
                spin.isRemovedOnCompletion = false
                spin.timingFunction = CAMediaTimingFunction(name: .linear)
                recordLayer.add(spin, forKey: "spin")
            }
            resumeClock(recordLayer)
            reelLayers.forEach { resumeClock($0) }
        } else {
            pauseClock(recordLayer)
            reelLayers.forEach { pauseClock($0) }
        }
    }

    /// Freeze a layer's own clock so it stops where it is, the way a platter holds its
    /// position when you lift the needle — and the way tape reels hold theirs on pause.
    private func pauseClock(_ layer: CALayer) {
        guard layer.speed != 0 else { return }
        let stopped = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = stopped
    }

    private func resumeClock(_ layer: CALayer) {
        guard layer.speed == 0 else { return }
        let stopped = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - stopped
    }
}

private extension CGRect {
    func dividedBy(_ scale: CGFloat) -> CGRect {
        CGRect(x: minX / scale, y: minY / scale, width: width / scale, height: height / scale)
    }
}
