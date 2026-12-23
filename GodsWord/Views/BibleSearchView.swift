// BibleSearchView.swift — full-text search (REQ-SE-1..6).
// A sheet with a query field, a scope picker, a version
// row and the matching verses as clickable reference lists
// grouped by book; a tap opens the reference chapter sheet
// (REQ-AP-20). The search names its own version and book,
// remembered in the session, which ReaderView owns; the
// version and book being read only supply the values shown
// before any are picked.

import SwiftUI
import SwordReader

/// The search scope (REQ-SE-2).
enum SearchScope: String, CaseIterable {
    case all, oldTestament, newTestament, specificBook

    var label: String {
        switch self {
        case .all: return "Entire Bible"
        case .oldTestament: return "Old Testament"
        case .newTestament: return "New Testament"
        case .specificBook: return "Book"
        }
    }
}

/// The remembered search (REQ-SE-5): the query, the scope,
/// the version and book the search names, and enough of the
/// outcome to restore the results exactly — they are
/// re-derived from that version's index on restore, so
/// nothing stale is kept.
@Observable
final class SearchSession {
    /// Results are shown this many verses at a time (REQ-SE-3).
    /// (Lives on the session, not the view: the view is
    /// main-actor isolated, the session is not.)
    static let pageSize = 100

    /// The fuzzy display floor starts here; Load More
    /// steps it down once the band above it is exhausted
    /// (REQ-SE-3).
    static let fuzzyStartFloor = 0.75
    static let fuzzyStep = 0.10
    static let fuzzyHardFloor = 0.50

    var query = ""
    var scope: SearchScope = .all
    /// The book the Book scope searches (an overall
    /// index, so the same book is meant in every version);
    /// nil until one is picked, which reads as the current
    /// book.
    var scopeBookOverall: Int?
    var hits: [BibleSearch.Hit] = [] {
        didSet { derivedCache = nil }
    }
    var shownCount = SearchSession.pageSize
    /// The version this search runs in, by id; nil until a
    /// search runs or a version is picked, which reads as
    /// the version being read.
    var versionID: String?
    var hasResults = false
    /// The fuzzy tier's results (score order) and the
    /// corrections it applied, re-derived with the exact
    /// results whenever a search runs — kept in memory
    /// only, like the hits themselves; of the fuzzy
    /// state, only the floor is remembered.
    var fuzzyHits: [BibleSearch.ScoredHit] = [] {
        didSet { derivedCache = nil }
    }
    var corrections: [String: String] = [:]
    var fuzzyFloor = SearchSession.fuzzyStartFloor {
        didSet { derivedCache = nil }
    }

    /// Fuzzy hits above the display floor and the distinct
    /// book count across both tiers, memoized: the results
    /// body re-ran the filter and the Set build on every
    /// pass (each keystroke included).
    @ObservationIgnored
    private var derivedCache:
        (displayedFuzzy: [BibleSearch.ScoredHit], bookCount: Int)?

    var displayedFuzzy: [BibleSearch.ScoredHit] { derived.displayedFuzzy }
    var resultBookCount: Int { derived.bookCount }

    private var derived:
        (displayedFuzzy: [BibleSearch.ScoredHit], bookCount: Int)
    {
        if let derivedCache { return derivedCache }
        let displayed = fuzzyHits.filter {
            $0.score >= fuzzyFloor - 0.000001
        }
        let books = Set(hits.map(\.overall)
            + displayed.map { $0.hit.overall }).count
        let value = (displayedFuzzy: displayed, bookCount: books)
        derivedCache = value
        return value
    }

    private let defaults = UserDefaults.standard

