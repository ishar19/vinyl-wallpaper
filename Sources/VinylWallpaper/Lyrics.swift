import Foundation
import QuartzCore

struct LyricLine {
    var time: Double        // seconds from the start of the track
    var text: String
}

struct Lyrics {
    var lines: [LyricLine]

    /// Index of the line that should be showing at `position`, or nil before the first.
    func index(at position: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        // Lines are sorted, so walk back from the first one that's still in the future.
        guard let next = lines.firstIndex(where: { $0.time > position }) else {
            return lines.count - 1
        }
        return next == 0 ? nil : next - 1
    }

    func line(_ index: Int?) -> String? {
        guard let index, lines.indices.contains(index) else { return nil }
        let text = lines[index].text
        return text.isEmpty ? nil : text
    }
}

/// Fetches time-synced lyrics from LRCLIB — a free, open, key-less lyrics database.
/// Results are cached on disk per track, so a replay or a pause never refetches.
final class LyricsProvider {
    /// Sentinel for "we asked and there aren't any", so we don't ask again.
    private static let noneMarker = "\u{0}none"

    private let cacheDir: URL
    private var memo: [String: Lyrics?] = [:]
    private var inFlight: Set<String> = []
    private let session: URLSession

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        cacheDir = support.appendingPathComponent("VinylWallpaper/Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.httpAdditionalHeaders = ["User-Agent": "VinylWallpaper/1.2 (macOS desktop app)"]
        session = URLSession(configuration: config)
    }

    /// Returns cached lyrics immediately if we have them. Otherwise kicks off a fetch
    /// and calls `completion` on the main queue when it lands.
    /// `.some(nil)` means "looked, none exist" — distinct from "not looked yet".
    func lyrics(for track: NowPlaying, completion: @escaping (Lyrics?) -> Void) -> Lyrics?? {
        let key = cacheKey(for: track)
        if let hit = memo[key] { return .some(hit) }

        if let cached = readCache(key) {
            memo[key] = cached
            return .some(cached)
        }

        guard !inFlight.contains(key) else { return nil }
        inFlight.insert(key)

        fetch(track) { [weak self] result in
            guard let self else { return }
            DispatchQueue.main.async {
                self.inFlight.remove(key)
                if self.memo.count >= 64 { self.memo.removeAll() }
                self.memo[key] = result
                self.writeCache(key, result)
                completion(result)
            }
        }
        return nil
    }

    private func cacheKey(for track: NowPlaying) -> String {
        track.trackID.replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
    }

    // MARK: Network

    private func fetch(_ track: NowPlaying, done: @escaping (Lyrics?) -> Void) {
        // Exact lookup first: when all four fields line up, LRCLIB returns the right
        // track outright and there's nothing to disambiguate.
        getExact(track) { [weak self] exact in
            if let exact { done(exact); return }
            self?.search(track, done: done)
        }
    }

    private func getExact(_ track: NowPlaying, done: @escaping (Lyrics?) -> Void) {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            .init(name: "track_name", value: track.title),
            .init(name: "artist_name", value: track.artist),
            .init(name: "album_name", value: track.album),
            .init(name: "duration", value: String(Int(track.duration.rounded()))),
        ]
        guard let url = components.url else { done(nil); return }

