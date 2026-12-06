// StrongsDefinitionView.swift — shows a Strong's dictionary entry.
// Downloads the Hebrew/Greek lexicon on first use. References
// inside an entry are tappable and open the referenced entry in
// place; a pair of arrows at the bottom walks back and forward
// through the entries viewed (REQ-ST-7/8). Scripture citations
// inside an entry are tappable too (REQ-ST-7): they open the
// reference chapter sheet in the version the caller supplies.

import SwiftUI
import SwordReader

struct StrongsDefinitionView: View {
    let key: String
    /// The version scripture citations open in; without one,
    /// citations render as plain text.
    let version: BibleVersion?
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
    @State private var loadError: String?
    @State private var scriptureLink: ScriptureLink?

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
         onJumpToReference: ((ScriptureReferenceTarget) -> Void)? = nil)
    {
        self.key = key
        self.version = version
        self.onJumpToReference = onJumpToReference
        _currentKey = State(initialValue: key)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let definition {
                    ScrollView {
                        Text(attributed(definition))
                            .font(.system(.body, design: .serif))
                            .lineSpacing(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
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
                ToolbarItem(placement: .cancellationAction) {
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
            .task(id: currentKey) { await load() }
        }
    }

    /// The entry text with its cross-references as links
    /// (REQ-ST-7); the openURL environment above intercepts the
    /// taps and navigates in place. Scripture citations in the
    /// text between Strong's references are links too, in the
    /// same blue and underline as commentary references
    /// (REQ-AP-19), when a version was supplied.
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

    private func load() async {
        definition = nil
        loadError = nil
        do {
            if let def = try await StrongsService.shared.definition(for: currentKey) {
                definition = def
            } else {
                loadError = "No dictionary entry for \(currentKey)."
            }
        } catch {
            loadError = "The dictionary couldn't be downloaded. Check your connection and try again."
        }
    }
}
