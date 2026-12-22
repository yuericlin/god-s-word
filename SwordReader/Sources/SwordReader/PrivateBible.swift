// PrivateBible.swift
// Reader for private/custom Bible versions stored as JSON.
// Modules live in Application Support/PrivateModules/<ModuleID>.json
// (downloaded from iCloud Drive god-s-word/private-repo/).
//
// JSON schema:
// {
//   "id": "MyVersion",
//   "name": "My Custom Bible",
//   "language": "en",
//   "books": [
//     { "name": "Genesis",
//       "chapters": [ ["v1 text", "v2 text"], ["ch2 v1"] ] }
//   ]
// }
//
// A verse string may open with a section heading ("subtitle")
// wrapped in pilcrows — "¶The Seventy Sent Out¶ After these
// things…" (a private-version convention). The heading is the verse's
// REQ-RS-5 heading: it renders above the verse and never appears
// inline in the verse text.

import Foundation

public struct PrivateBible: Codable, Sendable {
    public let id: String
    public let name: String
    public let language: String
    public let books: [PrivateBook]

    public struct PrivateBook: Codable, Sendable {
        public let name: String
        /// chapters[chapterIndex][verseIndex] = verse text (0-based).
        public let chapters: [[String]]
    }

    /// Verse text for 1-based book/chapter/verse. Nil if out of range.
    public func verse(book: Int, chapter: Int, verse: Int) -> String? {
        guard book >= 1, book <= books.count else { return nil }
        let b = books[book - 1]
        guard chapter >= 1, chapter <= b.chapters.count else { return nil }
        let c = b.chapters[chapter - 1]
        guard verse >= 1, verse <= c.count else { return nil }
        return c[verse - 1]
    }

    /// Splits a verse string into its section heading (if it opens
    /// with "¶…¶") and the remaining verse text. Strings without
    /// the marker pair return (nil, the string unchanged).
    public static func splitHeading(_ text: String) -> (heading: String?, text: String) {
        guard text.hasPrefix("¶"),
              let close = text.dropFirst().firstIndex(of: "¶")
        else { return (nil, text) }
        let heading = text[text.index(after: text.startIndex) ..< close]
            .trimmingCharacters(in: .whitespaces)
        let rest = text[text.index(after: close)...]
            .trimmingCharacters(in: .whitespaces)
        guard !heading.isEmpty, !rest.isEmpty else { return (nil, text) }
        return (heading, rest)
    }

    /// Splits a verse string into its section heading, its
    /// speaker label, and the remaining verse text (REQ-RS-5,
    /// REQ-RS-8). A verse string may open with up to two "¶…¶"
    /// segments: with two, the first is the section heading and
    /// the second the speaker label (in the Song, a title
    /// followed by the speaker's name; Psalm 119:1's stanza
    /// letter rides the same slot). With one, it is the
    /// heading — unless `singleSegmentIsLabel`, the caller's
    /// word that this book's lone segments are speaker labels
    /// (the Song, away from its first verse: a lone segment
    /// there names the speaker, while the book's opening verse
    /// carries its title). Strings without the marker pair
    /// return (nil, nil, the string unchanged).
    public static func splitPreamble(_ text: String,
                                     singleSegmentIsLabel: Bool)
        -> (heading: String?, label: String?, text: String)
    {
        var segments: [String] = []
        var rest = text
        while segments.count < 2, rest.hasPrefix("¶"),
              let close = rest.dropFirst().firstIndex(of: "¶") {
            let segment = rest[rest.index(after: rest.startIndex) ..< close]
                .trimmingCharacters(in: .whitespaces)
            let tail = rest[rest.index(after: close)...]
                .trimmingCharacters(in: .whitespaces)
            guard !segment.isEmpty, !tail.isEmpty else { break }
            segments.append(segment)
            rest = tail
        }
        guard !segments.isEmpty else { return (nil, nil, text) }
        if segments.count == 2 {
            return (segments[0], segments[1], rest)
        }
        if singleSegmentIsLabel {
            return (nil, segments[0], rest)
        }
        return (segments[0], nil, rest)
    }

