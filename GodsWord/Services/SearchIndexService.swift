// SearchIndexService.swift — builds and queries the search
// index (REQ-SE-6): a per-version SQLite database holding the
// version's full verse text in a plain table plus an FTS5
// trigram full-text table over it, kept in Application
// Support/SearchIndexes. Trigram indexing makes phrase
// (substring) search work in scripts without word boundaries
// (Chinese). Queries of three or more characters run on the
// FTS table; shorter ones — below the trigram floor — fall
// back to the BibleSearch scan over the stored verses. An
// index is valid only while its fingerprint matches the
// version's current data — a module re-download or a private
// version re-import changes the fingerprint and the next
// search asks to build again.

import Foundation
import SQLite3
import SwordReader

/// SQLITE_TRANSIENT for sqlite3_bind_text: SQLite copies the
/// string, so the Swift bridging buffer may go away.
private let sqliteTransient = unsafeBitCast(
    -1, to: sqlite3_destructor_type.self)

/// A short-lived SQLite connection for one index database.
/// Created, used and closed on a single task; not shared.
private final class SearchDatabase {
    private var db: OpaquePointer?

    init?(path: String, readOnly: Bool) {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
            | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK
        else { return nil }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    @discardableResult
    func exec(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    /// Prepare a statement; the caller finalizes it.
    func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK
        else { return nil }
        return stmt
    }

    func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    func bindInt(_ stmt: OpaquePointer?, _ index: Int32, _ value: Int) {
        sqlite3_bind_int(stmt, index, Int32(value))
    }

    func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: c)
    }

    func columnInt(_ stmt: OpaquePointer?, _ index: Int32) -> Int {
        Int(sqlite3_column_int(stmt, index))
    }

    /// Step a statement that yields rows; true while a row is
    /// available.
    func step(_ stmt: OpaquePointer?) -> Bool {
        sqlite3_step(stmt) == SQLITE_ROW
    }

    /// Step a statement that yields no rows; true on success.
    func run(_ stmt: OpaquePointer?) -> Bool {
        sqlite3_step(stmt) == SQLITE_DONE
    }

    func reset(_ stmt: OpaquePointer?) {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    func finalize(_ stmt: OpaquePointer?) {
        sqlite3_finalize(stmt)
    }
}

