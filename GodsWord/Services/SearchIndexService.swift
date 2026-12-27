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
//
// The index also carries a spellfix1 vocabulary table —
// the version's distinct words with their frequencies —
// built from the same verses. A search runs in tiers
// (REQ-SE-3): the exact phrase first, then fuzzy verses
// (every query word present somewhere in the verse as a
// partial match), where a query word the version does
// not contain is corrected against the vocabulary by
// spellfix1 (SQLite's public-domain extension, vendored
// under GodsWord/Vendor and registered on every
// connection below). Indexes written before the
// vocabulary table existed are treated as not built.
//
// The index also carries a words table — every
// (word, verse) pair NLTokenizer segments out of the
// verses in scripts without spaces (Han, kana, Thai) —
// which the fuzzy tier's candidate fetching reads
// alongside the trigram table and the two-character
// scan (REQ-SE-3). Indexes written before it existed
// are treated as not built, like the others.
//
// For a version that supports Strong's, the index also
// carries a strongs table — every (Strong's key, verse)
// pair from the version's word tokens — which the
// dictionary view's verse count reads (REQ-ST-9).
// Indexes written before it existed are likewise
// treated as not built.

import Foundation
import NaturalLanguage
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
        // spellfix1 is compiled into the app (Vendor/
        // spellfix.c, built with SQLITE_CORE); registering
        // it on the connection makes its vocabulary table
        // creatable and queryable.
        _ = sqlite3_spellfix_init(db, nil, nil)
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

    /// Cached private-version fingerprints by version id,
    /// each guarded by a cheap sample hash (book names,
    /// counts, first/last verse of every book) so a
    /// re-imported text misses the cache and re-hashes in
    /// full, while repeat searches skip the whole-Bible
    /// FNV pass (Dec 20, 2026 audit, finding 6).
    private var fingerprintCache: [String: (sample: UInt64,
                                            fingerprint: String)] = [:]
    /// Cached `hasIndex` verdicts keyed by fingerprint +
    /// index-file stamp, so repeat checks skip the SQLite
    /// probes. A rebuilt/replaced index changes the stamp.
    private var hasIndexCache: [String: Bool] = [:]

    /// Drop cached fingerprint/validity for a version
    /// (install/import/delete paths may call this; the
    /// sample guard and index stamp also catch changes).
    func invalidateIndexCache(for version: BibleVersion) {
        invalidateIndexCache(id: version.id)
    }

    /// Same, by module/version id, for install/delete
    /// paths that hold only the id (commentaries,
    /// dictionaries, lexicons share the module store).
    func invalidateIndexCache(id: String) {
        fingerprintCache[id] = nil
        hasIndexCache = hasIndexCache.filter {
            !$0.key.hasPrefix(id + "|")
        }
    }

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
            // The extraction version rides along: when verse-text
            // extraction changes (headings recognized more
            // broadly, REQ-RS-5, Dec 27, 2026), indexes built
            // from the old extraction rebuild instead of serving
            // heading text as verse text. Bump on any extraction
            // change. Private versions extract by the ¶ rule,
            // unchanged, so their fingerprint carries none.
            return "sword:\(module.id):\(total):\(Int(latest.timeIntervalSince1970)):x2"
        case .private(let bible):
            // Cheap sample first: unchanged sample means
            // the cached full fingerprint still stands.
            var sample: UInt64 = 0xcbf29ce484222325
            func mixSample(_ text: String) {
                for byte in text.utf8 {
                    sample ^= UInt64(byte)
                    sample &*= 0x100000001b3
                }
            }
            for book in bible.books {
                mixSample(book.name)
                mixSample("\(book.chapters.count)")
                if let first = book.chapters.first?.first {
                    mixSample(first)
                }
                if let last = book.chapters.last?.last {
                    mixSample(last)
                }
            }
            if let cached = fingerprintCache[bible.id],
               cached.sample == sample {
                return cached.fingerprint
            }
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
            let fingerprint = "private:\(bible.id):\(bible.books.count)"
                + ":\(verses):\(hash)"
            fingerprintCache[bible.id] = (sample, fingerprint)
            return fingerprint
        }
    }

    /// Whether a stored index exists for the version and its
    /// fingerprint still matches (REQ-SE-6).
    func hasIndex(for version: BibleVersion) -> Bool {
        let url = indexURL(for: version)
        let print = fingerprint(for: version)
        var stamp = "missing"
        if let attrs = try? FileManager.default.attributesOfItem(
            atPath: url.path) {
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attrs[.modificationDate] as? Date)?
                .timeIntervalSince1970 ?? 0
            stamp = "\(size)-\(Int(modified))"
        }
        let cacheKey = "\(version.id)|\(print)|\(stamp)"
        if let cached = hasIndexCache[cacheKey] { return cached }
        let valid = hasIndexUncached(url: url, fingerprint: print)
        hasIndexCache[cacheKey] = valid
        return valid
    }

    private func hasIndexUncached(url: URL, fingerprint print: String)
        -> Bool
    {
        guard FileManager.default.fileExists(atPath: url.path),
              let db = SearchDatabase(path: url.path, readOnly: true),
              let stmt = db.prepare(
                "SELECT value FROM meta WHERE key = 'fingerprint'")
        else { return false }
        defer { db.finalize(stmt) }
        guard db.step(stmt),
              db.columnText(stmt, 0) == print,
              let vocab = db.prepare(
                "SELECT name FROM sqlite_master WHERE name = 'vocab'")
        else { return false }
        defer { db.finalize(vocab) }
        guard db.step(vocab),
              let strongs = db.prepare(
                "SELECT name FROM sqlite_master WHERE name = 'strongs'")
        else { return false }
        defer { db.finalize(strongs) }
        guard db.step(strongs),
              let words = db.prepare(
                "SELECT name FROM sqlite_master WHERE name = 'words'")
        else { return false }
        defer { db.finalize(words) }
        return db.step(words)
    }

    /// The verses of the version whose Strong's tokens
    /// carry `key`, in Bible order (REQ-ST-9) — the
    /// dictionary view's footnote count is the array's
    /// count, and its hits page lists the array. Nil
    /// when the version has no valid index. Keys are the
    /// tokens' normalized form ("H7225", "G26"); the
    /// lookup uppercases, as the dictionary view's keys
    /// arrive in that form already.
    func strongsVerses(for version: BibleVersion, key: String)
        -> [BibleSearch.Hit]?
    {
        guard hasIndex(for: version),
              let db = SearchDatabase(
                path: indexURL(for: version).path, readOnly: true),
              let stmt = db.prepare("""
                SELECT overall, chapter, verse FROM strongs
                WHERE key = ? ORDER BY overall, chapter, verse
                """)
        else { return nil }
        defer { db.finalize(stmt) }
        db.bindText(stmt, 1, key.uppercased())
        var hits: [BibleSearch.Hit] = []
        while db.step(stmt) {
            hits.append(BibleSearch.Hit(
                overall: db.columnInt(stmt, 0),
                chapter: db.columnInt(stmt, 1),
                verse: db.columnInt(stmt, 2)))
        }
        return hits
    }

    /// The outcome of one search (REQ-SE-3): the exact
    /// phrase matches in Bible order, the fuzzy matches
    /// with their likeness scores in score order, and the
    /// spelling corrections the fuzzy tier applied (query
    /// word → vocabulary word).
    struct SearchOutcome {
        var exact: [BibleSearch.Hit]
        var fuzzy: [BibleSearch.ScoredHit]
        var corrections: [String: String]
    }

    /// How many fuzzy candidate verses one search fetches
    /// for scoring — far beyond anything the sections can
    /// show, so the cap is a performance guard, not a
    /// results limit.
    private static let candidateLimit = 1000

    /// Run a search against the version's index. Returns
    /// nil when the version has no valid index (the caller
    /// then asks to build, REQ-SE-6). Exact matches:
    /// queries of three or more characters go to the FTS5
    /// trigram table as a quoted phrase; shorter queries
    /// fall back to the BibleSearch scan over the stored
    /// verses (the trigram floor). Fuzzy matches are
    /// computed alongside whenever the query has words the
    /// fuzzy tier can work with (see `fuzzyHits`).
    func searchAll(for version: BibleVersion, query: String,
                   testament: Int? = nil, book: Int? = nil,
                   scriptNormalized: Bool = false)
        -> SearchOutcome?
    {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A traditional query against a simplified version
        // (or the reverse) matches nothing (Dec 20, 2026:
        // 虛浮 in ChiUns). Search the script-converted
        // variants too and merge.
        if !scriptNormalized {
            let variants = Self.scriptVariants(of: phrase)
            if variants.count > 1 {
                var exact: [BibleSearch.Hit] = []
                var fuzzy: [BibleSearch.ScoredHit] = []
                var corrections: [String: String] = [:]
                for variant in variants {
                    guard let outcome = searchAll(
                        for: version, query: variant,
                        testament: testament, book: book,
                        scriptNormalized: true) else { return nil }
                    exact += outcome.exact
                    fuzzy += outcome.fuzzy
                    corrections.merge(outcome.corrections) { a, _ in a }
                }
                func key(_ hit: BibleSearch.Hit) -> String {
                    "\(hit.overall):\(hit.chapter):\(hit.verse)"
                }
                func dedup(_ hits: [BibleSearch.Hit]) -> [BibleSearch.Hit] {
                    var seen = Set<String>()
                    return hits.filter { seen.insert(key($0)).inserted }
                }
                func dedupScored(_ hits: [BibleSearch.ScoredHit])
                    -> [BibleSearch.ScoredHit]
                {
                    var seen = Set<String>()
                    return hits.filter { seen.insert(key($0.hit)).inserted }
                }
                let exactDedup = dedup(exact)
                let exactIDs = Set(exactDedup.map(key))
                return SearchOutcome(
                    exact: exactDedup,
                    fuzzy: dedupScored(fuzzy).filter { !exactIDs.contains(key($0.hit)) },
                    corrections: corrections)
            }
        }
        guard !phrase.isEmpty else {
            return SearchOutcome(exact: [], fuzzy: [], corrections: [:])
        }
        guard hasIndex(for: version),
              let db = SearchDatabase(path: indexURL(for: version).path,
                                      readOnly: true)
        else { return nil }
        let exact: [BibleSearch.Hit]
        if phrase.count >= 3 {
            exact = ftsHits(db, phrase: phrase,
                            testament: testament, book: book)
        } else {
            let entries = storedEntries(db, testament: testament, book: book)
            exact = BibleSearch.search(entries: entries, query: phrase)
        }
        let fuzzy = fuzzyHits(db, phrase: phrase, testament: testament,
                              book: book, exact: exact)
        return SearchOutcome(exact: exact, fuzzy: fuzzy.hits,
                             corrections: fuzzy.corrections)
    }

    /// The fuzzy tier (REQ-SE-3): verses where every query
    /// element matches somewhere in the verse — a word as
    /// a partial (substring) match, a character run by
    /// Gestalt likeness, a segmented run by the higher of
    /// that and its words' average likeness — scored by
    /// `FuzzyMatch`. Candidate generation is an FTS query
    /// — the query's words of three or more characters as
    /// quoted (substring) phrases, ANDed, and each
    /// character run of three or more characters as an OR
    /// of its three-character windows — plus, for
    /// character runs, a bounded scan by the run's
    /// two-character substrings: a verse sharing no
    /// three-character window with a short run (one
    /// inserted or substituted middle character breaks
    /// every window) is still fetched by a shared
    /// two-character substring — and by the index's
    /// word postings, the verses NLTokenizer segmented
    /// the query's words out of at build time. The union
    /// is ordered by matched words, then matched
    /// substrings, and scoring runs over at
    /// most `candidateLimit` verses. A driving word the
    /// version does not contain at all is corrected
    /// against the spellfix vocabulary first; a word with
    /// no correction at likeness 0.75 or better ends the
    /// tier (the word genuinely is not in this version).
    /// Verses already in the exact results are not
    /// repeated, and only scores at or above
    /// `FuzzyMatch.floor` are kept.
    private func fuzzyHits(
        _ db: SearchDatabase, phrase: String, testament: Int?,
        book: Int?, exact: [BibleSearch.Hit]
    ) -> (hits: [BibleSearch.ScoredHit], corrections: [String: String]) {
        let elements = segmentedElements(
            FuzzyMatch.elements(in: phrase))
        var drivingWords: [String] = []
        var drivingRuns: [String] = []
        var segmentedWords: [String] = []
        var segmentedPieces: [String] = []
        for element in elements {
            switch element {
            case .word(let word) where word.count >= 3:
                if !drivingWords.contains(word) {
                    drivingWords.append(word)
                }
            case .charRun(let run):
                if run.count >= 3, !drivingRuns.contains(run) {
                    drivingRuns.append(run)
                }
            case .segmentedRun(let run, let words):
                if run.count >= 3, !drivingRuns.contains(run) {
                    drivingRuns.append(run)
                }
                // Fetching by word postings uses words of
                // two or more characters; single characters
                // still count in the score itself, and in
                // the BM25 correction's statistics.
                for word in words {
                    if !segmentedPieces.contains(word) {
                        segmentedPieces.append(word)
                    }
                    if word.count >= 2,
                       !segmentedWords.contains(word) {
                        segmentedWords.append(word)
                    }
                }
            default: break
            }
        }
        guard !drivingWords.isEmpty || !drivingRuns.isEmpty
        else { return ([], [:]) }

        // Which driving words appear anywhere in the
        // version (as a substring)? The absent ones are
        // the correction candidates.
        var absent: [String] = []
        for word in drivingWords where !ftsContains(db, word: word) {
            absent.append(word)
        }
        // A lone present word is exactly what the exact
        // tier already found; the tier adds something only
        // for several driving elements, for a character
        // run (whose scattered matches the exact tier
        // cannot see), or for a corrected word.
        guard drivingWords.count + drivingRuns.count >= 2
            || !absent.isEmpty || !drivingRuns.isEmpty
        else { return ([], [:]) }
        var corrections: [String: (word: String, likeness: Double)] = [:]
        for word in absent {
            guard let fix = correction(db, for: word)
            else { return ([], [:]) }
            corrections[word] = fix
        }

        // The candidate pool, deduplicated by verse: the
        // FTS query's verses, plus the two-character
        // substring scan's when a character run drives.
        var pool: [String: (hit: BibleSearch.Hit, text: String)] = [:]
        func collect(_ stmt: OpaquePointer?) {
            while db.step(stmt) {
                let hit = BibleSearch.Hit(
                    overall: db.columnInt(stmt, 0),
                    chapter: db.columnInt(stmt, 1),
                    verse: db.columnInt(stmt, 2))
                guard let text = db.columnText(stmt, 3) else { continue }
                pool["\(hit.overall):\(hit.chapter):\(hit.verse)"]
                    = (hit, text)
            }
        }

        var sql = """
            SELECT v.overall, v.chapter, v.verse, v.text FROM verses v
            JOIN verses_fts f ON f.rowid = v.rowid
            WHERE verses_fts MATCH ?
            """
        if let book { sql += " AND v.overall = \(book)" }
        if let testament {
            sql += testament == 1 ? " AND v.overall < 39"
                : " AND v.overall >= 39"
        }
        sql += " ORDER BY v.overall, v.chapter, v.verse"
            + " LIMIT \(Self.candidateLimit)"
        guard let stmt = db.prepare(sql) else { return ([], [:]) }
        var terms = drivingWords.map {
            quoted(corrections[$0]?.word ?? $0)
        }
        for run in drivingRuns {
            let characters = Array(run)
            var windows: [String] = []
            for index in 0 ... characters.count - 3 {
                windows.append(quoted(
                    String(characters[index ... index + 2])))
            }
            terms.append("(" + windows.joined(separator: " OR ") + ")")
        }
        db.bindText(stmt, 1, terms.joined(separator: " AND "))
        collect(stmt)
        db.finalize(stmt)

        // The two-character substring scan: every
        // two-character window of the driving runs, ORed,
        // ordered by how many of them the verse contains
        // so common substrings cannot flood the cap with
        // verses matching only one.
        var bigrams: [String] = []
        for run in drivingRuns {
            let characters = Array(run)
            for index in 0 ... characters.count - 2 {
                let bigram = String(characters[index ... index + 1])
                if !bigrams.contains(bigram) {
                    bigrams.append(bigram)
                }
            }
        }
        if !bigrams.isEmpty {
            let like = bigrams.map { _ in "text LIKE ?" }
            var scanSQL = "SELECT overall, chapter, verse, text"
                + " FROM verses WHERE ("
                + like.joined(separator: " OR ") + ")"
            if let book { scanSQL += " AND overall = \(book)" }
            if let testament {
                scanSQL += testament == 1 ? " AND overall < 39"
                    : " AND overall >= 39"
            }
            scanSQL += " ORDER BY "
                + bigrams.map { _ in "(text LIKE ?)" }
                    .joined(separator: " + ")
                + " DESC, overall, chapter, verse"
                + " LIMIT \(Self.candidateLimit)"
            if let scan = db.prepare(scanSQL) {
                for (offset, bigram) in (bigrams + bigrams).enumerated() {
                    db.bindText(scan, Int32(offset + 1), "%\(bigram)%")
                }
                collect(scan)
                db.finalize(scan)
            }
        }

        // The word postings: verses the index segmented
        // the query's words out of. A stricter fetch than
        // the substring scan for longer words; the scan
        // stays in the union for verses whose build-time
        // cuts disagree with the query's.
        if !segmentedWords.isEmpty {
            let placeholders = segmentedWords.map { _ in "?" }
                .joined(separator: ", ")
            var wordSQL = "SELECT v.overall, v.chapter, v.verse, v.text"
                + " FROM words w JOIN verses v"
                + " ON v.overall = w.overall"
                + " AND v.chapter = w.chapter AND v.verse = w.verse"
                + " WHERE w.word IN (" + placeholders + ")"
            if let book { wordSQL += " AND v.overall = \(book)" }
            if let testament {
                wordSQL += testament == 1 ? " AND v.overall < 39"
                    : " AND v.overall >= 39"
            }
            wordSQL += " LIMIT \(Self.candidateLimit)"
            if let stmt = db.prepare(wordSQL) {
                for (offset, word) in segmentedWords.enumerated() {
                    db.bindText(stmt, Int32(offset + 1), word)
                }
                collect(stmt)
                db.finalize(stmt)
            }
        }

        // Order the pool for the cap: by matched segmented
        // words, then matched two-character substrings,
        // when a run drives; else Bible order.
        var candidates = Array(pool.values)
        if bigrams.isEmpty {
            candidates.sort {
                ($0.hit.overall, $0.hit.chapter, $0.hit.verse)
                    < ($1.hit.overall, $1.hit.chapter, $1.hit.verse)
            }
        } else {
            let matched = candidates.map { candidate in
                (segmentedWords.filter {
                    candidate.text.contains($0)
                }.count,
                 bigrams.filter {
                    candidate.text.contains($0)
                }.count)
            }
            candidates = zip(matched, candidates)
                .sorted {
                    if $0.0.0 != $1.0.0 { return $0.0.0 > $1.0.0 }
                    if $0.0.1 != $1.0.1 { return $0.0.1 > $1.0.1 }
                    return ($0.1.hit.overall, $0.1.hit.chapter,
                            $0.1.hit.verse)
                        < ($1.1.hit.overall, $1.1.hit.chapter,
                           $1.1.hit.verse)
                }
                .map { $0.1 }
        }
        candidates = Array(candidates.prefix(Self.candidateLimit))

        // The BM25 second-order correction's statistics
        // (REQ-SE-3): each segmented piece's inverse
        // document frequency — words of two or more
        // characters from the words table's posting
        // counts, single characters (which carry no
        // postings) from a substring count over the
        // verses, the same kind of scan the
        // two-character fetch already runs — and the
        // version's average verse length. Nothing is
        // dropped: 律法下做律法 ranked Rom 2:12 over
        // 1 Cor 9:20 while only 律法 weighed in; with
        // 下 and 做 counted, 9:20 leads.
        var wordIDFs: [(word: String, idf: Double)] = []
        var averageVerseLength = 0.0
        if !segmentedPieces.isEmpty {
            var verseCount = 0
            if let stmt = db.prepare("""
                SELECT COUNT(*),
                    COALESCE(SUM(LENGTH(text)), 0) FROM verses
                """) {
                if db.step(stmt) {
                    verseCount = db.columnInt(stmt, 0)
                    if verseCount > 0 {
                        averageVerseLength =
                            Double(db.columnInt(stmt, 1))
                            / Double(verseCount)
                    }
                }
                db.finalize(stmt)
            }
            var frequencies: [String: Int] = [:]
            if verseCount > 0, !segmentedWords.isEmpty {
                let placeholders = segmentedWords.map { _ in "?" }
                    .joined(separator: ", ")
                if let stmt = db.prepare(
                    "SELECT word, COUNT(*) FROM words"
                    + " WHERE word IN (" + placeholders + ")"
                    + " GROUP BY word") {
                    for (offset, word)
                        in segmentedWords.enumerated() {
                        db.bindText(stmt, Int32(offset + 1), word)
                    }
                    while db.step(stmt) {
                        if let word = db.columnText(stmt, 0) {
                            frequencies[word] =
                                db.columnInt(stmt, 1)
                        }
                    }
                    db.finalize(stmt)
                }
            }
            if verseCount > 0 {
                for piece in segmentedPieces
                where piece.count == 1 {
                    if let stmt = db.prepare("""
                        SELECT COUNT(*) FROM verses
                        WHERE text LIKE ?
                        """) {
                        db.bindText(stmt, 1, "%\(piece)%")
                        if db.step(stmt) {
                            frequencies[piece] =
                                db.columnInt(stmt, 0)
                        }
                        db.finalize(stmt)
                    }
                }
                let total = Double(verseCount)
                wordIDFs = segmentedPieces.map { piece in
                    let frequency =
                        Double(frequencies[piece] ?? 0)
                    return (piece, log(1 + (total - frequency + 0.5)
                                       / (frequency + 0.5)))
                }
            }
        }

        let exactKeys = Set(exact.map {
            "\($0.overall):\($0.chapter):\($0.verse)"
        })
        var scored: [BibleSearch.ScoredHit] = []
        for candidate in candidates {
            let hit = candidate.hit
            if exactKeys.contains(
                "\(hit.overall):\(hit.chapter):\(hit.verse)") { continue }
            guard var score = FuzzyMatch.score(
                    elements: elements, verseText: candidate.text,
                    corrections: corrections)
            else { continue }
            if !wordIDFs.isEmpty {
                let terms = wordIDFs.map { entry in
                    (idf: entry.idf,
                     frequency: Self.occurrences(
                        of: entry.word, in: candidate.text))
                }
                score = FuzzyMatch.correctedScore(
                    score,
                    normalizedBM25: FuzzyMatch.normalizedBM25(
                        terms: terms,
                        verseLength: candidate.text.count,
                        averageVerseLength: averageVerseLength))
            }
            guard score >= FuzzyMatch.floor - 1e-9 else { continue }
            scored.append(BibleSearch.ScoredHit(hit: hit, score: score))
        }
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.hit.overall != $1.hit.overall {
                return $0.hit.overall < $1.hit.overall
            }
            if $0.hit.chapter != $1.hit.chapter {
                return $0.hit.chapter < $1.hit.chapter
            }
            return $0.hit.verse < $1.hit.verse
        }
        return (scored, corrections.mapValues { $0.word })
    }

    /// Character runs the system's segmenter can cut into
    /// words become segmented runs (REQ-SE-3); the rest
    /// stay plain character runs.
    private func segmentedElements(
        _ elements: [FuzzyMatch.FuzzyElement]
    ) -> [FuzzyMatch.FuzzyElement] {
        elements.map { element in
            guard case .charRun(let run) = element,
                  let words = Self.segmentedWords(in: run),
                  !words.isEmpty
            else { return element }
            return .segmentedRun(run: run, words: words)
        }
    }

    /// Non-overlapping occurrences of a word in a
    /// verse's text, for the BM25 term frequency.
    private nonisolated static func occurrences(
        of word: String, in text: String
    ) -> Int {
        var count = 0
        var start = text.startIndex
        while let range = text.range(
            of: word, range: start ..< text.endIndex) {
            count += 1
            start = range.upperBound
        }
        return count
    }

    /// The words of a text in a script without spaces —
    /// Han, kana, Thai — by the system's NLTokenizer,
    /// keeping every word, single-character particles
    /// included: nothing is dropped, so every character
    /// of the query counts in the segmented score (a
    /// dropped 领 once left 恩慈领悔改 scoring on 悔改
    /// alone, 100% for every verse containing it). Nil
    /// for scripts the segmenter is not asked about.
    /// Used on the query's character runs and, at index
    /// build, on every verse (postings keep only words
    /// of two or more characters).
    private nonisolated static func segmentedWords(
        in run: String
    ) -> [String]? {
        let language: NLLanguage
        if run.unicodeScalars.contains(where: {
            (0x3040...0x30FF).contains($0.value)
        }) {
            language = .japanese
        } else if run.unicodeScalars.contains(where: {
            (0x4E00...0x9FFF).contains($0.value)
                || (0x3400...0x4DBF).contains($0.value)
        }) {
            language = .simplifiedChinese
        } else if run.unicodeScalars.contains(where: {
            (0x0E00...0x0E7F).contains($0.value)
        }) {
            language = .thai
        } else {
            return nil
        }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(language)
        tokenizer.string = run
        var words: [String] = []
        tokenizer.enumerateTokens(
            in: run.startIndex ..< run.endIndex
        ) { range, _ in
            let word = String(run[range])
            if word.allSatisfy({ $0.isLetter }) {
                words.append(word)
            }
            return true
        }
        return words
    }

    /// A string as an FTS5 quoted phrase (inner quotes
    /// doubled).
    private func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Whether any verse in the version contains the word
    /// as a substring (one FTS probe).
    private func ftsContains(_ db: SearchDatabase, word: String) -> Bool {
        guard let stmt = db.prepare("""
            SELECT rowid FROM verses_fts
            WHERE verses_fts MATCH ? LIMIT 1
            """) else { return false }
        defer { db.finalize(stmt) }
        db.bindText(stmt, 1, quoted(word))
        return db.step(stmt)
    }

    /// The spellfix vocabulary's closest word to a query
    /// word the version does not contain, with its
    /// likeness, or nil when even the closest word is
    /// below 0.75. spellfix's distance is a weighted edit
    /// cost (a plain edit is 100, common typo patterns
    /// cost less), so likeness = 1 − distance/(100 × the
    /// longer length) is an approximation — deliberately
    /// so; the verse score's own floor is the final gate.
    private func correction(
        _ db: SearchDatabase, for word: String
    ) -> (word: String, likeness: Double)? {
        // spellfix's letter costs cover the Latin,
        // Greek and Cyrillic scripts; for any other
        // script it calls unrelated words identical, so
        // only words built from those letters are
        // corrected. The gate is on either side: an
        // index built before this rule still holds such
        // words in its vocabulary.
        guard FuzzyMatch.correctionEligible(word) else { return nil }
        guard let stmt = db.prepare("""
            SELECT word, distance FROM vocab
            WHERE word MATCH ? LIMIT 1
            """) else { return nil }
        defer { db.finalize(stmt) }
        db.bindText(stmt, 1, word)
        guard db.step(stmt), let candidate = db.columnText(stmt, 0),
              FuzzyMatch.correctionEligible(candidate)
        else { return nil }
        let distance = db.columnInt(stmt, 1)
        let likeness = 1.0 - Double(distance)
            / (100.0 * Double(max(word.count, candidate.count)))
        guard likeness >= 0.75 else { return nil }
        return (candidate, likeness)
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
        var strongs: [(key: String, overall: Int, chapter: Int,
                        verse: Int)] = []
        var strongsSeen: Set<String> = []
        let wantsStrongs = version.supportsStrongs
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
                if wantsStrongs {
                    // One row per (key, verse): a verse
                    // counts once however often the word
                    // occurs in it (REQ-ST-9).
                    let tokenChapter = await version.loadPlainTokens(
                        testament: item.testament, book: item.book,
                        chapter: chapter)
                    for entry in tokenChapter {
                        for token in entry.tokens {
                            for key in token.strongs {
                                let id = "\(key)|\(item.overall)"
                                    + "|\(chapter)|\(entry.verse)"
                                if strongsSeen.insert(id).inserted {
                                    strongs.append((key, item.overall,
                                                    chapter, entry.verse))
                                }
                            }
                        }
                    }
                }
                done += 1
                progress(Double(done) / Double(totalChapters))
            }
        }
        if Task.isCancelled { return false }
        let print = fingerprint(for: version)
        let target = indexURL(for: version)
        let written = await Task.detached(priority: .userInitiated) {
            Self.writeDatabase(entries: entries, strongs: strongs,
                               fingerprint: print, to: target)
        }.value
        if written {
            try? FileManager.default.removeItem(
                at: legacyIndexURL(for: version))
            hasIndexCache = hasIndexCache.filter {
                !$0.key.hasPrefix(version.id + "|")
            }
            _ = hasIndex(for: version)
        }
        return written
    }

    /// Write the index database to a temporary file and move
    /// it into place, so a failed or interrupted write never
    /// leaves a half-built index behind.
    private nonisolated static func writeDatabase(
        entries: [BibleSearch.Entry],
        strongs: [(key: String, overall: Int, chapter: Int, verse: Int)],
        fingerprint: String, to target: URL
    ) -> Bool {
        let temp = target.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: temp)
        guard writeRows(entries: entries, strongs: strongs,
                        fingerprint: fingerprint, path: temp.path)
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
        entries: [BibleSearch.Entry],
        strongs: [(key: String, overall: Int, chapter: Int, verse: Int)],
        fingerprint: String, path: String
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
        ok = ok && db.exec("""
            CREATE TABLE strongs (key TEXT, overall INTEGER,
                                  chapter INTEGER, verse INTEGER)
            """)
        ok = ok && db.exec(
            "CREATE INDEX strongs_key ON strongs (key)")
        if ok, let stmt = db.prepare("""
            INSERT INTO strongs (key, overall, chapter, verse)
            VALUES (?, ?, ?, ?)
            """)
        {
            for row in strongs {
                db.reset(stmt)
                db.bindText(stmt, 1, row.key)
                db.bindInt(stmt, 2, row.overall)
                db.bindInt(stmt, 3, row.chapter)
                db.bindInt(stmt, 4, row.verse)
                if !db.run(stmt) { ok = false; break }
            }
            db.finalize(stmt)
        } else { ok = false }
        ok = ok && db.exec("""
            CREATE TABLE words (word TEXT, overall INTEGER,
                                chapter INTEGER, verse INTEGER)
            """)
        ok = ok && db.exec(
            "CREATE INDEX words_word ON words (word)")
        if ok, let stmt = db.prepare("""
            INSERT INTO words (word, overall, chapter, verse)
            VALUES (?, ?, ?, ?)
            """)
        {
            // One row per (word, verse): the words
            // NLTokenizer segments out of each verse in a
            // script without spaces, deduplicated so a
            // verse counts once per word.
            for entry in entries {
                guard let words = segmentedWords(in: entry.text)
                else { continue }
                for word in Set(words) where word.count >= 2 {
                    db.reset(stmt)
                    db.bindText(stmt, 1, word)
                    db.bindInt(stmt, 2, entry.overall)
                    db.bindInt(stmt, 3, entry.chapter)
                    db.bindInt(stmt, 4, entry.verse)
                    if !db.run(stmt) { ok = false; break }
                }
                if !ok { break }
            }
            db.finalize(stmt)
        } else { ok = false }
        ok = ok && db.exec(
            "CREATE VIRTUAL TABLE vocab USING spellfix1")
        if ok {
            // The vocabulary: the version's distinct words
            // (3-30 characters) with their frequencies as
            // spellfix ranks, so common words win its
            // corrections.
            var counts: [String: Int] = [:]
            for entry in entries {
                for word in FuzzyMatch.words(in: entry.text)
                where word.count >= 3 && word.count <= 30
                    && FuzzyMatch.correctionEligible(word) {
                    counts[word, default: 0] += 1
                }
            }
            if let stmt = db.prepare(
                "INSERT INTO vocab(word, rank) VALUES (?, ?)")
            {
                for word in counts.keys.sorted() {
                    db.reset(stmt)
                    db.bindText(stmt, 1, word)
                    db.bindInt(stmt, 2, counts[word] ?? 0)
                    if !db.run(stmt) { ok = false; break }
                }
                db.finalize(stmt)
            } else { ok = false }
        }
        ok = ok && db.exec("COMMIT")
        return ok
    }
}

extension SearchIndexService {
    /// The phrase plus its traditional<->simplified
    /// conversions, deduplicated.
    static func scriptVariants(of phrase: String) -> [String] {
        var variants = [phrase]
        for transform in ["Traditional-Simplified",
                          "Simplified-Traditional"] {
            let mutable = NSMutableString(string: phrase)
            if CFStringTransform(mutable, nil,
                                 transform as CFString, false) {
                let converted = mutable as String
                if !variants.contains(converted) {
                    variants.append(converted)
                }
            }
        }
        return variants
    }
}