    init() {
        query = defaults.string(forKey: "gw.search.query.v1") ?? ""
        if let raw = defaults.string(forKey: "gw.search.scope.v1"),
           let saved = SearchScope(rawValue: raw)
        {
            scope = saved
        }
        shownCount = max(SearchSession.pageSize,
                         defaults.integer(forKey: "gw.search.shown.v1"))
        let scopeBook = defaults.integer(forKey: "gw.search.scopebook.v1")
        scopeBookOverall = scopeBook > 0 ? scopeBook - 1 : nil
        versionID = defaults.string(forKey: "gw.search.version.v1")
        hasResults = defaults.bool(forKey: "gw.search.has.v1")
        let savedFloor = defaults.double(forKey: "gw.search.fuzzyfloor.v1")
        if savedFloor >= SearchSession.fuzzyHardFloor,
           savedFloor <= SearchSession.fuzzyStartFloor {
            fuzzyFloor = savedFloor
        }
        // A scope saved by a build that still had Current
        // Book meant the book that search ran in, kept as
        // the result book; it is Book now, with
        // that book as its pick.
        if defaults.string(forKey: "gw.search.scope.v1") == "currentBook" {
            scope = .specificBook
            if scopeBookOverall == nil {
                let book = defaults.integer(forKey: "gw.search.book.v1")
                scopeBookOverall = book > 0 ? book - 1 : nil
            }
        }
    }

    func save() {
        defaults.set(query, forKey: "gw.search.query.v1")
        defaults.set(scope.rawValue, forKey: "gw.search.scope.v1")
        defaults.set((scopeBookOverall ?? -1) + 1,
                     forKey: "gw.search.scopebook.v1")
        defaults.set(shownCount, forKey: "gw.search.shown.v1")
        defaults.set(versionID, forKey: "gw.search.version.v1")
        defaults.set(hasResults, forKey: "gw.search.has.v1")
        defaults.set(fuzzyFloor, forKey: "gw.search.fuzzyfloor.v1")
    }

    /// Forget the remembered search entirely — query,
    /// scope, version and book picks, and the results — so
    /// the sheet falls back to the version and book being
    /// read, ready to start a new search.
    func reset() {
        query = ""
        scope = .all
        versionID = nil
        scopeBookOverall = nil
        hits = []
        shownCount = SearchSession.pageSize
        hasResults = false
        fuzzyHits = []
        corrections = [:]
        fuzzyFloor = SearchSession.fuzzyStartFloor
        save()
    }
}

