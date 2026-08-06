import AppKit
import ServiceManagement

/// Set VINYL_DEBUG=1 to trace the poll/render loop on stderr.
let debugLogging = ProcessInfo.processInfo.environment["VINYL_DEBUG"] == "1"

func dlog(_ message: @autoclosure () -> String) {
    guard debugLogging else { return }
    FileHandle.standardError.write(Data("[vinyl] \(message())\n".utf8))
}

/// One display we're drawing to. Captured as plain values so nothing touches an
/// NSScreen off the main thread (and so screen identity survives reconfiguration).
private struct Target {
    var id: String
    var pixelSize: CGSize
    var scale: CGFloat
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let spotify = SpotifyClient()
    private let artwork = ArtworkLoader()
    private let renderer = VinylRenderer()
    private let wallpaper = WallpaperSetter()
    private let panel = ControlPanel()
    private let lyricsProvider = LyricsProvider()
    private let wallpaperImage = CustomWallpaper()

    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var stages: [String: DesktopStage] = [:]

    private let renderQueue = DispatchQueue(label: "io.vinylwallpaper.render", qos: .userInitiated)
    private var generation = 0

    private var nowPlaying: NowPlaying?
    private var sceneKey = ""          // artwork + display geometry
    private var armKey = ""            // needle position + parked state
    private var warnedAboutPermission = false
    /// False after "Restore previous wallpaper": we stay out of the way until asked back.
    private var isActive = true

    // Lyrics
    private var clock = PlaybackClock()
    private var lyrics: Lyrics?
    private var lyricsTrackID = ""
    private var shownLyricIndex: Int??      // nil = nothing shown yet
    private var lyricTimer: Timer?

    /// Steps the needle takes across a side. Coarse on purpose — each step redraws the
    /// arm layer. Much coarser for flat-composite themes, where there is no arm layer and
    /// a step costs a whole scene rebuild; at Terminal's ~150 columns the difference
    /// between 5 and 24 positions is barely visible anyway.
    private var needleSteps: Int { theme.compositesFlat ? 5 : 24 }

