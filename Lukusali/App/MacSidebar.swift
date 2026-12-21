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
        // Rows are buttons, not List selection, so the system's blue highlight does not cover the amber one.
        List {
            row(.library, "Library", "books.vertical", count: books.count)
            row(.notes, "Notes", "note.text", count: highlights.count)
            row(.devices, "Devices", "laptopcomputer.and.iphone", count: radar.linked.count)
            row(.search, "Search", "magnifyingglass", count: nil)
            Section("Sources") {
                row(.folders, "Folders", "folder", count: nil)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            if let footer { footer.padding(.horizontal, 10).padding(.bottom, 10) }
        }
        // Room at the top for the window buttons, which sit inside the capsule.
        .padding(.top, 42)
        // A floating capsule from the top of the window down, inset from its edges;
        // its corners follow the window's, less the inset, so the two curves run parallel.
        .glassEffect(.regular, in: ConcentricRectangle(corners: .concentric(minimum: 12), isUniform: true))
        .padding(8)
        .ignoresSafeArea(edges: .top)
        // The column under the capsule matches the window background, so no second panel shows.
        .background {
            LinearGradient(colors: [ReadingRoom.backgroundTop, ReadingRoom.backgroundBottom],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 280)
        .toolbar(removing: .sidebarToggle)
    }

    private func row(_ tab: AppTab, _ title: LocalizedStringKey, _ symbol: String, count: Int?) -> some View {
        let isSelected = selection == tab
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { selection = tab } label: {
            HStack(spacing: 10) {
                IconTile(symbol, selected: isSelected)
                Text(title)
                    .font(.body.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if let count, count > 0 {
                    Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    shape.fill(ReadingRoom.accent.opacity(0.14))
                        .overlay(shape.strokeBorder(ReadingRoom.accent.opacity(0.35), lineWidth: 1))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
#endif