@MainActor
final class SearchIndexService {
    static let shared = SearchIndexService()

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
        return indexDir.appendingPathComponent(String(safe) + ".sqlite3")
    }

    /// The pre-FTS JSON index file (first search build); the
    /// FTS build removes it so the space is not held twice.
    private func legacyIndexURL(for version: BibleVersion) -> URL {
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

    /// Whether a stored index exists for the version and its
    /// fingerprint still matches (REQ-SE-6).
    func hasIndex(for version: BibleVersion) -> Bool {
        let url = indexURL(for: version)
        guard FileManager.default.fileExists(atPath: url.path),
              let db = SearchDatabase(path: url.path, readOnly: true),
              let stmt = db.prepare(
                "SELECT value FROM meta WHERE key = 'fingerprint'")
        else { return false }
        defer { db.finalize(stmt) }
        guard db.step(stmt) else { return false }
        return db.columnText(stmt, 0) == fingerprint(for: version)
    }

    /// Run a search against the version's index. Returns nil
    /// when the version has no valid index (the caller then
    /// asks to build, REQ-SE-6). Queries of three or more
    /// characters go to the FTS5 trigram table as a quoted
    /// phrase; shorter queries fall back to the BibleSearch
    /// scan over the stored verses (the trigram floor).
    func search(for version: BibleVersion, query: String,
                testament: Int? = nil, book: Int? = nil)
        -> [BibleSearch.Hit]?
    {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return [] }
        guard hasIndex(for: version),
              let db = SearchDatabase(path: indexURL(for: version).path,
                                      readOnly: true)
        else { return nil }
        if phrase.count >= 3 {
            return ftsHits(db, phrase: phrase, testament: testament, book: book)
        }
        let entries = storedEntries(db, testament: testament, book: book)
        return BibleSearch.search(entries: entries, query: phrase)
    }

    /// FTS5 trigram phrase search: the query as a double-quoted
    /// phrase (inner quotes doubled) matches the verses whose
    /// text contains it, in Bible order.
    private func ftsHits(_ db: SearchDatabase, phrase: String,
                         testament: Int?, book: Int?) -> [BibleSearch.Hit] {
        var sql = """
            SELECT v.overall, v.chapter, v.verse FROM verses v
            JOIN verses_fts f ON f.rowid = v.rowid
            WHERE verses_fts MATCH ?
            """
        if let book { sql += " AND v.overall = \(book)" }
        if let testament {
            sql += testament == 1 ? " AND v.overall < 39"
                : " AND v.overall >= 39"
        }
        sql += " ORDER BY v.overall, v.chapter, v.verse"
        guard let stmt = db.prepare(sql) else { return [] }
        defer { db.finalize(stmt) }
        let match = "\"" + phrase.replacingOccurrences(of: "\"", with: "\"\"")
            + "\""
        db.bindText(stmt, 1, match)
        var hits: [BibleSearch.Hit] = []
        while db.step(stmt) {
            hits.append(BibleSearch.Hit(
                overall: db.columnInt(stmt, 0),
                chapter: db.columnInt(stmt, 1),
                verse: db.columnInt(stmt, 2)))
        }
        return hits
    }

    /// The stored verses within the scope, in Bible order —
    /// the corpus the short-query fallback scans.
    private func storedEntries(_ db: SearchDatabase,
                               testament: Int?, book: Int?)
        -> [BibleSearch.Entry]
    {
        var sql = "SELECT overall, chapter, verse, text FROM verses"
        if let book { sql += " WHERE overall = \(book)" }
        else if let testament {
            sql += testament == 1 ? " WHERE overall < 39"
                : " WHERE overall >= 39"
        }
        sql += " ORDER BY overall, chapter, verse"
        guard let stmt = db.prepare(sql) else { return [] }
        defer { db.finalize(stmt) }
        var entries: [BibleSearch.Entry] = []
        while db.step(stmt) {
            entries.append(BibleSearch.Entry(
                overall: db.columnInt(stmt, 0),
                chapter: db.columnInt(stmt, 1),
                verse: db.columnInt(stmt, 2),
                text: db.columnText(stmt, 3) ?? ""))
        }
        return entries
    }

    /// Extract every verse of the version and write the index
    /// database under the current fingerprint. Returns false
    /// when the task was cancelled mid-build (nothing is
    /// stored then). `progress` reports chapters done of
    /// total, over the extraction; the database write follows.
    func buildIndex(for version: BibleVersion,
                    progress: @escaping (Double) -> Void) async -> Bool {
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
        guard totalChapters > 0 else { return false }
        var entries: [BibleSearch.Entry] = []
        var done = 0
        for item in plan {
            for chapter in 1 ... item.chapters {
                if Task.isCancelled { return false }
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
        if Task.isCancelled { return false }
        let print = fingerprint(for: version)
        let target = indexURL(for: version)
        let written = await Task.detached(priority: .userInitiated) {
            Self.writeDatabase(entries: entries, fingerprint: print,
                               to: target)
        }.value
        if written {
            try? FileManager.default.removeItem(
                at: legacyIndexURL(for: version))
        }
        return written
    }

    /// Write the index database to a temporary file and move
    /// it into place, so a failed or interrupted write never
    /// leaves a half-built index behind.
    private nonisolated static func writeDatabase(
        entries: [BibleSearch.Entry], fingerprint: String, to target: URL
    ) -> Bool {
        let temp = target.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: temp)
        guard writeRows(entries: entries, fingerprint: fingerprint,
                        path: temp.path)
        else {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: temp, to: target)
            return true
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
    }

    /// Fill a fresh database file with the schema, the
    /// fingerprint and every verse, then build the FTS index
    /// from the verses table. The connection closes when this
    /// returns, before the caller moves the file.
    private nonisolated static func writeRows(
        entries: [BibleSearch.Entry], fingerprint: String, path: String
    ) -> Bool {
        guard let db = SearchDatabase(path: path, readOnly: false)
        else { return false }
        var ok = db.exec("BEGIN")
        ok = ok && db.exec(
            "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)")
        ok = ok && db.exec("""
            CREATE TABLE verses (overall INTEGER, chapter INTEGER,
                                 verse INTEGER, text TEXT)
            """)
        ok = ok && db.exec("""
            CREATE VIRTUAL TABLE verses_fts USING fts5(
                text, content='verses', content_rowid='rowid',
                tokenize='trigram')
            """)
        if ok, let stmt = db.prepare(
            "INSERT INTO meta (key, value) VALUES ('fingerprint', ?)")
        {
            db.bindText(stmt, 1, fingerprint)
            ok = db.run(stmt)
            db.finalize(stmt)
        } else { ok = false }
        if ok, let stmt = db.prepare("""
            INSERT INTO verses (overall, chapter, verse, text)
            VALUES (?, ?, ?, ?)
            """)
        {
            for entry in entries {
                db.reset(stmt)
                db.bindInt(stmt, 1, entry.overall)
                db.bindInt(stmt, 2, entry.chapter)
                db.bindInt(stmt, 3, entry.verse)
                db.bindText(stmt, 4, entry.text)
                if !db.run(stmt) { ok = false; break }
            }
            db.finalize(stmt)
        } else { ok = false }
        ok = ok && db.exec(
            "INSERT INTO verses_fts(verses_fts) VALUES('rebuild')")
        ok = ok && db.exec("COMMIT")
        return ok
    }
}
