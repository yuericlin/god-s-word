// StrongsDefinitionView.swift — shows a Strong's dictionary entry.
// Downloads the Hebrew/Greek lexicon on first use. References
// inside an entry are tappable and open the referenced entry in
// place; a pair of arrows at the bottom walks back and forward
// through the entries viewed (REQ-ST-7/8). Scripture citations
// inside an entry are tappable too (REQ-ST-7): they open the
// reference chapter sheet in the version the caller supplies.
// When the caller supplies a Strong's version, the entry ends
// with a footnote — a rule, then "✽ Found in: N verses" with
// the count a link to the list of those verses (REQ-ST-9),
// counted from the version's search index. The entry's own
// number carries a gray ✽ in the text as the footnote's
// reference mark; both ✽ are gray.

import SwiftUI
import SwordReader

struct StrongsDefinitionView: View {
    let key: String
    /// The version scripture citations open in; without one,
    /// citations render as plain text.
    let version: BibleVersion?
    /// The Strong's source version the "Found in" footnote
    /// counts from (REQ-ST-9) — the fallback when the
    /// reading version has no Strong's numbers of its own.
    /// Nil falls back to `version` when it supports
    /// Strong's. Citations still open in `version`.
    let strongsVersion: BibleVersion?
    /// What "Read chapter" in a citation's chapter sheet does
    /// beyond closing this view (the panel jumps the reader to
    /// the target); nil where no jump is available.
    let onJumpToReference: ((ScriptureReferenceTarget) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var personalData: PersonalData
    @State private var currentKey: String
    @State private var backStack: [String] = []
    @State private var forwardStack: [String] = []
    @State private var definition: String?
    /// The definition with reference links, built once per
    /// entry: segment parsing + reference detection over the
    /// whole text ran on every body pass.
    @State private var attributedDefinition: AttributedString?
    @State private var loadError: String?
    @State private var scriptureLink: ScriptureLink?
    /// The verses carrying the current entry's number in
    /// the supplied version (REQ-ST-9), read from its
    /// search index; nil while no valid index exists.
    @State private var strongsHits: [BibleSearch.Hit]?
    @State private var showingHits = false
    @State private var showingBuildConfirm = false
    @State private var building = false
    @State private var buildTask: Task<Void, Never>?

    /// A tapped scripture citation, presented as the reference
    /// chapter sheet (REQ-AP-20).
    private struct ScriptureLink: Identifiable {
        let version: BibleVersion
        let target: ScriptureReferenceTarget
        var id: String {
            "\(version.id)-\(target.testament)-\(target.book)-\(target.chapter)-"
                + target.verses.map(String.init).joined(separator: ",")
        }
    }

    init(key: String, version: BibleVersion? = nil,
         strongsVersion: BibleVersion? = nil,
         onJumpToReference: ((ScriptureReferenceTarget) -> Void)? = nil)
    {
        self.key = key
        self.version = version
        self.strongsVersion = strongsVersion
        self.onJumpToReference = onJumpToReference
        _currentKey = State(initialValue: key)
    }

    /// Version the footnote counts from: the supplied
    /// Strong's source, else the reading version when it
    /// carries Strong's numbers itself.
    private var footnoteVersion: BibleVersion? {
        if let strongsVersion, strongsVersion.supportsStrongs {
            return strongsVersion
        }
        if let version, version.supportsStrongs { return version }
        return nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if let definition {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(attributedDefinition
                                 ?? attributed(definition))
                                .textSelection(.enabled)
                                .font(.system(.body, design: .serif))
                                .lineSpacing(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                            footnote
                        }
                    }
                } else if let loadError {
                    ContentUnavailableView("Couldn't load entry", systemImage: "exclamationmark.triangle",
                                            description: Text(loadError))
                } else {
                    ProgressView("Loading Strong's dictionary…")
                }
            }
            .navigationTitle(currentKey)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                // Back / forward through the entries viewed in
                // this session (REQ-ST-8): forward is enabled
                // only after going back, like a browser. No
                // trailing Spacer: the iOS 26 bottom bar is a
                // capsule that hugs its content, and a spacer
                // would sit inside it as dead space on the
                // right, leaving the arrows off-center.
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        Button { goBack() } label: {
                            Label("Back", systemImage: "chevron.left")
                        }
                        .disabled(backStack.isEmpty)
                        Button { goForward() } label: {
                            Label("Forward", systemImage: "chevron.right")
                        }
                        .disabled(forwardStack.isEmpty)
                    }
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "strongs", let host = url.host,
                   !host.isEmpty {
                    navigate(to: host.uppercased())
                    return .handled
                }
                if let version, let target = ScriptureReferences.target(from: url) {
                    scriptureLink = ScriptureLink(version: version, target: target)
                    return .handled
                }
                return .systemAction
            })
            .sheet(item: $scriptureLink) { link in
                ReferenceChapterView(version: link.version,
                                     target: link.target) {
                    onJumpToReference?(link.target)
                    dismiss()
                }
                .environmentObject(personalData)
            }
            .navigationDestination(isPresented: $showingHits) {
                if let version = footnoteVersion, let hits = strongsHits {
                    StrongsHitsView(version: version,
                                    strongKey: currentKey,
                                    hits: hits) { target in
                        onJumpToReference?(target)
                        dismiss()
                    }
                }
            }
            .confirmationDialog(
                "Build the search index for \(footnoteVersion?.shortLabel ?? "")?",
                isPresented: $showingBuildConfirm,
                titleVisibility: .visible)
            {
                Button("Build Index") { startBuild() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This scans the whole Bible once so searches and Strong's counts are instant afterwards. It is stored on this device, one index per version.")
            }
            .task(id: currentKey) { await load() }
        }
    }

    /// The entry text with its cross-references as links
    /// (REQ-ST-7); the openURL environment above intercepts the
    /// taps and navigates in place. Scripture citations in the
    /// text between Strong's references are links too, in the
    /// same blue and underline as commentary references
    /// (REQ-AP-19), when a version was supplied. When the
    /// footnote shows, a gray ✽ goes right after the entry's
    /// own number at the head of the text, as the footnote's
    /// reference mark (REQ-ST-9).
    private func attributed(_ definition: String) -> AttributedString {
        var out = AttributedString()
        for segment in StrongsReferences.segments(in: definition,
                                                  currentKey: currentKey) {
            switch segment {
            case .text(let s):
                if version != nil {
                    for sub in ScriptureReferences.detectReferences(in: s) {
                        switch sub {
                        case .text(let t):
                            out += AttributedString(t)
                        case .reference(let display, let target):
                            var run = AttributedString(display)
                            run.foregroundColor = .blue
                            run.underlineStyle = .single
                            if let url = ScriptureReferences.url(for: target) {
                                run.link = url
                            }
                            out += run
                        }
                    }
                } else {
                    out += AttributedString(s)
                }
            case .reference(let refKey, let display):
                var run = AttributedString(display)
                run.link = URL(string: "strongs://\(refKey)")
                out += run
            }
        }
        // The footnote's reference mark (REQ-ST-9): a gray ✽
        // right after the entry's own number at the head of
        // the text, whenever the footnote shows. Lexicon
        // entries open with that number as plain text; the
        // ChiUns extension entries (H9001–H9004) carry no
        // number in their text and get no mark.
        if footnoteVersion != nil {
            let digits = definition.prefix(while: { $0.isNumber })
            if !digits.isEmpty,
               Int(digits) == Int(currentKey.dropFirst()) {
                var star = AttributedString("✽")
                star.foregroundColor = .secondary
                out.insert(star, at: out.index(
                    out.startIndex, offsetByCharacters: digits.count))
            }
        }
        return out
    }

    /// Opens another entry from a tapped reference: the current
    /// entry goes on the back stack and the forward side clears.
    private func navigate(to newKey: String) {
        guard newKey != currentKey else { return }
        backStack.append(currentKey)
        forwardStack.removeAll()
        currentKey = newKey
    }

    private func goBack() {
        guard let target = backStack.popLast() else { return }
        forwardStack.append(currentKey)
        currentKey = target
    }

    private func goForward() {
        guard let target = forwardStack.popLast() else { return }
        backStack.append(currentKey)
        currentKey = target
    }

    /// The entry's footnote (REQ-ST-9): a rule, then
    /// "✽ Found in: N verses" — the ✽ gray, the count itself a blue,
    /// underlined link pushing the hits page. Before the
    /// version's index is built, the footnote offers the
    /// build in the count's place; while it runs, the
    /// progress. Nothing shows without a supplied
    /// Strong's version.
    @ViewBuilder
    private var footnote: some View {
        if let version = footnoteVersion {
            Divider()
                .padding(.horizontal)
            Group {
                if building {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Building search index for \(version.shortLabel)…")
                            .foregroundStyle(.secondary)
                        Button("Cancel") { buildTask?.cancel() }
                    }
                } else if let hits = strongsHits {
                    HStack(spacing: 4) {
                        Text("✽").foregroundStyle(.secondary)
                        Text("Found in:")
                        if hits.isEmpty {
                            Text("0 verses")
                        } else {
                            Button { showingHits = true } label: {
                                Text("\(hits.count)")
                                    .underline()
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.blue)
                            Text(hits.count == 1 ? "verse" : "verses")
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        Text("✽").foregroundStyle(.secondary)
                        Text("Found in:")
                        Button("Build Index") {
                            showingBuildConfirm = true
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.blue)
                    }
                }
            }
            .font(.callout)
            .padding(.horizontal)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
    }

    /// Read the current entry's verse list from the
    /// version's index, when one is built (REQ-ST-9).
    private func refreshStrongsHits() {
        strongsHits = nil
        guard let version = footnoteVersion,
              SearchIndexService.shared.hasIndex(for: version)
        else { return }
        strongsHits = SearchIndexService.shared.strongsVerses(
            for: version, key: currentKey)
    }

    /// Build the version's index from the footnote's
    /// offer (the search sheet's flow, REQ-SE-6), then
    /// read the count. A cancelled build stores nothing
    /// and the offer returns.
    private func startBuild() {
        guard let version = footnoteVersion else { return }
        building = true
        buildTask = Task { @MainActor in
            let built = await SearchIndexService.shared.buildIndex(
                for: version) { _ in }
            building = false
            if built { refreshStrongsHits() }
        }
    }

    private func load() async {
        definition = nil
        attributedDefinition = nil
        loadError = nil
        refreshStrongsHits()
        do {
            if let def = try await StrongsService.shared.definition(for: currentKey) {
                attributedDefinition = attributed(def)
                definition = def
            } else {
                loadError = "No dictionary entry for \(currentKey)."
            }
        } catch {
            loadError = "The dictionary couldn't be downloaded. Check your connection and try again."
        }
    }
}

