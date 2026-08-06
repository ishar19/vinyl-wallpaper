import AppKit
import CoreGraphics

/// Where the turntable (or deck) sits, and whether it appears at all. Independent of both
/// `Theme` and `Medium`: you can put a small deck in the corner of any background, or hide
/// it entirely and keep just the wallpaper and the lyric line.
enum ScenePlacement: String, CaseIterable {
    case full
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft
    case hidden

    var displayName: String {
        switch self {
        case .full: return "Centred, full size"
        case .bottomRight: return "Small — bottom right"
        case .bottomLeft: return "Small — bottom left"
        case .topRight: return "Small — top right"
        case .topLeft: return "Small — top left"
        case .hidden: return "Hidden"
        }
    }

    var isHidden: Bool { self == .hidden }

    /// Nil for full size; otherwise the corner the shrunken scene is pinned to.
    var corner: (right: Bool, top: Bool)? {
        switch self {
        case .bottomRight: return (true, false)
        case .bottomLeft: return (false, false)
        case .topRight: return (true, true)
        case .topLeft: return (false, true)
        case .full, .hidden: return nil
        }
    }

    /// How much of the full-size scene a corner placement keeps.
    var scale: CGFloat { corner == nil ? 1 : 0.38 }
}

/// The user's own image, used as the background by `Theme.custom`. Held as a decoded
/// CGImage and reloaded only when the chosen path changes.
final class CustomWallpaper {
    private var cachedPath: String?
    private var cached: CGImage?
    /// Mean luminance 0...1, so the lyric line can pick ink that will actually read.
    private(set) var isLight = false

    static var storedPath: String? {
        get { UserDefaults.standard.string(forKey: "customWallpaperPath") }
        set { UserDefaults.standard.set(newValue, forKey: "customWallpaperPath") }
    }

    func image() -> CGImage? {
        guard let path = Self.storedPath else { return nil }
        if path == cachedPath, let cached { return cached }
        guard FileManager.default.fileExists(atPath: path),
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            cachedPath = path
            cached = nil
            return nil
        }
        cachedPath = path
        cached = image
        isLight = Self.meanLuminance(image) > 0.55
        return image
    }

    /// Sampled from a thumbnail — an arbitrary photo can be any brightness, and white lyric
    /// type on a bright wallpaper is unreadable.
    private static func meanLuminance(_ image: CGImage) -> Double {
        let n = 24, bpr = n * 4
        var buf = [UInt8](repeating: 0, count: n * bpr)
        buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n,
                                      bitsPerComponent: 8, bytesPerRow: bpr,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var sum = 0.0
        for i in stride(from: 0, to: buf.count, by: 4) {
            sum += (0.28 * Double(buf[i]) + 0.62 * Double(buf[i + 1])
                    + 0.10 * Double(buf[i + 2])) / 255
        }
        return sum / Double(n * n)
    }

    /// Asks for an image file and remembers it. Returns true if the choice changed.
    @discardableResult
    static func choose() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose a wallpaper"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        storedPath = url.path
        return true
    }
}

/// Where the lyric line sits. `auto` keeps the behaviour tuned per scene — above the deck
/// when it's full size, an upper band when it's in a corner or hidden.
enum LyricPlacement: String, CaseIterable {
    case auto, top, centre, bottom

    var displayName: String {
        switch self {
        case .auto: return "Automatic"
        case .top: return "Top"
        case .centre: return "Centre"
        case .bottom: return "Bottom"
        }
    }
}

enum LyricSize: String, CaseIterable {
    case small, medium, large

    var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var scale: CGFloat {
        switch self {
        case .small: return 0.78
        case .medium: return 1.0
        case .large: return 1.32
        }
    }
}

/// Bridges the standard macOS font panel. The app is an accessory, so it has to become a
/// regular app for the panel to take focus, then drop back afterwards.
final class FontChooser: NSObject {
    static let shared = FontChooser()
    private var onPick: ((String?) -> Void)?

    static var storedName: String? {
        get { UserDefaults.standard.string(forKey: "lyricFontName") }
        set { UserDefaults.standard.set(newValue, forKey: "lyricFontName") }
    }

    func show(current: String?, onPick: @escaping (String?) -> Void) {
        self.onPick = onPick
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        let base = current.flatMap { NSFont(name: $0, size: 28) }
            ?? NSFont.systemFont(ofSize: 28)
        manager.setSelectedFont(base, isMultiple: false)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        manager.orderFrontFontPanel(nil)
    }

    @objc func changeFont(_ sender: Any?) {
        guard let manager = sender as? NSFontManager else { return }
        let picked = manager.convert(NSFont.systemFont(ofSize: 28))
        onPick?(picked.fontName)
    }
}
