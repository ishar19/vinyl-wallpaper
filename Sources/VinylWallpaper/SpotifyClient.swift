import AppKit
import Foundation

struct NowPlaying: Equatable {
    var trackID: String
    var title: String
    var artist: String
    var album: String
    var artworkURL: String
    var isPlaying: Bool
    var position: Double   // seconds
    var duration: Double   // seconds

    /// 0...1 through the track, clamped.
    var progress: Double {
        guard duration > 1 else { return 0 }
        return min(max(position / duration, 0), 1)
    }
}

enum SpotifyState: Equatable {
    case notRunning
    case idle              // running but stopped / nothing loaded
    case track(NowPlaying)
}

/// Reads Spotify's state over AppleScript. Never launches Spotify: we check for a
/// live process first, because `tell application "Spotify"` would boot it.
final class SpotifyClient {
    private static let bundleID = "com.spotify.client"

    private let script: NSAppleScript? = NSAppleScript(source: """
    tell application id "com.spotify.client"
        if player state is stopped then return "idle"
        set t to current track
        return "ok" & tab & (id of t) & tab & (name of t) & tab & (artist of t) ¬
            & tab & (album of t) & tab & (artwork url of t) & tab ¬
            & (player state as text) & tab & (player position as text) & tab ¬
            & ((duration of t) as text)
    end tell
    """)

    /// Set once the user denies the Automation prompt, so we stop nagging.
    private(set) var permissionDenied = false

    var isSpotifyRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
    }

    func fetch() -> SpotifyState {
        guard isSpotifyRunning else { return .notRunning }
        guard let script else { return .idle }

        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)

        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0
            // -1743 = not authorized to send Apple events, -600 = app went away mid-call.
            if code == -1743 { permissionDenied = true }
            return .idle
        }

        let raw = result.stringValue ?? ""
        let parts = raw.components(separatedBy: "\t")
        guard parts.first == "ok", parts.count >= 9 else { return .idle }

        // Spotify hands back a 640px cover; that's the largest the CDN exposes.
        return .track(NowPlaying(
            trackID: parts[1],
            title: parts[2],
            artist: parts[3],
            album: parts[4],
            artworkURL: parts[5],
            isPlaying: parts[6].lowercased() == "playing",
            position: Double(parts[7]) ?? 0,
            duration: (Double(parts[8]) ?? 0) / 1000.0   // Spotify reports ms
        ))
    }

    /// Trips the Automation permission dialog on first launch.
    func requestPermission() {
        guard isSpotifyRunning else { return }
        _ = fetch()
    }
}

/// Tiny disk-backed cache so replaying an album doesn't re-download the cover.
final class ArtworkLoader {
    private let cacheDir: URL
    private var memo: [String: CGImage] = [:]

    /// Covers are small individually but the cache is append-only, so cap it.
    private static let cacheBudget = 24 * 1024 * 1024

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        cacheDir = support.appendingPathComponent("VinylWallpaper/Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        pruneCache()
    }

    /// Trims the oldest covers until the directory fits the budget.
    private func pruneCache() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDir, includingPropertiesForKeys: keys) else { return }

        let entries = files.compactMap { url -> (URL, Date, Int)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  let date = values.contentModificationDate,
                  let size = values.fileSize else { return nil }
            return (url, date, size)
        }
        var total = entries.reduce(0) { $0 + $1.2 }
        guard total > Self.cacheBudget else { return }

        for entry in entries.sorted(by: { $0.1 < $1.1 }) {
            guard total > Self.cacheBudget else { break }
            try? FileManager.default.removeItem(at: entry.0)
            total -= entry.2
        }
    }

    func load(_ urlString: String) -> CGImage? {
        if let hit = memo[urlString] { return hit }

        if urlString.hasPrefix("/") {   // local file, used by --preview
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: urlString)),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            memo[urlString] = image
            return image
        }

        let key = urlString.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let file = cacheDir.appendingPathComponent(key + ".img")

        var data = try? Data(contentsOf: file)
        if data == nil, let url = URL(string: urlString) {
            data = try? Data(contentsOf: url)
            if let data { try? data.write(to: file) }
        }
        guard let data,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }

        // Covers are ~1.6 MB decoded; don't accumulate a session's worth of them.
        if memo.count >= 8 { memo.removeAll() }
        memo[urlString] = image
        return image
    }
}
