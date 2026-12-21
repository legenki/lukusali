import SwiftUI
import SwiftData

enum AppTab: String, Hashable {
    case library, recent, favorites, bookmarks, folders, catalogs, devices, settings, search
}

struct RootView: View {
    @State private var router = ReaderRouter.shared
    @State private var library = LibraryStore.shared
    @SceneStorage("root.tab") private var selection: AppTab = .library
    @State private var customization = TabViewCustomization()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// Whether the scene has been in the background since it was last active (iOS radar refresh).
    @State private var wasInBackground = false

    /// On iPhone the tab bar keeps five items; extra sections live in Library and Settings.
    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        // Read here so that presenting a book re-evaluates the scene.
        let _ = router.presented
        TabView(selection: $selection) {
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                NavigationStack { LibraryView() }
            }
            .customizationID("library")

            Tab("Recent", systemImage: "clock", value: AppTab.recent) {
                NavigationStack { RecentView() }
            }
            .customizationID("recent")

            if !isCompact {
                Tab("Favorites", systemImage: "star", value: AppTab.favorites) {
                    NavigationStack { FavoritesView() }
                }
                .customizationID("favorites")
            }

            Tab("Bookmarks", systemImage: "bookmark", value: AppTab.bookmarks) {
                NavigationStack { AnnotationsView() }
            }
            .customizationID("bookmarks")

            TabSection("Sources") {
                if !isCompact {
                    Tab("Folders", systemImage: "folder", value: AppTab.folders) {
                        NavigationStack { FoldersView() }
                    }
                    .customizationID("folders")
                }

                Tab("Catalogs", systemImage: "globe", value: AppTab.catalogs) {
                    NavigationStack { CatalogsView() }
                }
                .customizationID("catalogs")

                if !isCompact {
                    Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: AppTab.devices) {
                        NavigationStack { DevicesView() }
                    }
                    .customizationID("devices")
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
            guard let request else { return }
            openWindow(id: "reader", value: request)
            router.presented = nil
        }
        .frame(minWidth: 720, minHeight: 480)
        #endif
        .modifier(TagPromptModifier())
        .modifier(RadarLinkingModifier())
        .onOpenURL { url in Task { await library.importAndOpen(url) } }
        .task { WebViewPool.warmUp(); await library.scanAll() }
    }
}