    private var followNeedle: Bool {
        get { UserDefaults.standard.object(forKey: "followNeedle") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "followNeedle") }
    }

    private var spinEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "spinRecord") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "spinRecord") }
    }

    private var theme: Theme {
        get { Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .walnut }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "theme") }
    }

    private var medium: Medium {
        get { Medium(rawValue: UserDefaults.standard.string(forKey: "medium") ?? "") ?? .vinyl }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "medium") }
    }

    private var placement: ScenePlacement {
        get { ScenePlacement(rawValue: UserDefaults.standard.string(forKey: "placement") ?? "")
              ?? .full }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "placement") }
    }

    private var lyricPlacement: LyricPlacement {
        get { LyricPlacement(rawValue: UserDefaults.standard.string(forKey: "lyricPlacement") ?? "")
              ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "lyricPlacement") }
    }

    private var lyricSize: LyricSize {
        get { LyricSize(rawValue: UserDefaults.standard.string(forKey: "lyricSize") ?? "")
              ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "lyricSize") }
    }

    private var lyricsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "showLyrics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showLyrics") }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        wallpaper.captureOriginalsIfNeeded()
        buildStatusItem()
        syncStages()

        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displaysChanged),
            name: NSWorkspace.didWakeNotification, object: nil)

        wirePanel()
        spotify.requestPermission()

        // First ever launch: show the panel, otherwise a menu-bar-only app with a full
        // menu bar looks like nothing happened.
        if !UserDefaults.standard.bool(forKey: "hasShownPanel") {
            UserDefaults.standard.set(true, forKey: "hasShownPanel")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.panel.show()
            }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer?.tolerance = 0.5

        // Lyrics need finer granularity than the 2s Spotify poll, but only arithmetic:
        // the position comes from a local clock, not from another AppleScript call.
        lyricTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.updateLyricLine()
        }
        lyricTimer?.tolerance = 0.1

        tick()
    }

    /// Re-opening from Finder, Spotlight or the Dock brings the panel up.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.show()
        return true
    }

    private func wirePanel() {
        let s = panel.state
        s.spin = spinEnabled
        s.needle = followNeedle
        s.lyrics = lyricsEnabled
        s.theme = theme
        s.medium = medium
        s.placement = placement
        s.lyricPlacement = lyricPlacement
        s.lyricSize = lyricSize
        s.fontLabel = FontChooser.storedName ?? "Theme default"
        s.launchAtLogin = SMAppService.mainApp.status == .enabled
        s.onSpin = { [weak self] on in
            guard let self, on != self.spinEnabled else { return }
            self.toggleSpin()
        }
        s.onNeedle = { [weak self] on in
            guard let self, on != self.followNeedle else { return }
            self.toggleNeedle()
        }
        s.onLyrics = { [weak self] on in
            guard let self, on != self.lyricsEnabled else { return }
            self.toggleLyrics()
        }
        s.onTheme = { [weak self] picked in
            guard let self, picked != self.theme else { return }
            self.setTheme(picked)
        }
        s.onMedium = { [weak self] picked in
            guard let self, picked != self.medium else { return }
            self.medium = picked
            self.rebuildMenu()
            self.forceRedraw()
        }
        s.onPlacement = { [weak self] picked in
            guard let self, picked != self.placement else { return }
            self.placement = picked
            self.rebuildMenu()
            self.forceRedraw()
        }
        s.onChooseWallpaper = { [weak self] in self?.chooseWallpaper() }
        s.onLyricPlacement = { [weak self] picked in
            guard let self, picked != self.lyricPlacement else { return }
            self.lyricPlacement = picked
            self.refreshLyricLine()
        }
        s.onLyricSize = { [weak self] picked in
            guard let self, picked != self.lyricSize else { return }
            self.lyricSize = picked
            self.refreshLyricLine()
        }
        s.onChooseFont = { [weak self] in self?.chooseLyricFont() }
        s.onResetFont = { [weak self] in self?.resetLyricFont() }
        s.onLaunchAtLogin = { [weak self] want in self?.setLaunchAtLogin(want) }
        s.onRedraw = { [weak self] in self?.forceRedraw() }
        s.onToggleActive = { [weak self] in
            guard let self else { return }
            if self.isActive { self.restoreWallpaper() } else { self.resumeWallpaper() }
        }
        s.onQuit = { NSApp.terminate(nil) }
    }

    private func syncPanel() {
        let s = panel.state
        s.spin = spinEnabled
        s.needle = followNeedle
        s.lyrics = lyricsEnabled
        s.theme = theme
        s.medium = medium
        s.placement = placement
        s.lyricPlacement = lyricPlacement
        s.lyricSize = lyricSize
        s.fontLabel = FontChooser.storedName ?? "Theme default"
        s.launchAtLogin = SMAppService.mainApp.status == .enabled
        s.active = isActive
        if let np = nowPlaying {
            s.title = np.title
            s.subtitle = "\(np.artist) — \(np.album)"
            s.playing = np.isPlaying
        } else {
            s.title = spotify.isSpotifyRunning ? "Nothing playing" : "Spotify isn't running"
            s.subtitle = ""
            s.playing = false
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        lyricTimer?.invalidate()
        stages.values.forEach { $0.hide() }
    }

    // MARK: Displays

    private func targets() -> [Target] {
        NSScreen.screens.map {
            Target(id: $0.vinylID, pixelSize: $0.pixelSize, scale: $0.backingScaleFactor)
        }
    }

    /// The live desktop layer backs both the spinning record and the lyric line, so it
    /// has to exist if either is switched on — not just for spinning.
    private var needsStage: Bool { spinEnabled || lyricsEnabled }

    private func syncStages() {
        // Prune before the early return: stale frames should be cleaned up even when
        // we're running as a plain still wallpaper with no live layer.
        let live = Set(NSScreen.screens.map(\.vinylID))
        wallpaper.pruneWallpapers(keeping: live)

        guard needsStage else {
            stages.values.forEach { $0.hide() }
            stages.removeAll()
            return
        }
        for screen in NSScreen.screens {
            if let stage = stages[screen.vinylID] {
                stage.reposition(to: screen)
            } else {
                stages[screen.vinylID] = DesktopStage(screen: screen)
                dlog("stage created for display \(screen.vinylID)")
            }
        }
        for (id, stage) in stages where !live.contains(id) {
            stage.hide()
            stages.removeValue(forKey: id)
        }
    }

    @objc private func displaysChanged() {
        syncStages()
        sceneKey = ""
        armKey = ""
        tick()
    }

    // MARK: Poll loop

    private func tick() {
        guard isActive else { return }
        let state = spotify.fetch()

        if spotify.permissionDenied {
            if !warnedAboutPermission {
                warnedAboutPermission = true
                rebuildMenu()
                presentPermissionAlert()
            }
            return
        }

        guard case .track(let np) = state else {
            dlog("state: \(state)")
            if nowPlaying != nil { nowPlaying = nil; rebuildMenu() }
            stages.values.forEach { $0.setSpinning(false) }
            return
        }

        let trackChanged = nowPlaying?.trackID != np.trackID
        nowPlaying = np
        if trackChanged { rebuildMenu() }

        // The record turns whenever the music is playing.
        stages.values.forEach { $0.setSpinning(spinEnabled && np.isPlaying && !theme.compositesFlat) }

        // Re-anchor every poll: this corrects for drift and catches seeks.
        clock.anchor(position: np.position, playing: np.isPlaying)
        refreshLyrics(for: np, trackChanged: trackChanged)

        let list = targets()
        let geometry = list.map { "\($0.id):\(Int($0.pixelSize.width))x\(Int($0.pixelSize.height))" }
            .joined(separator: ",")

        var newSceneKey = "\(np.artworkURL)|\(theme.rawValue)|\(medium.rawValue)"
            + "|\(placement.rawValue)|\(CustomWallpaper.storedPath ?? "-")|\(geometry)"
        if medium == .cassette {
            // The spools' radii change as tape winds across, so the scene is rebuilt per
            // step. Rotation is free, but the wound diameter isn't.
            newSceneKey += "|tape\(followNeedle ? Int(np.progress * Double(needleSteps)) : 0)|\(np.isPlaying)"
        }
        if theme.compositesFlat {
            // No separate arm layer to update, so the needle position is part of the scene.
            newSceneKey += "|arm\(followNeedle && np.isPlaying ? Int(np.progress * Double(needleSteps)) : 0)|\(np.isPlaying)"
        }
        let bucket = followNeedle && np.isPlaying ? Int(np.progress * Double(needleSteps)) : 0
        let newArmKey = "\(np.isPlaying)|\(bucket)|\(followNeedle)|\(geometry)"

        if newSceneKey != sceneKey {
            dlog("scene: \(np.title) — \(np.artist)")
            sceneKey = newSceneKey
            armKey = newArmKey
            rebuildScene(np, targets: list, progress: needleProgress(bucket),
                         cue: trackChanged)
        } else if theme.armRotates, medium == .vinyl {
            // Rotation only — no bitmap work at all while a side plays.
            sweepArm(np, targets: list)
        } else if newArmKey != armKey, !theme.compositesFlat, medium == .vinyl {
            dlog("needle: bucket \(bucket) playing=\(np.isPlaying)")
            armKey = newArmKey
            rebuildArm(targets: list, progress: needleProgress(bucket), parked: !np.isPlaying)
        }
    }

    // MARK: Lyrics

    private func refreshLyrics(for track: NowPlaying, trackChanged: Bool) {
        if trackChanged || track.trackID != lyricsTrackID {
            lyricsTrackID = track.trackID
            lyrics = nil
            shownLyricIndex = nil
            clearLyricLayers()
        }
        guard lyricsEnabled else { return }

        // `nil` outer means "still fetching"; `.some(nil)` means "none exist".
        if let resolved = lyricsProvider.lyrics(for: track, completion: { [weak self] fetched in
            guard let self, track.trackID == self.lyricsTrackID else { return }
            self.lyrics = fetched
            self.shownLyricIndex = nil
            dlog("lyrics: \(fetched.map { "\($0.lines.count) lines" } ?? "none")")
            self.updateLyricLine()
        }) {
            lyrics = resolved
        }
    }

    /// Called at 4Hz. Cheap by design: it only reads a local clock and compares an index,
    /// and re-renders only when the line actually changes.
    private func updateLyricLine() {
        guard isActive, lyricsEnabled, let lyrics, !stages.isEmpty else { return }

        let index = lyrics.index(at: clock.position)
        guard shownLyricIndex != .some(index) else { return }
        shownLyricIndex = .some(index)

        guard let current = lyrics.line(index) else {
            clearLyricLayers()
            return
        }
        dlog(String(format: "lyric @%.1fs: %@", clock.position, current))
        let next = lyrics.line((index ?? -1) + 1)

        let list = targets()
        let theme = self.theme
        let placement = self.placement
        let lyricBackground = theme == .custom ? wallpaperImage.image() : nil
        let lyricPlacement = self.lyricPlacement
        let lyricSize = self.lyricSize
        let fontName = FontChooser.storedName
        renderQueue.async { [weak self] in
            guard let self else { return }
            for target in list {
                guard let rendered = self.renderer.renderLyrics(
                    current: current, next: next, pixelSize: target.pixelSize,
                    theme: theme, placement: placement,
                    background: lyricBackground, lyricPlacement: lyricPlacement,
                    sizeScale: lyricSize.scale,
                    fontName: fontName) else { continue }
                DispatchQueue.main.async {
                    guard self.shownLyricIndex == .some(index) else { return }
                    self.stages[target.id]?.setLyric(rendered.image, frame: rendered.frame,
                                                     scale: target.scale)
                }
            }
        }
    }

    private func clearLyricLayers() {
        for target in targets() {
            stages[target.id]?.setLyric(nil, frame: .zero, scale: target.scale)
        }
    }

    private func needleProgress(_ bucket: Int) -> Double {
        followNeedle ? (Double(bucket) + 0.5) / Double(needleSteps) : 0.12
    }

    /// Continuous position from the local clock, rather than the coarse bucket used for
    /// bitmap redraws.
    private func livePosition(_ np: NowPlaying) -> Double {
        guard np.duration > 1 else { return 0 }
        return min(max(clock.position / np.duration, 0), 1)
    }

    /// Aims the arm slightly *ahead* of the music and animates over that interval, so it
    /// glides continuously between polls instead of stepping once every two seconds.
    private func sweepArm(_ np: NowPlaying, targets list: [Target]) {
        guard followNeedle else { return }
        let lookahead = 2.6
        let parked = !np.isPlaying
        let now = livePosition(np)
        let ahead = np.duration > 1
            ? min(1, now + lookahead / np.duration)
            : now

        for target in list {
            guard let stage = stages[target.id] else { continue }
            if parked {
                stage.sweepArm(to: renderer.armRotation(pixelSize: target.pixelSize,
                                                        progress: now, parked: true),
                               duration: 0.9, linear: false)
            } else {
                stage.sweepArm(to: renderer.armRotation(pixelSize: target.pixelSize,
                                                        progress: ahead, parked: false),
                               duration: lookahead)
            }
        }
    }

    // MARK: Rendering

    private func rebuildScene(_ np: NowPlaying, targets list: [Target], progress: Double,
                              cue: Bool = false) {
        generation += 1
        let gen = generation
        let url = np.artworkURL
        let parked = !np.isPlaying

        let theme = self.theme
        let medium = self.medium
        let placement = self.placement
        let background = theme == .custom ? wallpaperImage.image() : nil
        let backgroundIsLight = wallpaperImage.isLight
        let album = np.album, artist = np.artist
        renderQueue.async { [weak self] in
            guard let self, let cover = self.artwork.load(url) else {
                dlog("artwork load failed")
                return
            }
            // One extraction per scene, not per display — it's the same cover.
            let accent = theme.fixedAccent
                ?? (theme.derivesAccentFromArtwork ? Accent.from(cover) : .fallback)

            for target in list {
                let options = RenderOptions(pixelSize: target.pixelSize,
                                            progress: progress, parked: parked,
                                            theme: theme, accent: accent,
                                            album: album, artist: artist, medium: medium,
                                            placement: placement, background: background,
                                            backgroundIsLight: backgroundIsLight)
                guard let layers = self.renderer.renderLayers(artwork: cover, options: options),
                      let flat = self.renderer.flatten(layers, pixelSize: target.pixelSize)
                else { continue }

                DispatchQueue.main.async {
                    guard gen == self.generation else { return }
                    self.stages[target.id]?.setScene(layers, scale: target.scale)
                    self.stages[target.id]?.setReels(layers.reels, scale: target.scale)
                    if theme.armRotates, medium == .vinyl, let stage = self.stages[target.id] {
                        let live = self.followNeedle ? self.livePosition(np) : 0.12
                        let start = self.renderer.armRotation(pixelSize: target.pixelSize,
                                                              progress: live, parked: parked)
                        stage.setArmPivot(self.renderer.armAnchor(pixelSize: target.pixelSize),
                                          frame: layers.armFrame, scale: target.scale,
                                          angle: cue ? start : start)
                        if cue && !parked {
                            let rest = self.renderer.armRotation(pixelSize: target.pixelSize,
                                                                 progress: 0, parked: true)
                            stage.cueArm(parked: rest, start: start)
                        }
                    }
                    // Also leave a still frame as the real desktop picture, so the
                    // scene survives quitting the app.
                    if let screen = NSScreen.screens.first(where: { $0.vinylID == target.id }) {
                        self.wallpaper.apply(flat, to: screen)
                    }
                    self.panel.state.cover = NSImage(cgImage: cover,
                                                     size: NSSize(width: 300, height: 300))
                    dlog("applied scene for \(target.id)")
                }
            }
        }
    }

    private func rebuildArm(targets list: [Target], progress: Double, parked: Bool) {
        generation += 1
        let gen = generation

        let theme = self.theme
        renderQueue.async { [weak self] in
            guard let self else { return }
            for target in list {
                let options = RenderOptions(pixelSize: target.pixelSize,
                                            progress: progress, parked: parked, theme: theme,
                                            accent: theme.fixedAccent ?? .fallback,
                                            placement: self.placement)
                guard let arm = self.renderer.renderArm(options: options) else { continue }
                DispatchQueue.main.async {
                    guard gen == self.generation else { return }
                    self.stages[target.id]?.setArm(arm.image, frame: arm.frame, scale: target.scale)
                }
            }
        }
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "opticaldisc",
                                   accessibilityDescription: "Vinyl Wallpaper")
            button.image?.isTemplate = true
        }
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self
        rebuildMenu()
    }

    private func rebuildMenu() {
        syncPanel()
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()

        if spotify.permissionDenied {
            let warn = NSMenuItem(title: "Allow control of Spotify…",
                                  action: #selector(openAutomationSettings), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
            menu.addItem(NSMenuItem(title: "Then quit and reopen Vinyl Wallpaper.",
                                    action: nil, keyEquivalent: ""))
        } else if let np = nowPlaying {
            let title = NSMenuItem(title: np.title, action: nil, keyEquivalent: "")
            title.attributedTitle = NSAttributedString(string: np.title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
            menu.addItem(title)
            menu.addItem(NSMenuItem(title: "\(np.artist) — \(np.album)", action: nil, keyEquivalent: ""))
            if !np.isPlaying {
                menu.addItem(NSMenuItem(title: "Paused", action: nil, keyEquivalent: ""))
            }
        } else if spotify.isSpotifyRunning {
            menu.addItem(NSMenuItem(title: "Nothing playing", action: nil, keyEquivalent: ""))
        } else {
            menu.addItem(NSMenuItem(title: "Spotify isn’t running", action: nil, keyEquivalent: ""))
        }

        menu.addItem(.separator())

        let sceneItem = NSMenuItem(title: "Turntable", action: nil, keyEquivalent: "")
        let sceneMenu = NSMenu()
        for option in ScenePlacement.allCases {
            let item = NSMenuItem(title: option.displayName,
                                  action: #selector(pickPlacement(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == placement ? .on : .off
            sceneMenu.addItem(item)
        }
        sceneItem.submenu = sceneMenu
        menu.addItem(sceneItem)

        let chooseWallpaper = NSMenuItem(title: "Choose my wallpaper…",
                                         action: #selector(chooseWallpaper), keyEquivalent: "")
        chooseWallpaper.target = self
        chooseWallpaper.toolTip = "Pick an image, then set Background to \"My wallpaper\""
        menu.addItem(chooseWallpaper)

        let mediumItem = NSMenuItem(title: "Playing on", action: nil, keyEquivalent: "")
        let mediumMenu = NSMenu()
        for option in Medium.allCases {
            let item = NSMenuItem(title: option.displayName,
                                  action: #selector(pickMedium(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == medium ? .on : .off
            mediumMenu.addItem(item)
        }
        mediumItem.submenu = mediumMenu
        menu.addItem(mediumItem)

        let background = NSMenuItem(title: "Background", action: nil, keyEquivalent: "")
        let backgroundMenu = NSMenu()
        for option in Theme.allCases {
            let item = NSMenuItem(title: option.displayName,
                                  action: #selector(pickTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == theme ? .on : .off
            backgroundMenu.addItem(item)
        }
        background.submenu = backgroundMenu
        menu.addItem(background)

        let openPanel = NSMenuItem(title: "Controls…", action: #selector(showPanel), keyEquivalent: ",")
        openPanel.target = self
        menu.addItem(openPanel)

        let spin = NSMenuItem(title: "Spin the record", action: #selector(toggleSpin), keyEquivalent: "")
        spin.target = self
        spin.state = spinEnabled ? .on : .off
        spin.toolTip = "Turn the record at 33⅓ rpm on a live desktop layer"
        menu.addItem(spin)

        let needle = NSMenuItem(title: "Follow the needle",
                                action: #selector(toggleNeedle), keyEquivalent: "")
        needle.target = self
        needle.state = followNeedle ? .on : .off
        needle.toolTip = "Track the tonearm inward as the song plays"
        menu.addItem(needle)

        let lyricsItem = NSMenuItem(title: "Show lyrics", action: #selector(toggleLyrics), keyEquivalent: "")
        lyricsItem.target = self
        lyricsItem.state = lyricsEnabled ? .on : .off
        lyricsItem.toolTip = "Show the current line above the turntable, synced to the music"
        menu.addItem(lyricsItem)

        let lyricMenuItem = NSMenuItem(title: "Lyric line", action: nil, keyEquivalent: "")
        let lyricMenu = NSMenu()
        lyricMenu.addItem(sectionHeader("Position"))
        for option in LyricPlacement.allCases {
            let item = NSMenuItem(title: option.displayName,
                                  action: #selector(pickLyricPlacement(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == lyricPlacement ? .on : .off
            lyricMenu.addItem(item)
        }
        lyricMenu.addItem(.separator())
        lyricMenu.addItem(sectionHeader("Size"))
        for option in LyricSize.allCases {
            let item = NSMenuItem(title: option.displayName,
                                  action: #selector(pickLyricSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == lyricSize ? .on : .off
            lyricMenu.addItem(item)
        }
        lyricMenu.addItem(.separator())
        let fontItem = NSMenuItem(title: "Choose font…", action: #selector(chooseLyricFont),
                                  keyEquivalent: "")
        fontItem.target = self
        lyricMenu.addItem(fontItem)
        let resetFont = NSMenuItem(title: FontChooser.storedName.map { "Using \($0)" }
                                          ?? "Using the theme's font",
                                   action: #selector(resetLyricFont), keyEquivalent: "")
        resetFont.target = self
        resetFont.isEnabled = FontChooser.storedName != nil
        resetFont.toolTip = "Click to go back to the theme's own font"
        lyricMenu.addItem(resetFont)
        lyricMenuItem.submenu = lyricMenu
        menu.addItem(lyricMenuItem)

        let refresh = NSMenuItem(title: "Redraw now", action: #selector(forceRedraw), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        let login = NSMenuItem(title: "Open at Login",
                               action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let restore = isActive
            ? NSMenuItem(title: "Restore previous wallpaper",
                         action: #selector(restoreWallpaper), keyEquivalent: "")
            : NSMenuItem(title: "Put the record back on",
                         action: #selector(resumeWallpaper), keyEquivalent: "")
        restore.target = self
        menu.addItem(restore)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Vinyl Wallpaper", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func showPanel() { panel.show() }

    /// A dimmed, non-selectable caption used to group a submenu.
    private func sectionHeader(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func pickPlacement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let picked = ScenePlacement(rawValue: raw), picked != placement else { return }
        placement = picked
        rebuildMenu()
        forceRedraw()
    }

    @objc private func chooseWallpaper() {
        guard CustomWallpaper.choose() else { return }
        // Picking an image is only useful if you can see it, so switch to it.
        theme = .custom
        rebuildMenu()
        forceRedraw()
    }

    @objc private func pickMedium(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let picked = Medium(rawValue: raw), picked != medium else { return }
        medium = picked
        rebuildMenu()
        forceRedraw()
    }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let picked = Theme(rawValue: raw), picked != theme else { return }
        setTheme(picked)
    }

    private func setTheme(_ picked: Theme) {
        theme = picked
        rebuildMenu()
        forceRedraw()
    }

    @objc private func toggleSpin() {
        spinEnabled.toggle()
        syncStages()
        rebuildMenu()
        forceRedraw()
    }

    @objc private func pickLyricPlacement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let picked = LyricPlacement(rawValue: raw), picked != lyricPlacement else { return }
        lyricPlacement = picked
        refreshLyricLine()
    }

    @objc private func pickLyricSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let picked = LyricSize(rawValue: raw), picked != lyricSize else { return }
        lyricSize = picked
        refreshLyricLine()
    }

    @objc private func chooseLyricFont() {
        FontChooser.shared.show(current: FontChooser.storedName) { [weak self] name in
            FontChooser.storedName = name
            self?.refreshLyricLine()
        }
    }

    @objc private func resetLyricFont() {
        FontChooser.storedName = nil
        refreshLyricLine()
    }

    /// Lyric-only settings don't touch the scene, so redraw just the line.
    private func refreshLyricLine() {
        shownLyricIndex = nil
        rebuildMenu()
        updateLyricLine()
    }

    @objc private func toggleLyrics() {
        lyricsEnabled.toggle()
        shownLyricIndex = nil
        syncStages()
        if lyricsEnabled {
            if let np = nowPlaying { refreshLyrics(for: np, trackChanged: false) }
            updateLyricLine()
        } else {
            clearLyricLayers()
        }
        rebuildMenu()
    }

    @objc private func toggleNeedle() {
        followNeedle.toggle()
        rebuildMenu()
        forceRedraw()
    }

    @objc private func forceRedraw() {
        isActive = true
        if stages.isEmpty && needsStage { syncStages() }
        sceneKey = ""
        armKey = ""
        tick()
    }

    @objc private func restoreWallpaper() {
        isActive = false
        generation += 1                 // drop anything mid-render
        stages.values.forEach { $0.hide() }
        stages.removeAll()
        wallpaper.restoreOriginals()
        rebuildMenu()
    }

    @objc private func resumeWallpaper() {
        forceRedraw()
        rebuildMenu()
    }

    @objc private func toggleLaunchAtLogin() {
        setLaunchAtLogin(SMAppService.mainApp.status != .enabled)
    }

    /// Idempotent on purpose: only touches the login item when the requested state
    /// differs from reality, so a spurious callback can't silently register us.
    private func setLaunchAtLogin(_ want: Bool) {
        let enabled = SMAppService.mainApp.status == .enabled
        guard want != enabled else { return }
        do {
            if enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        rebuildMenu()
    }

    @objc private func openAutomationSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func presentPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Vinyl Wallpaper needs permission to read Spotify"
        alert.informativeText = """
        macOS blocked the request. Open Privacy & Security → Automation, \
        enable Spotify under Vinyl Wallpaper, then reopen the app.
        """
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { openAutomationSettings() }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { rebuildMenu() }
}

// Writes an .iconset directory for iconutil. Used by build.sh.
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--iconset" {
    let dir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let renderer = VinylRenderer()
    // (point size, scale) pairs iconutil expects.
    let variants: [(Int, Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1),
                                  (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
    for (points, scale) in variants {
        guard let image = renderer.renderIcon(side: points * scale) else { exit(1) }
        let suffix = scale == 2 ? "@2x" : ""
        let out = dir.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        guard let dest = CGImageDestinationCreateWithURL(
            out as CFURL, "public.png" as CFString, 1, nil) else { exit(1) }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
    print(dir.path)
    exit(0)
}

// Offline preview, for iterating on the artwork without touching the desktop:
//   VinylWallpaper --preview <cover url or path> <out.png> [width] [height] [progress|parked]
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--preview" {
    let args = CommandLine.arguments
    let out = URL(fileURLWithPath: args[3])
    let width = args.count > 4 ? Double(args[4]) ?? 3024 : 3024
    let height = args.count > 5 ? Double(args[5]) ?? 1964 : 1964
    let mode = args.count > 6 ? args[6] : "0.2"

    guard let cover = ArtworkLoader().load(args[2]) else {
        FileHandle.standardError.write(Data("could not load cover: \(args[2])\n".utf8))
        exit(1)
    }
    let size = CGSize(width: width, height: height)
    // VINYL_THEME=midnight to preview the dark theme; VINYL_MEDIUM=cassette for the deck.
    let theme = Theme(rawValue: ProcessInfo.processInfo.environment["VINYL_THEME"] ?? "") ?? .walnut
    let medium = Medium(rawValue: ProcessInfo.processInfo.environment["VINYL_MEDIUM"] ?? "") ?? .vinyl
    let placement = ScenePlacement(
        rawValue: ProcessInfo.processInfo.environment["VINYL_PLACEMENT"] ?? "") ?? .full
    let bgPath = ProcessInfo.processInfo.environment["VINYL_BG"]
    let bg: CGImage? = bgPath.flatMap { path in
        CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
    let options = RenderOptions(pixelSize: size, progress: Double(mode) ?? 0,
                                parked: mode == "parked", theme: theme,
                                accent: theme.fixedAccent ?? .from(cover),
                                album: ProcessInfo.processInfo.environment["VINYL_ALBUM"] ?? "",
                                artist: ProcessInfo.processInfo.environment["VINYL_ARTIST"] ?? "",
                                medium: medium, placement: placement, background: bg)
    let renderer = VinylRenderer()
    guard var image = renderer.render(artwork: cover, options: options) else { exit(1) }

    // Optional trailing args: a lyric line and the following line, for checking type.
    if args.count > 7, !args[7].isEmpty {
        let next = args.count > 8 ? args[8] : nil
        let lp = LyricPlacement(
            rawValue: ProcessInfo.processInfo.environment["VINYL_LYRIC_AT"] ?? "") ?? .auto
        let ls = LyricSize(
            rawValue: ProcessInfo.processInfo.environment["VINYL_LYRIC_SIZE"] ?? "") ?? .medium
        let lf = ProcessInfo.processInfo.environment["VINYL_LYRIC_FONT"]
        if let lyric = renderer.renderLyrics(current: args[7], next: next, pixelSize: size,
                                             theme: theme, placement: placement,
                                             background: bg, lyricPlacement: lp,
                                             sizeScale: ls.scale, fontName: lf),
           let ctx = CGContext(data: nil, width: Int(width), height: Int(height),
                               bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                           CGBitmapInfo.byteOrder32Big.rawValue) {
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
            ctx.draw(lyric.image, in: lyric.frame)
            if let composited = ctx.makeImage() { image = composited }
        }
    }

    guard let dest = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)
    else { exit(1) }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print(out.path)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
