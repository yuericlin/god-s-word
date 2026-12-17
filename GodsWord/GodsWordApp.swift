// GodsWordApp.swift
import SwiftUI

@main
struct GodsWordApp: App {
    @StateObject private var personalData = PersonalData()
    @StateObject private var driveBackup = GoogleDriveBackup()
    private let moduleStore = ModuleStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(personalData)
                .environmentObject(driveBackup)
                .environment(\.moduleStore, moduleStore)
        }
    }
}

// ModuleStore passed via environment key (it is not ObservableObject).
private struct ModuleStoreKey: EnvironmentKey {
    static let defaultValue = ModuleStore()
}

extension EnvironmentValues {
    var moduleStore: ModuleStore {
        get { self[ModuleStoreKey.self] }
        set { self[ModuleStoreKey.self] = newValue }
    }
}

/// The app's root (REQ-LG-1): the reader itself, with no
/// Library screen in front of it. Launch restores the last
/// reading; with no Bible installed (first run, or every
/// version deleted) the Add Bible page opens instead, and
/// when several versions were downloaded there, Current
/// Version follows so the user picks what to read first.
struct RootView: View {
    @Environment(\.moduleStore) private var store
    @EnvironmentObject private var personalData: PersonalData
    @State private var history: ReadingHistory?
    @State private var showingAddBible = false
    @State private var showingCurrentVersion = false
    @State private var didLaunch = false

    var body: some View {
        NavigationStack {
            Group {
                if let history {
                    ReaderView(history: history)
                } else {
                    Color.clear
                }
            }
        }
        .onAppear(perform: launch)
        .sheet(isPresented: $showingAddBible, onDismiss: addBibleDismissed) {
            RepositoryView(requireInstalledVersion: true)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showingCurrentVersion, onDismiss: currentVersionDismissed) {
            NavigationStack {
                CurrentVersionPicker(history: nil)
            }
            .interactiveDismissDisabled()
        }
    }

    private func launch() {
        guard !didLaunch else { return }
        didLaunch = true
        // Sync first, as the Library did: an iCloud download
        // may replace a private Bible's file on disk.
        iCloudSync.shared.ensureFoldersOnLaunchIfEnabled()
        if iCloudSync.shared.isEnabled {
            iCloudSync.shared.syncPrivateModulesToLocal()
        }
        let versions = BibleVersion.allInstalled(in: store)
        guard !versions.isEmpty else {
            showingAddBible = true
            return
        }
        history = restoredHistory(from: versions)
    }

    /// The last reading when its version is still installed,
    /// otherwise the first installed version at Genesis 1.
    private func restoredHistory(from versions: [BibleVersion]) -> ReadingHistory {
        if let last = personalData.loadLastReading(),
           last.testament == 1 || last.testament == 2,
           let version = versions.first(where: { $0.id == last.moduleID }) {
            let maxBook = last.testament == 1 ? 39 : 27
            if last.book >= 1 && last.book <= maxBook {
                let h = ReadingHistory(version: version,
                                       testament: last.testament,
                                       book: last.book,
                                       chapter: max(last.chapter, 1))
                if h.chapter > h.chapterCount {
                    h.chapter = max(h.chapterCount, 1)
                }
                return h
            }
        }
        return ReadingHistory(version: versions[0])
    }

    private func addBibleDismissed() {
        let versions = BibleVersion.allInstalled(in: store)
        if versions.count > 1 {
            showingCurrentVersion = true
        } else if let only = versions.first {
            history = ReadingHistory(version: only)
        } else {
            // Done is disabled with nothing installed, so this
            // is only a guard: reopen rather than strand the
            // user on an empty reader.
            showingAddBible = true
        }
    }

    private func currentVersionDismissed() {
        let versions = BibleVersion.allInstalled(in: store)
        guard !versions.isEmpty else {
            showingAddBible = true
            return
        }
        history = restoredHistory(from: versions)
    }
}
