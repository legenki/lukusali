import SwiftUI
import SwiftData

/// A stored `root.tab` value that no longer decodes (a removed tab) falls back to Library.
enum AppTab: String, Hashable {
    case library, notes, devices, folders, settings, search
}

struct RootView: View {
    @State private var router = ReaderRouter.shared
    @State private var library = LibraryStore.shared
    @State private var requests = LibraryRequests()
    @SceneStorage("root.tab") private var selection: AppTab = .library
    @State private var customization = TabViewCustomization()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// Whether the scene has been in the background since it was last active (iOS radar refresh).
    @State private var wasInBackground = false

    /// iPhone has no sidebar: Folders and Settings are reached from the Library instead.
    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    /// Moves off a tab that the current width does not show.
    private func showVisibleTab() {
        if isCompact && (selection == .folders || selection == .settings) { selection = .library }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                NavigationStack { LibraryView() }
            }
            .customizationID("library")

            Tab("Notes", systemImage: "note.text", value: AppTab.notes) {
                NavigationStack { AnnotationsView() }
            }
            .customizationID("notes")

            Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: AppTab.devices) {
                NavigationStack { DevicesView() }
            }
            .customizationID("devices")

            if !isCompact {
                TabSection("Sources") {
                    Tab("Folders", systemImage: "folder", value: AppTab.folders) {
                        NavigationStack { FoldersView() }
                    }
                    .customizationID("folders")
                }
            }

            #if os(iOS)
            if !isCompact {
                Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                    NavigationStack { SettingsView() }
                }
                .customizationID("settings")
            }
            #endif

            Tab(value: AppTab.search, role: .search) {
                NavigationStack { GlobalSearchView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        .onAppear(perform: showVisibleTab)
        .onChange(of: isCompact) { showVisibleTab() }
    }

    #if os(macOS)
    private var split: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            MacSidebar(selection: $selection, footer: AnyView(TodayCard()))
        } detail: {
            NavigationStack {
                switch selection {
                case .library, .settings: LibraryView()
                case .notes: AnnotationsView()
                case .devices: DevicesView()
                case .folders: FoldersView()
                case .search: GlobalSearchView()
                }
            }
            // A new stack per destination, so navigation inside one tab does not leak into another.
            .id(selection)
        }
        .onAppear { if selection == .settings { selection = .library } }
    }
    #endif

    var body: some View {
        // Read here so that presenting a book re-evaluates the scene.
        let _ = router.presented
        Group {
            #if os(macOS)
            split
            #else
            tabs
            #endif
        }
        .tint(ReadingRoom.accent)
        .task {
            PeerService.shared.startIfLinked()
            // Only people who use the radar need content hashes; linking a device starts a pass too.
            if !PeerService.shared.linked.isEmpty { await library.indexContentHashes() }
        }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            // iOS stops listeners in the background. Restart only after that, not on inactive -> active
            // (Control Center, a banner, the app switcher), which would make this device vanish for its peers.
            switch phase {
            case .background:
                wasInBackground = true
            case .active where wasInBackground:
                wasInBackground = false
                PeerService.shared.refresh()
            default:
                break
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .fullScreenCover(item: Bindable(router).presented) { request in
            ReaderContainerView(request: request)
        }
        #else
        .onChange(of: router.presented) { _, request in
            // Every library window sees the change; the first one takes the request, so the book opens once.
            guard let request, router.presented == request else { return }
            router.presented = nil
            openWindow(id: "reader", value: ReaderWindows.shared.resolve(request))
        }
        .frame(minWidth: 720, minHeight: 480)
        // A file opened from Finder goes to a library window that is already open, not to a new one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #endif
        .modifier(TagPromptModifier())
        .modifier(LibraryImporters())
        // After LibraryImporters, so that modifier sits inside the environment too.
        .environment(requests)
        .focusedSceneValue(\.libraryRequests, requests)
        .alert("Error", isPresented: Binding(get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } })) {
            Button("OK") { library.lastError = nil }
        } message: { Text(library.lastError ?? "") }
        .modifier(RadarLinkingModifier())
        .onOpenURL { url in Task { await library.importAndOpen(url) } }
        .task { WebViewPool.warmUp(); await library.scanAll() }
    }
}