        session.dataTask(with: url) { data, _, _ in
            guard let data,
                  let record = try? JSONDecoder().decode(Record.self, from: data)
            else { done(nil); return }
            done(record.parsed())
        }.resume()
    }

    private func search(_ track: NowPlaying, done: @escaping (Lyrics?) -> Void) {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [
            .init(name: "track_name", value: track.title),
            .init(name: "artist_name", value: track.artist),
        ]
        guard let url = components.url else { done(nil); return }

        session.dataTask(with: url) { data, _, _ in
            guard let data,
                  let records = try? JSONDecoder().decode([Record].self, from: data)
            else { done(nil); return }

            // Different songs share titles, so trust duration over search rank: a
            // same-named track of a different length is a different song, and showing
            // its words would be worse than showing none.
            let candidates = records
                .filter { $0.syncedLyrics?.isEmpty == false }
                .map { (record: $0, drift: abs(($0.duration ?? 0) - track.duration)) }
                .filter { $0.drift <= 4 }
                .sorted { $0.drift < $1.drift }

            done(candidates.first?.record.parsed())
        }.resume()
    }

    private struct Record: Decodable {
        var trackName: String?
        var duration: Double?
        var instrumental: Bool?
        var syncedLyrics: String?

        func parsed() -> Lyrics? {
            if instrumental == true { return nil }
            guard let synced = syncedLyrics else { return nil }
            let lines = LyricsProvider.parseLRC(synced)
            return lines.isEmpty ? nil : Lyrics(lines: lines)
        }
    }

    // MARK: LRC parsing

    /// Parses `[mm:ss.xx] text`. Handles repeated stamps on one line (`[..][..] text`),
    /// skips `[ar:]`-style metadata, and applies an `[offset:]` tag when present.
    static func parseLRC(_ raw: String) -> [LyricLine] {
        var result: [LyricLine] = []
        var offset = 0.0

        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("[") else { continue }

            if let value = metadata(line, tag: "offset"), let ms = Double(value) {
                offset = ms / 1000
                continue
            }

            var stamps: [Double] = []
            var rest = Substring(line)
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let body = rest[rest.index(after: rest.startIndex)..<close]
                if let seconds = parseStamp(body) { stamps.append(seconds) }
                rest = rest[rest.index(after: close)...]
                if stamps.isEmpty { break }   // a metadata tag, not a timestamp
            }
            guard !stamps.isEmpty else { continue }

            let text = rest.trimmingCharacters(in: .whitespaces)
            for stamp in stamps {
                result.append(LyricLine(time: max(0, stamp + offset), text: text))
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    private static func parseStamp(_ body: Substring) -> Double? {
        let parts = body.split(separator: ":")
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1].replacingOccurrences(of: ",", with: "."))
        else { return nil }
        return minutes * 60 + seconds
    }

    private static func metadata(_ line: String, tag: String) -> String? {
        let prefix = "[\(tag):"
        guard line.hasPrefix(prefix), line.hasSuffix("]") else { return nil }
        return String(line.dropFirst(prefix.count).dropLast())
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Disk cache

    private func cacheURL(_ key: String) -> URL {
        cacheDir.appendingPathComponent(key + ".lrc")
    }

    private func readCache(_ key: String) -> Lyrics?? {
        guard let text = try? String(contentsOf: cacheURL(key), encoding: .utf8) else { return nil }
        if text == Self.noneMarker { return .some(nil) }
        let lines = Self.parseLRC(text)
        return .some(lines.isEmpty ? nil : Lyrics(lines: lines))
    }

    private func writeCache(_ key: String, _ lyrics: Lyrics?) {
        let body: String
        if let lyrics {
            body = lyrics.lines.map { line in
                let minutes = Int(line.time) / 60
                let seconds = line.time - Double(minutes * 60)
                return String(format: "[%02d:%05.2f] %@", minutes, seconds, line.text)
            }.joined(separator: "\n")
        } else {
            body = Self.noneMarker
        }
        try? body.write(to: cacheURL(key), atomically: true, encoding: .utf8)
    }
}

/// Tracks where we are in a song between Spotify polls. Polling every 2s is far too
/// coarse for lyrics, so we anchor to a reported position and run the clock locally,
/// re-anchoring on each poll to absorb drift and seeks.
struct PlaybackClock {
    private var anchorPosition: Double = 0
    private var anchorTime: CFTimeInterval = 0
    private var playing = false

    mutating func anchor(position: Double, playing: Bool) {
        anchorPosition = position
        anchorTime = CACurrentMediaTime()
        self.playing = playing
    }

    var position: Double {
        guard playing else { return anchorPosition }
        return anchorPosition + (CACurrentMediaTime() - anchorTime)
    }
}
