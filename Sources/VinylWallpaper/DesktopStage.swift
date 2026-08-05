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
    private let overlayLayer = CALayer()
    private let lyricLayer = CALayer()
    private var spinning = false
    /// Where the arm currently sits, so sweeps can animate from the right place.
    private var armAngle: CGFloat = 0
    /// False until the first scene lands, so the opening frame doesn't fade up from black.
    private var hasScene = false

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
        for layer in [backdropLayer, recordLayer, armLayer, overlayLayer, lyricLayer] {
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
    ///
    /// `dissolve` cross-fades from the outgoing scene. The transitions are added to every
    /// layer *before* the contents change and inside one transaction, so they run in step
    /// rather than as four separate fades. `setDisableActions` suppresses implicit
    /// animations only — an explicit transition added with `add(_:forKey:)` still runs.
    func setScene(_ layers: VinylRenderer.SceneLayers, scale: CGFloat, dissolve: Bool = false) {
        if dissolve && hasScene {
            for layer in [backdropLayer, recordLayer, armLayer, overlayLayer] {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.62
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(fade, forKey: "sceneFade")
            }
        }
        hasScene = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for layer in [root, backdropLayer, recordLayer, armLayer, overlayLayer, lyricLayer] {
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
            resumeLayerClock()
        } else {
            pauseLayerClock()
        }
    }

    /// Freeze the layer's own clock so the record stops where it is, the way a
    /// platter holds its position when you lift the needle.
    private func pauseLayerClock() {
        guard recordLayer.speed != 0 else { return }
        let stopped = recordLayer.convertTime(CACurrentMediaTime(), from: nil)
        recordLayer.speed = 0
        recordLayer.timeOffset = stopped
    }

    private func resumeLayerClock() {
        guard recordLayer.speed == 0 else { return }
        let stopped = recordLayer.timeOffset
        recordLayer.speed = 1
        recordLayer.timeOffset = 0
        recordLayer.beginTime = 0
        recordLayer.beginTime = recordLayer.convertTime(CACurrentMediaTime(), from: nil) - stopped
    }
}

private extension CGRect {
    func dividedBy(_ scale: CGFloat) -> CGRect {
        CGRect(x: minX / scale, y: minY / scale, width: width / scale, height: height / scale)
    }
}
