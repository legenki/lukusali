import SwiftUI
import SwiftData

@main
struct LukusaliApp: App {
    let container: ModelContainer

    init() {
        let schema = Schema([Book.self, BookmarkItem.self, HighlightItem.self, WatchedFolder.self, OPDSCatalog.self, ReadingDay.self])
        do {
            container = try ModelContainer(for: schema)
        } catch {
            // A broken store should never keep the app from launching: start over in memory.
            container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
        LibraryStore.shared.attach(container: container)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
        .commands {
            LibraryCommands()
            #if os(macOS)
            CommandGroup(replacing: .sidebar) {}
            #endif
        }

        #if os(macOS)
        WindowGroup("Reader", id: "reader", for: ReaderRequest.self) { $request in
            if let request {
                ReaderContainerView(request: request)
                    .frame(minWidth: 420, minHeight: 500)
            }
        }
        .modelContainer(container)
        .defaultSize(width: 860, height: 1080)
        .commands { ReaderCommands() }

        Settings {
            NavigationStack { SettingsView() }
                .frame(width: 520, height: 640)
                .modifier(RadarLinkingModifier())
        }
        .modelContainer(container)
        #endif
    }
}

extension FocusedValues {
    @Entry var libraryRequests: LibraryRequests?
}

struct LibraryCommands: Commands {
    @FocusedValue(\.libraryRequests) private var requests

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Import Books…") { requests?.showImporter = true }
                .keyboardShortcut("o", modifiers: [.command])
                .disabled(requests == nil)
            Button("Add Folder…") { requests?.showFolderPicker = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(requests == nil)
            Divider()
            Button("Rescan Library") { Task { await LibraryStore.shared.scanAll() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
    }
}

struct ReaderCommands: Commands {
    var body: some Commands {
        CommandMenu("Read Aloud") {
            Button("Pause / Resume") { SpeechController.shared.togglePause() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Next Sentence") { SpeechController.shared.skip(1) }
                .keyboardShortcut("]", modifiers: [.command])
            Button("Previous Sentence") { SpeechController.shared.skip(-1) }
                .keyboardShortcut("[", modifiers: [.command])
            Button("Stop") { SpeechController.shared.stop() }
                .keyboardShortcut(".", modifiers: [.command])
        }
    }
}