    /// All verse texts for a chapter (1-based). Nil if out of range.
    public func chapter(book: Int, chapter: Int) -> [String]? {
        guard book >= 1, book <= books.count else { return nil }
        let b = books[book - 1]
        guard chapter >= 1, chapter <= b.chapters.count else { return nil }
        return b.chapters[chapter - 1]
    }

    public var bookCount: Int { books.count }
    public func chapterCount(book: Int) -> Int {
        guard book >= 1, book <= books.count else { return 0 }
        return books[book - 1].chapters.count
    }
}

/// Loads private Bible modules from local storage.
public enum PrivateBibleStore: Sendable {
    public static var baseDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                  in: .userDomainMask).first!
            .appendingPathComponent("PrivateModules", isDirectory: true)
    }

    /// All locally available private Bibles (from .json or .json.gz).
    public static func loadAll() -> [PrivateBible] {
        loadAll(in: baseDir)
    }

    /// Decoded Bibles per folder, keyed by a fingerprint of
    /// the folder's files (name, size, modification date):
    /// `loadAll` runs at launch and on every settings close,
    /// and decoding every private Bible each time is the
    /// expensive half. Any import/delete/replace changes the
    /// fingerprint, so the cache never serves a stale copy.
    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var cache:
        [String: (fingerprint: String, bibles: [PrivateBible])] = [:]

    /// All private Bibles in an arbitrary folder.
    public static func loadAll(in dir: URL) -> [PrivateBible] {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let files = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles) else { return [] }
        let fingerprint = files.map { url -> String in
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
            let mtime = (attrs?[.modificationDate] as? Date)?
                .timeIntervalSince1970 ?? -1
            return "\(url.lastPathComponent)|\(size)|\(mtime)"
        }.sorted().joined(separator: ";")
        cacheLock.lock()
        let hit = cache[dir.path]
        cacheLock.unlock()
        if let hit, hit.fingerprint == fingerprint {
            return hit.bibles
        }
        // Newest file first, and at most one Bible per id: if a folder ever
        // holds two copies of the same version (e.g. a `.json` re-import
        // next to an older `.json.gz`), the most recently modified one is
        // the one the app reads — never a stale shadow copy.
        let newestFirst = files.sorted { a, b in
            let da = (try? fm.attributesOfItem(atPath: a.path))?[.modificationDate] as? Date ?? .distantPast
            let db = (try? fm.attributesOfItem(atPath: b.path))?[.modificationDate] as? Date ?? .distantPast
            return da > db
        }
        var seen = Set<String>()
        var out: [PrivateBible] = []
        for url in newestFirst {
            if let bible = load(from: url), seen.insert(bible.id).inserted {
                out.append(bible)
            }
        }
        let sorted = out.sorted { $0.name < $1.name }
        cacheLock.lock()
        cache[dir.path] = (fingerprint, sorted)
        cacheLock.unlock()
        return sorted
    }

    public static func load(from url: URL) -> PrivateBible? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let json: Data
        if url.pathExtension == "gz" {
            guard let d = zlibDecompressed(data)
            else { return nil }
            json = d
        } else {
            json = data
        }
        return try? JSONDecoder().decode(PrivateBible.self, from: json)
    }

    /// Saves a private Bible locally (used after downloading from iCloud).
    public static func save(_ bible: PrivateBible, compressed: Bool = false) throws {
        try FileManager.default.createDirectory(at: baseDir,
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(bible)
        let url: URL
        let out: Data
        if compressed {
            url = baseDir.appendingPathComponent("\(bible.id).json.gz")
            guard let c = zlibCompressed(data)
            else { throw PrivateBibleError.compressionFailed }
            out = c
        } else {
            url = baseDir.appendingPathComponent("\(bible.id).json")
            out = data
        }
        try out.write(to: url, options: .atomic)
    }

    /// Saves a private Bible into a specific folder (a source's location).
    public static func save(_ bible: PrivateBible, into dir: URL) throws {
        try FileManager.default.createDirectory(at: dir,
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(bible)
        let url = dir.appendingPathComponent("\(bible.id).json")
        try data.write(to: url, options: .atomic)
    }

    /// zlib-decompresses `data`. NSData's compression API is absent
    /// from swift-corelibs-foundation, so on Linux the package's own
    /// `Inflate` does the work; Apple platforms keep NSData.
    static func zlibDecompressed(_ data: Data) -> Data? {
        #if os(Linux)
        return (try? Inflate.decompressZlib([UInt8](data))).map { Data($0) }
        #else
        return (try? (data as NSData).decompressed(using: .zlib)) as Data?
        #endif
    }

    /// zlib-compresses `data`. On Linux this writes a valid zlib
    /// stream of stored (uncompressed) deflate blocks: larger than a
    /// true deflate stream, but every zlib reader — NSData included —
    /// reads it back.
    static func zlibCompressed(_ data: Data) -> Data? {
        #if os(Linux)
        return Data(zlibStored([UInt8](data)))
        #else
        return (try? (data as NSData).compressed(using: .zlib)) as Data?
        #endif
    }

    /// A zlib stream (RFC 1950) wrapping `bytes` in stored deflate
    /// blocks (RFC 1951): header 0x78 0x01, then blocks of at most
    /// 65535 bytes, then the Adler-32 of the plain bytes.
    static func zlibStored(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var offset = 0
        repeat {
            let chunk = Swift.min(65535, bytes.count - offset)
            let isFinal = offset + chunk == bytes.count
            out.append(isFinal ? 0x01 : 0x00)
            out.append(UInt8(chunk & 0xFF))
            out.append(UInt8((chunk >> 8) & 0xFF))
            let nlen = ~UInt16(chunk)
            out.append(UInt8(nlen & 0xFF))
            out.append(UInt8((nlen >> 8) & 0xFF))
            out.append(contentsOf: bytes[offset ..< offset + chunk])
            offset += chunk
        } while offset < bytes.count
        let adler = Inflate.adler32(bytes)
        out.append(UInt8((adler >> 24) & 0xFF))
        out.append(UInt8((adler >> 16) & 0xFF))
        out.append(UInt8((adler >> 8) & 0xFF))
        out.append(UInt8(adler & 0xFF))
        return out
    }

    /// Manual-export step (REQ-BK-7): writes every private Bible in
    /// `sourceDir` — the newest copy per id, per `loadAll` — as a
    /// plain `.json` file in `destDir`, so the export carries the
    /// private versions alongside the module packages and each file
    /// stays pickable by the import picker. Returns the count.
    public static func exportCopies(from sourceDir: URL,
                                    to destDir: URL) throws -> Int {
        let bibles = loadAll(in: sourceDir)
        for bible in bibles {
            try save(bible, into: destDir)
        }
        return bibles.count
    }

    /// Manual-import step (REQ-BK-7): restores private Bibles from
    /// picked files into `dir`. A file that loads as a private Bible
    /// is saved unless a version with the same id is already in
    /// `dir`; files that do not load are ignored. Returns how many
    /// were restored and how many were skipped as already installed.
    public static func restoreCopies(from urls: [URL],
                                     into dir: URL) -> (restored: Int, skipped: Int) {
        var installed = Set(loadAll(in: dir).map { $0.id })
        var restored = 0
        var skipped = 0
        for url in urls {
            guard let bible = load(from: url) else { continue }
            if installed.contains(bible.id) {
                skipped += 1
                continue
            }
            do {
                try save(bible, into: dir)
                installed.insert(bible.id)
                restored += 1
            } catch {
                // A failed save counts as neither restored nor skipped.
            }
        }
        return (restored, skipped)
    }
}

public enum PrivateBibleError: Error {
    case compressionFailed
}
