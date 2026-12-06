// SearchIndexService.swift — builds and stores the search
// index (REQ-SE-6): the full verse text of one Bible version,
// extracted once and kept in Application Support/SearchIndexes.
// An index is valid only while its fingerprint matches the
// version's current data — a module re-download or a private
// version re-import changes the fingerprint and the next
// search asks to build again.

import Foundation
import SwordReader

@MainActor
final class SearchIndexService {
    static let shared = SearchIndexService()

    private struct StoredIndex: Codable {
        var fingerprint: String
        var entries: [BibleSearch.Entry]
    }

    private var cache: [String: StoredIndex] = [:]

    private var indexDir: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("SearchIndexes",
                                                    isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }

    private func indexURL(for version: BibleVersion) -> URL {
        let safe = version.id.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return indexDir.appendingPathComponent(String(safe) + ".json")
    }

    /// A signature of the version's current data. For a module:
    /// the total size and latest modification time of its
    /// files. For a private version: a hash of its in-memory
    /// text (counts plus an FNV-1a pass over every verse).
    func fingerprint(for version: BibleVersion) -> String {
        switch version {
        case .sword(let module):
            var total: Int64 = 0
            var latest = Date.distantPast
            if let walker = FileManager.default.enumerator(
                at: module.moduleDir, includingPropertiesForKeys: [.fileSizeKey,
                .contentModificationDateKey])
            {
                for case let url as URL in walker {
                    let values = try? url.resourceValues(
                        forKeys: [.fileSizeKey, .contentModificationDateKey])
                    total += Int64(values?.fileSize ?? 0)
                    if let date = values?.contentModificationDate, date > latest {
                        latest = date
                    }
                }
            }
            return "sword:\(module.id):\(total):\(Int(latest.timeIntervalSince1970))"
        case .private(let bible):
            var hash: UInt64 = 0xcbf29ce484222325
            func mix(_ s: String) {
                for byte in s.utf8 {
                    hash ^= UInt64(byte)
                    hash &*= 0x100000001b3
                }
            }
            var verses = 0
            for book in bible.books {
                mix(book.name)
                for chapter in book.chapters {
                    for text in chapter {
                        verses += 1
                        mix(text)
                    }
                }
            }
            return "private:\(bible.id):\(bible.books.count):\(verses):\(hash)"
        }
    }

    /// The stored index for the version when one exists and its
    /// fingerprint still matches; nil when the version has no
    /// usable index (the caller then asks to build, REQ-SE-6).
    func storedEntries(for version: BibleVersion) -> [BibleSearch.Entry]? {
        let print = fingerprint(for: version)
        let key = version.id + "|" + print
        if let cached = cache[key] { return cached.entries }
        guard let data = try? Data(contentsOf: indexURL(for: version)),
              let stored = try? JSONDecoder().decode(StoredIndex.self, from: data),
              stored.fingerprint == print
        else { return nil }
        cache[key] = stored
        return stored.entries
    }

    /// Extract every verse of the version into a corpus, store
    /// it under the current fingerprint, and return it. Returns
    /// nil when the task was cancelled mid-build (nothing is
    /// stored then). `progress` reports chapters done of total.
    func buildIndex(for version: BibleVersion,
                    progress: @escaping (Double) -> Void)
        async -> [BibleSearch.Entry]?
    {
        var plan: [(testament: Int, book: Int, overall: Int, chapters: Int)] = []
        var totalChapters = 0
        for overall in 0 ..< 66 {
            let testament = overall < 39 ? 1 : 2
            let book = overall < 39 ? overall + 1 : overall - 39 + 1
            let chapters = version.chapterCount(testament: testament, book: book)
            if chapters > 0 {
                plan.append((testament, book, overall, chapters))
                totalChapters += chapters
            }
        }
        guard totalChapters > 0 else { return nil }
        var entries: [BibleSearch.Entry] = []
        var done = 0
        for item in plan {
            for chapter in 1 ... item.chapters {
                if Task.isCancelled { return nil }
                let verses = (try? await version.loadChapter(
                    testament: item.testament, book: item.book,
                    chapter: chapter)) ?? []
                for verse in verses {
                    entries.append(BibleSearch.Entry(
                        overall: item.overall, chapter: chapter,
                        verse: verse.verse, text: verse.text))
                }
                done += 1
                progress(Double(done) / Double(totalChapters))
            }
        }
        if Task.isCancelled { return nil }
        let stored = StoredIndex(fingerprint: fingerprint(for: version),
                                 entries: entries)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: indexURL(for: version), options: .atomic)
        }
        cache[version.id + "|" + stored.fingerprint] = stored
        return entries
    }
}
