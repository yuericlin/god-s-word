// BibleSearchView.swift — full-text search over the version
// being read (REQ-SE-1..6). A sheet with a query field, a
// scope picker and the matching verses as clickable reference
// lists grouped by book; a tap opens the reference chapter
// sheet (REQ-AP-20). The last query, scope and results are
// remembered in the session, which ReaderView owns, and the
// query and scope persist across launches.

import SwiftUI
import SwordReader

/// The search scope (REQ-SE-2).
enum SearchScope: String, CaseIterable {
    case all, oldTestament, newTestament, currentBook, specificBook

    var label: String {
        switch self {
        case .all: return "Entire Bible"
        case .oldTestament: return "Old Testament"
        case .newTestament: return "New Testament"
        case .currentBook: return "Current Book"
        case .specificBook: return "Specific Book"
        }
    }
}

/// The remembered search (REQ-SE-5): the query, the scope,
/// and enough of the outcome to restore the results exactly —
/// they are re-derived from the version's index on restore,
/// so nothing stale is kept.
@Observable
final class SearchSession {
    /// Results are shown this many verses at a time (REQ-SE-3).
    /// (Lives on the session, not the view: the view is
    /// main-actor isolated, the session is not.)
    static let pageSize = 100

    var query = ""
    var scope: SearchScope = .all
    /// The book the Specific Book scope searches (an overall
    /// index, so the same book is meant in every version);
    /// nil until one is picked, which reads as the current
    /// book.
    var scopeBookOverall: Int?
    var hits: [BibleSearch.Hit] = []
    var shownCount = SearchSession.pageSize
    var resultVersionID: String?
    var resultBookOverall: Int?
    var hasResults = false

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
        resultVersionID = defaults.string(forKey: "gw.search.version.v1")
        let book = defaults.integer(forKey: "gw.search.book.v1")
        resultBookOverall = book > 0 ? book - 1 : nil
        hasResults = defaults.bool(forKey: "gw.search.has.v1")
    }

    func save() {
        defaults.set(query, forKey: "gw.search.query.v1")
        defaults.set(scope.rawValue, forKey: "gw.search.scope.v1")
        defaults.set((scopeBookOverall ?? -1) + 1,
                     forKey: "gw.search.scopebook.v1")
        defaults.set(shownCount, forKey: "gw.search.shown.v1")
        defaults.set(resultVersionID, forKey: "gw.search.version.v1")
        defaults.set((resultBookOverall ?? -1) + 1, forKey: "gw.search.book.v1")
        defaults.set(hasResults, forKey: "gw.search.has.v1")
    }
}

struct BibleSearchView: View {
    let history: ReadingHistory
    let session: SearchSession
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var personalData: PersonalData
    @State private var indexReady = false
    @State private var restored = false
    @State private var building = false
    @State private var buildProgress = 0.0
    @State private var buildTask: Task<Void, Never>?
    @State private var showingBuildConfirm = false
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

    private var version: BibleVersion { history.version }

    private var currentOverall: Int {
        history.testament == 1 ? history.book - 1 : 39 + history.book - 1
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                searchBar
                scopeRow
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
        }
    }

    private var scopeRow: some View {
        HStack {
            Text("Scope").foregroundStyle(.secondary)
            Spacer()
            Picker("Scope", selection: sessionBind(\.scope)) {
                ForEach(SearchScope.allCases, id: \.self) { scope in
                    Text(scope.label).tag(scope)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(building)
        }
    }

    /// The Specific Book scope's book picker: every book in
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
        } else if session.hasResults, !session.hits.isEmpty {
            let shown = Array(session.hits.prefix(session.shownCount))
            let groups = BibleSearch.grouped(shown)
            let bookCount = Set(session.hits.map(\.overall)).count
            VStack(alignment: .leading, spacing: 8) {
                Text("Showing \(shown.count) of \(session.hits.count) verses in \(bookCount) books · \(version.shortLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groups, id: \.overall) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(version.bookName(overall: group.overall))
                                    .font(.headline)
                                Text(attributedRefs(group.refs, overall: group.overall))
                                    .lineSpacing(4)
                            }
                        }
                        if session.shownCount < session.hits.count {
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
            return "No verses in \(version.shortLabel) contain “\(session.query)” in this scope."
        }
        return "Search \(version.shortLabel) for a word or phrase."
    }

    /// One book group's references as a single line of links
    /// ("3:16, 5:24"), the treatment commentary references get
    /// (REQ-AP-19).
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
        indexReady = SearchIndexService.shared.hasIndex(for: version)
        if session.hasResults, session.resultVersionID == version.id {
            if indexReady {
                performSearch(restore: true)
            } else {
                needsResearch = true
            }
        }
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
        case .currentBook:
            testament = nil
            book = restore ? (session.resultBookOverall ?? currentOverall)
                : currentOverall
        case .specificBook:
            // The pick is remembered session state, so a
            // restore searches the same book, not the book
            // being read now.
            testament = nil
            book = session.scopeBookOverall ?? currentOverall
        }
        guard let hits = SearchIndexService.shared.search(
            for: version, query: session.query,
            testament: testament, book: book)
        else {
            needsResearch = true
            return
        }
        session.hits = hits
        if !restore {
            session.shownCount = SearchSession.pageSize
            session.resultVersionID = version.id
            session.resultBookOverall = session.scope == .currentBook
                ? currentOverall : nil
        }
        session.hasResults = true
        needsResearch = false
        session.save()
    }

    private func loadMore() {
        session.shownCount += SearchSession.pageSize
        session.save()
    }
}