/// The hits page for one Strong's number (REQ-ST-9):
/// every verse of the version carrying the number,
/// grouped by book like the search results' exact
/// section, paged 100 verses at a time with Load More.
/// A tapped reference opens the reference chapter sheet
/// (REQ-AP-20); its Read Chapter hands the target up
/// through `onJump`, which jumps the reader where a
/// jump is available and closes the dictionary.
struct StrongsHitsView: View {
    let version: BibleVersion
    let strongKey: String
    let hits: [BibleSearch.Hit]
    let onJump: (ScriptureReferenceTarget) -> Void
    @EnvironmentObject private var personalData: PersonalData
    @State private var shownCount = StrongsHitsView.pageSize
    @State private var scriptureLink: ScriptureLink?

    private static let pageSize = 100

    /// A tapped reference, presented as the reference
    /// chapter sheet (REQ-AP-20).
    private struct ScriptureLink: Identifiable {
        let version: BibleVersion
        let target: ScriptureReferenceTarget
        var id: String {
            "\(version.id)-\(target.testament)-\(target.book)-\(target.chapter)-"
                + target.verses.map(String.init).joined(separator: ",")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(countLine)
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(BibleSearch.grouped(shown),
                            id: \.overall) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(version.bookName(overall: group.overall))
                                .font(.headline)
                            Text(attributedRefs(group.refs,
                                                 overall: group.overall))
                                .lineSpacing(4)
                        }
                    }
                    if shownCount < hits.count {
                        HStack {
                            Spacer()
                            Button {
                                shownCount += Self.pageSize
                            } label: {
                                Label("Load More",
                                      systemImage: "chevron.down")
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
        .padding(.horizontal)
        .navigationTitle("Verses")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.openURL, OpenURLAction { url in
            if let target = ScriptureReferences.target(from: url) {
                scriptureLink = ScriptureLink(version: version,
                                               target: target)
                return .handled
            }
            return .systemAction
        })
        .sheet(item: $scriptureLink) { link in
            ReferenceChapterView(version: link.version,
                                 target: link.target) {
                onJump(link.target)
            }
            .environmentObject(personalData)
        }
    }

    private var shown: [BibleSearch.Hit] {
        Array(hits.prefix(shownCount))
    }

    private var countLine: String {
        var line = "\(hits.count) "
            + (hits.count == 1 ? "verse" : "verses")
            + " in \(version.shortLabel)"
        if shownCount < hits.count {
            line += " · showing \(shownCount)"
        }
        return line
    }

    /// One book group's references as a single line of
    /// links ("3:16, 5:24"), the treatment commentary
    /// references get (REQ-AP-19) — the same rendering
    /// the search results use.
    private func attributedRefs(_ refs: [(chapter: Int, verse: Int)],
                                overall: Int) -> AttributedString
    {
        var out = AttributedString()
        for (index, ref) in refs.enumerated() {
            if index > 0 { out += AttributedString(", ") }
            var run = AttributedString("\(ref.chapter):\(ref.verse)")
            run.foregroundColor = .blue
            run.underlineStyle = .single
            let hit = BibleSearch.Hit(overall: overall,
                                      chapter: ref.chapter,
                                      verse: ref.verse)
            if let url = ScriptureReferences.url(for: hit.target) {
                run.link = url
            }
            out += run
        }
        return out
    }
}