struct BibleSearchView: View {
    let history: ReadingHistory
    let session: SearchSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.moduleStore) private var store
    @EnvironmentObject private var personalData: PersonalData
    @State private var installedVersions: [BibleVersion] = []
    @State private var indexReady = false
    @State private var restored = false
    @State private var building = false
    @State private var buildProgress = 0.0
    @State private var buildTask: Task<Void, Never>?
    @State private var showingBuildConfirm = false
    @State private var showingBookPicker = false
    @State private var needsResearch = false
    @State private var referenceLink: ReferenceLink?

    private struct ReferenceLink: Identifiable {
        let version: BibleVersion
        let target: ScriptureReferenceTarget
        var id: String {
            "\(version.id)-\(target.testament)-\(target.book)-\(target.chapter)-"
                + target.verses.map(String.init).joined(separator: ",")
        }
    }

    /// The version this search runs in: the remembered pick
    /// while it is still installed, otherwise the version
    /// being read.
    private var version: BibleVersion {
        if let id = session.versionID,
           let picked = installedVersions.first(where: { $0.id == id }) {
            return picked
        }
        return history.version
    }

    private var currentOverall: Int {
        history.testament == 1 ? history.book - 1 : 39 + history.book - 1
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                searchBar
                scopeRow
                    .sheet(isPresented: $showingBookPicker) {
                        bookPickerSheet
                    }
                versionRow
                bookScopeRow
                Divider()
                resultsArea
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { restore() }
        .onDisappear { session.save() }
        .confirmationDialog(
            "Build the search index for \(version.shortLabel)?",
            isPresented: $showingBuildConfirm, titleVisibility: .visible)
        {
            Button("Build Index") { startBuild() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This scans the whole Bible once so searches are instant afterwards. It is stored on this device, one index per version.")
        }
        .environment(\.openURL, OpenURLAction { url in
            if let target = ScriptureReferences.target(from: url) {
                referenceLink = ReferenceLink(version: version, target: target)
                return .handled
            }
            return .systemAction
        })
        .sheet(item: $referenceLink) { link in
            ReferenceChapterView(version: link.version, target: link.target) {
                history.version = link.version
                history.testament = link.target.testament
                history.book = link.target.book
                history.chapter = link.target.chapter
                history.pendingVerse = link.target.verses.first
                dismiss()
            }
            .environmentObject(personalData)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField("Search the text", text: sessionBind(\.query))
                .textFieldStyle(.roundedBorder)
                .submitLabel(.search)
                .onSubmit { runSearch() }
                .disabled(building)
            Button { runSearch() } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .disabled(building
                || session.query.trimmingCharacters(in: .whitespaces).isEmpty)
            Button { resetSearch() } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(building)
        }
    }

    private var scopeRow: some View {
        HStack {
            Text("Scope").foregroundStyle(.secondary)
            Spacer()
            Picker("Scope", selection: scopeBind) {
                ForEach(SearchScope.allCases, id: \.self) { scope in
                    Text(scope.label).tag(scope)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(building)
        }
    }

    /// The version the search runs in, picked from the
    /// installed versions; the row shows the remembered pick,
    /// or the version being read before any is picked.
    /// Picking another version re-derives remembered results
    /// from its index when it has one, so the results on
    /// screen always belong to the version named.
    private var versionRow: some View {
        HStack {
            Text("Version").foregroundStyle(.secondary)
            Spacer()
            Picker("Version", selection: versionBind) {
                ForEach(installedVersions, id: \.id) { v in
                    Text(v.shortLabel).tag(v.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(building)
        }
    }

    private var versionBind: Binding<String> {
        Binding(get: { version.id },
                set: { newID in
                    session.versionID = newID
                    session.save()
                    if session.hasResults {
                        if SearchIndexService.shared.hasIndex(for: version) {
                            indexReady = true
                            performSearch(restore: true)
                        } else {
                            session.hits = []
                            needsResearch = true
                        }
                    }
                })
    }

    /// The Book scope's book picker: every book in
    /// Bible order, named by the version being searched. The
    /// pick is the session's scope book; until one is picked
    /// the row shows the current book.
    @ViewBuilder
    private var bookScopeRow: some View {
        if session.scope == .specificBook {
            HStack {
                Text("Book").foregroundStyle(.secondary)
                Spacer()
                Picker("Book", selection: scopeBookBind) {
                    ForEach(0 ..< 66, id: \.self) { overall in
                        Text(version.bookName(overall: overall))
                            .tag(overall)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .disabled(building)
            }
        }
    }

    /// The scope picker's binding: choosing Book
    /// presents the book list to pick from, so the scope is
    /// never chosen without the book it means.
    private var scopeBind: Binding<SearchScope> {
        Binding(get: { session.scope },
                set: { newScope in
                    session.scope = newScope
                    if newScope == .specificBook {
                        // Preset to the book being read —
                        // what Current Book used to mean —
                        // then let the user pick from there.
                        session.scopeBookOverall = currentOverall
                        showingBookPicker = true
                    }
                })
    }

    /// The book list presented when Book is chosen:
    /// every book in Bible order, named by the version being
    /// searched, the effective pick checked. Tapping a book
    /// picks it and dismisses; Done keeps the pick as it was.
    private var bookPickerSheet: some View {
        NavigationStack {
            List(0 ..< 66, id: \.self) { overall in
                Button {
                    session.scopeBookOverall = overall
                    showingBookPicker = false
                } label: {
                    HStack {
                        Text(version.bookName(overall: overall))
                            .foregroundStyle(.primary)
                        Spacer()
                        if overall == (session.scopeBookOverall
                                       ?? currentOverall) {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            .navigationTitle("Choose Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingBookPicker = false }
                }
            }
        }
    }

    private var scopeBookBind: Binding<Int> {
        Binding(get: { session.scopeBookOverall ?? currentOverall },
                set: { session.scopeBookOverall = $0 })
    }

    @ViewBuilder
    private var resultsArea: some View {
        if building {
            VStack(spacing: 12) {
                ProgressView(value: buildProgress)
                Text("Building search index for \(version.shortLabel)…")
                    .foregroundStyle(.secondary)
                Button("Cancel") {
                    buildTask?.cancel()
                }
            }
            .padding(.top, 24)
            Spacer()
        } else if session.hasResults,
                  !session.hits.isEmpty || !session.fuzzyHits.isEmpty {
            let displayedFuzzy = session.displayedFuzzy
            let shownExact = Array(session.hits.prefix(session.shownCount))
            let shownFuzzy = Array(displayedFuzzy.prefix(
                max(0, session.shownCount - shownExact.count)))
            let shownTotal = shownExact.count + shownFuzzy.count
            let poolTotal = session.hits.count + displayedFuzzy.count
            let bookCount = session.resultBookCount
            VStack(alignment: .leading, spacing: 8) {
                Text(countLine(shown: shownTotal, total: poolTotal,
                               fuzzy: displayedFuzzy.count,
                               books: bookCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if !shownExact.isEmpty {
                            if !session.fuzzyHits.isEmpty {
                                Text("Exact matches")
                                    .font(.headline)
                            }
                            ForEach(BibleSearch.grouped(shownExact),
                                    id: \.overall) { group in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(version.bookName(overall: group.overall))
                                        .font(.headline)
                                    Text(attributedRefs(group.refs,
                                                         overall: group.overall))
                                        .lineSpacing(4)
                                }
                            }
                        }
                        if !shownFuzzy.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Fuzzy matches")
                                    .font(.headline)
                                if !session.corrections.isEmpty {
                                    Text(correctionsText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                ForEach(shownFuzzy.indices, id: \.self) { index in
                                    fuzzyRow(shownFuzzy[index])
                                }
                            }
                        }
                        if canLoadMore(displayedFuzzyCount: displayedFuzzy.count) {
                            HStack {
                                Spacer()
                                Button { loadMore() } label: {
                                    Label("Load More", systemImage: "chevron.down")
                                        .font(.callout.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                Spacer()
                            }
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
                }
            }
        } else if restored {
            VStack(spacing: 8) {
                Text(messageText)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !indexReady, !needsResearch {
                    Text("The first search in a version builds its search index.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 24)
            Spacer()
        } else {
            Spacer()
        }
    }

    private var messageText: String {
        if needsResearch {
            return "The remembered results need the search index. Tap Search to run “\(session.query)” again."
        }
        if session.hasResults {
            return "No verses in \(version.shortLabel) match “\(session.query)” in this scope."
        }
        return "Search \(version.shortLabel) for a word or phrase."
    }

    /// One book group's references as a single line of links
    /// ("3:16, 5:24"), the treatment commentary references get
    /// (REQ-AP-19).
    /// The count line over the results; when the fuzzy
    /// tier found anything, the combined wording names
    /// the exact and fuzzy counts.
    private func countLine(shown: Int, total: Int, fuzzy: Int,
                           books: Int) -> String {
        if session.fuzzyHits.isEmpty {
            return "Showing \(shown) of \(total) verses in \(books) books"
                + " · \(version.shortLabel)"
        }
        return "Showing \(shown) of \(total) verses"
            + " (\(session.hits.count) exact · \(fuzzy) fuzzy)"
            + " in \(books) books · \(version.shortLabel)"
    }

    /// The fuzzy tier's corrections, named under its
    /// header: "“jerusalm” searched as “jerusalem”".
    private var correctionsText: String {
        session.corrections.keys.sorted().map { typed in
            "“\(typed)” searched as “\(session.corrections[typed] ?? typed)”"
        }.joined(separator: "; ")
    }

    /// One fuzzy result row: the book name, the reference
    /// link (the same treatment as the exact groups), and
    /// the likeness as a percent with one decimal place —
    /// near-equal verses (律法下做律法: twenty-four at
    /// 84.0–84.1%) order by differences a whole percent
    /// would hide.
    private func fuzzyRow(_ scored: BibleSearch.ScoredHit) -> some View {
        HStack(spacing: 6) {
            Text(version.bookName(overall: scored.hit.overall))
                .font(.callout)
            Text(attributedRefs(
                [(chapter: scored.hit.chapter, verse: scored.hit.verse)],
                overall: scored.hit.overall))
            Spacer()
            Text(String(format: "%.1f%%", scored.score * 100))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Whether Load More can show anything more: verses
    /// left in the pool at the current fuzzy floor, or a
    /// lower floor still to dig to with verses beneath
    /// this one.
    private func canLoadMore(displayedFuzzyCount: Int) -> Bool {
        if session.shownCount < session.hits.count + displayedFuzzyCount {
            return true
        }
        return session.fuzzyFloor > SearchSession.fuzzyHardFloor
            && session.fuzzyHits.count > displayedFuzzyCount
    }

    /// Load More: page through the pool at the current
    /// floor; once everything above the floor is shown,
    /// dig — lower the floor a step (REQ-SE-3).
    private func loadMore() {
        let displayedFuzzyCount = session.fuzzyHits.filter {
            $0.score >= session.fuzzyFloor - 0.000001
        }.count
        if session.shownCount >= session.hits.count + displayedFuzzyCount {
            session.fuzzyFloor = max(SearchSession.fuzzyHardFloor,
                                     session.fuzzyFloor
                                        - SearchSession.fuzzyStep)
        }
        session.shownCount += SearchSession.pageSize
        session.save()
    }

    private func attributedRefs(_ refs: [(chapter: Int, verse: Int)],
                                overall: Int) -> AttributedString
    {
        var out = AttributedString()
        for (index, ref) in refs.enumerated() {
            if index > 0 { out += AttributedString(", ") }
            var run = AttributedString("\(ref.chapter):\(ref.verse)")
            run.foregroundColor = .blue
            run.underlineStyle = .single
            let hit = BibleSearch.Hit(overall: overall, chapter: ref.chapter,
                                      verse: ref.verse)
            if let url = ScriptureReferences.url(for: hit.target) {
                run.link = url
            }
            out += run
        }
        return out
    }

    // MARK: - Actions

    private func sessionBind<T>(_ keyPath: ReferenceWritableKeyPath<SearchSession, T>)
        -> Binding<T>
    {
        Binding(get: { session[keyPath: keyPath] },
                set: { session[keyPath: keyPath] = $0 })
    }

    /// On open, restore the remembered results when they belong
    /// to the version being read and its index is still valid:
    /// the same search re-run against the index reproduces them.
    private func restore() {
        guard !restored else { return }
        restored = true
        installedVersions = BibleVersion.allInstalled(in: store)
        indexReady = SearchIndexService.shared.hasIndex(for: version)
        if session.hasResults {
            if indexReady {
                performSearch(restore: true)
            } else {
                needsResearch = true
            }
        }
    }

    /// Reset: forget the remembered search (the session
    /// clears and saves itself) and show the sheet as it
    /// first opens, against the version being read.
    private func resetSearch() {
        session.reset()
        needsResearch = false
        indexReady = SearchIndexService.shared.hasIndex(for: version)
    }

    private func runSearch() {
        guard !session.query.trimmingCharacters(in: .whitespaces).isEmpty
        else { return }
        if indexReady || SearchIndexService.shared.hasIndex(for: version) {
            indexReady = true
            performSearch(restore: false)
        } else {
            showingBuildConfirm = true
        }
    }

    private func startBuild() {
        building = true
        buildProgress = 0
        buildTask = Task { @MainActor in
            let built = await SearchIndexService.shared.buildIndex(
                for: version) { progress in
                    buildProgress = progress
                }
            building = false
            if built {
                indexReady = true
                performSearch(restore: false)
            }
        }
    }

    private func performSearch(restore: Bool) {
        let testament: Int?
        let book: Int?
        switch session.scope {
        case .all:
            testament = nil; book = nil
        case .oldTestament:
            testament = 1; book = nil
        case .newTestament:
            testament = 2; book = nil
        case .specificBook:
            // The pick is remembered session state, so a
            // restore searches the same book, not the book
            // being read now.
            testament = nil
            book = session.scopeBookOverall ?? currentOverall
        }
        guard let outcome = SearchIndexService.shared.searchAll(
            for: version, query: session.query,
            testament: testament, book: book)
        else {
            needsResearch = true
            return
        }
        session.hits = outcome.exact
        session.fuzzyHits = outcome.fuzzy
        session.corrections = outcome.corrections
        if !restore {
            session.shownCount = SearchSession.pageSize
            session.fuzzyFloor = SearchSession.fuzzyStartFloor
            session.versionID = version.id
        }
        session.hasResults = true
        needsResearch = false
        session.save()
    }

}
