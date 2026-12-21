#if os(macOS)
import SwiftUI
import SwiftData

/// The Mac sidebar: icon tiles, labels and counts. It is always shown; the split view's toggle is removed.
struct MacSidebar: View {
    @Binding var selection: AppTab
    /// Shown pinned to the bottom of the sidebar (the Today card).
    var footer: AnyView?
    @Query private var books: [Book]
    @Query private var highlights: [HighlightItem]
    @State private var radar = PeerService.shared

    var body: some View {
        List(selection: Binding(get: { Optional(selection) }, set: { if let s = $0 { selection = s } })) {
            row(.library, "Library", "books.vertical", count: books.count)
            row(.notes, "Notes", "note.text", count: highlights.count)
            row(.devices, "Devices", "laptopcomputer.and.iphone", count: radar.linked.count)
            row(.search, "Search", "magnifyingglass", count: nil)
            Section("Sources") {
                row(.folders, "Folders", "folder", count: nil)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if let footer { footer.padding(.horizontal, 10).padding(.bottom, 10) }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 280)
        .toolbar(removing: .sidebarToggle)
    }

    private func row(_ tab: AppTab, _ title: LocalizedStringKey, _ symbol: String, count: Int?) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol, selected: selection == tab)
            Text(title)
                .font(.body.weight(selection == tab ? .semibold : .medium))
            Spacer(minLength: 4)
            if let count, count > 0 {
                Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .tag(tab)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selection == tab ? ReadingRoom.accent.opacity(0.14) : .clear)
                .overlay {
                    if selection == tab {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(ReadingRoom.accent.opacity(0.35), lineWidth: 1)
                    }
                }
                .padding(.horizontal, 6)
        )
    }
}
#endif
