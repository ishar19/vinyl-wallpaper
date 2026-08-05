import AppKit
import CoreGraphics
import UniformTypeIdentifiers

/// Writes rendered images to disk and points the desktop at them.
final class WallpaperSetter {
    private let dir: URL
    /// macOS caches the desktop picture by path, so we alternate two filenames
    /// per screen to force it to actually re-read the file.
    private var flip = 0

    private let originalsKey = "originalWallpapers"

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = support.appendingPathComponent("VinylWallpaper", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Remembers what the desktop looked like before we touched it (once, ever).
    func captureOriginalsIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.dictionary(forKey: originalsKey) == nil else { return }
        var map: [String: String] = [:]
        for screen in NSScreen.screens {
            guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { continue }
            if url.path.hasPrefix(dir.path) { continue }   // never record our own output
            map[screen.vinylID] = url.path
        }
        defaults.set(map, forKey: originalsKey)
    }

    func restoreOriginals() {
        guard let map = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: String]
        else { return }
        for screen in NSScreen.screens {
            guard let path = map[screen.vinylID] else { continue }
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { continue }
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        }
    }

    /// Deletes wallpaper frames for displays that are no longer attached. Without this
    /// we leak one multi-megabyte PNG per display that has ever been plugged in.
    func pruneWallpapers(keeping liveIDs: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            let name = file.lastPathComponent
            // desk-<displayID>-<slot>.png
            guard name.hasPrefix("desk-"), name.hasSuffix(".png") else { continue }
            let parts = name.dropFirst("desk-".count).dropLast(".png".count)
                .split(separator: "-")
            guard let id = parts.first, !liveIDs.contains(String(id)) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    func apply(_ image: CGImage, to screen: NSScreen) {
        flip ^= 1
        let file = dir.appendingPathComponent("desk-\(screen.vinylID)-\(flip).png")
        guard write(image, to: file) else { return }
        try? NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
            .imageScaling: NSImageScaling.scaleAxesIndependently.rawValue,
            .allowClipping: true,
        ])
        // Clear the other slot so we don't leave stale multi-megabyte PNGs around.
        let other = dir.appendingPathComponent("desk-\(screen.vinylID)-\(flip ^ 1).png")
        try? FileManager.default.removeItem(at: other)
    }

    private func write(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}

extension NSScreen {
    /// Stable-enough identifier for a display across relaunches.
    var vinylID: String {
        if let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return number.stringValue
        }
        return "\(Int(frame.origin.x))x\(Int(frame.origin.y))"
    }

    /// Backing-store pixel dimensions, so we render at native retina resolution.
    var pixelSize: CGSize {
        let scale = backingScaleFactor
        return CGSize(width: frame.width * scale, height: frame.height * scale)
    }
}
