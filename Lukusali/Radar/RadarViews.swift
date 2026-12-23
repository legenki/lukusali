import CoreGraphics
import RadarKit
import SwiftData
import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Devices

struct DevicesView: View {
    @State private var radar = PeerService.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if radar.localNetworkDenied { LocalNetworkDeniedView().padding(16).readingRoomCard() }
                Text("My Devices").font(.title2.bold())
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top),
                                         count: horizontalSizeClass == .compact ? 1 : 2), spacing: 18) {
                    ForEach(radar.linked) { link in
                        let isNearby = radar.nearby.contains { $0.id == link.id }
                        let card = DeviceCard(link: link, isNearby: isNearby, preview: radar.previews[link.id])
                        Group {
                            if isNearby {
                                NavigationLink { DeviceLibraryView(peerID: link.id, name: link.name) } label: { card }
                                    .buttonStyle(.plain)
                            } else {
                                card
                            }
                        }
                        .contextMenu {
                            Button("Unlink", systemImage: "link.badge.minus", role: .destructive) { radar.unlink(link.id) }
                        }
                    }
                }
                let ready = radar.nearby.filter { peer in peer.isLinking && !radar.linked.contains { $0.id == peer.id } }
                if !ready.isEmpty {
                    Text("Ready to Link").font(.title2.bold())
                    ForEach(ready) { peer in
                        Button { radar.startJoin(to: peer) } label: {
                            HStack(spacing: 12) {
                                IconTile("link", selected: true, size: 30)
                                Text("Link with \(peer.name)").font(.body.weight(.medium))
                                Spacer(minLength: 0)
                            }
                            .padding(16)
                            .readingRoomCard(radius: 20)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(radar.joiningPeerName != nil)
                    }
                }
                Button { radar.startLinking() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").foregroundStyle(ReadingRoom.accent)
                        Text("Link another device — open Lukusali on it and keep both close together.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(radar.joiningPeerName != nil)
            }
            .padding()
        }
        .navigationTitle("Devices")
        .readingRoomBackground()
        .toolbar {
            ToolbarItem {
                Button { radar.startLinking() } label: { Label("Link Device", systemImage: "plus") }
                    .disabled(radar.joiningPeerName != nil)
            }
        }
        .onAppear { radar.devicesScreenAppeared() }
        .onDisappear { radar.devicesScreenDisappeared() }
    }
}

/// The linking-sheet presenters in one scene, innermost last. A sheet cannot present over another sheet,
/// so only the innermost presenter (for example the Settings sheet on iPhone) shows the linking sheet.
@Observable
final class RadarLinkingScope {
    var presenters: [UUID] = []
}

/// Presents the one linking sheet for a scene, whichever view started linking. Put it on the scene's root
/// and on any sheet from which Devices can be reached.
struct RadarLinkingModifier: ViewModifier {
    @Environment(RadarLinkingScope.self) private var inherited: RadarLinkingScope?
    @State private var own = RadarLinkingScope()
    @State private var id = UUID()
    @State private var radar = PeerService.shared

    func body(content: Content) -> some View {
        let scope = inherited ?? own
        let isPresenter = scope.presenters.last == id
        content
            .sheet(isPresented: Binding(get: { radar.showsLinking && isPresenter },
                                        set: { if !$0 && scope.presenters.last == id && radar.showsLinking { LinkingSheet.cancel(radar) } })) {
                LinkingSheet()
            }
            .onAppear { if !scope.presenters.contains(id) { scope.presenters.append(id) } }
            .onDisappear { scope.presenters.removeAll { $0 == id } }
            .environment(scope)
    }
}

/// A linked device with its first five books. Away devices show the remembered covers, dimmed.
struct DeviceCard: View {
    let link: LinkedDevice
    let isNearby: Bool
    let preview: DevicePreview?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile("laptopcomputer.and.iphone", selected: isNearby, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.name).font(.headline).foregroundStyle(isNearby ? .primary : .secondary)
                    if let preview {
                        Text(Formatters.count(preview.totalBooks, "book")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                StatusPill(isNearby: isNearby)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if let entries = preview?.entries, !entries.isEmpty {
                    ForEach(entries, id: \.id) { entry in
                        cover(entry)
                    }
                } else {
                    ForEach(0..<5, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .aspectRatio(0.68, contentMode: .fit).frame(maxWidth: 52)
                    }
                }
            }
            .opacity(isNearby ? 1 : 0.4)
            ShelfLedge()
            HStack {
                footerText.font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
                if isNearby {
                    Text("Browse").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
            }
        }
        .padding(18)
        .readingRoomCard(radius: 26)
    }

    @ViewBuilder private func cover(_ entry: DevicePreview.Entry) -> some View {
        let face = Color.clear.aspectRatio(0.68, contentMode: .fit)
            .overlay {
                if let img = coverImage(entry) {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    GeneratedCover(title: entry.title, author: entry.author, format: BookFormat(rawValue: entry.format) ?? .txt)
                }
            }
            .hardbackFinish()
            .frame(maxWidth: 52)
        if entry.id == preview?.entries.first?.id && entry.isInProgress {
            OpenBookCover { face }
        } else {
            face
        }
    }

    /// The stored cover, cached by device, book and fetch time: a refetch reuses the same file names.
    private func coverImage(_ entry: DevicePreview.Entry) -> CGImage? {
        guard let preview, let url = DevicePreviewStore.shared.coverURL(deviceID: link.id, entry: entry) else { return nil }
        let key = "devicepreview/\(link.id)/\(entry.id)/\(preview.fetchedAt.timeIntervalSince1970)"
        return CoverCache.shared.image(for: key, data: nil)
            ?? CoverCache.shared.image(for: key, data: try? Data(contentsOf: url))
    }

    private var footerText: Text {
        if !isNearby {
            if let preview {
                return Text("Last seen \(preview.fetchedAt.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary)
            }
            return Text("Not nearby").foregroundStyle(.secondary)
        }
        if let first = preview?.entries.first, first.isInProgress {
            return Text("Reading “\(first.title)” · \(Formatters.percent(first.progress))").foregroundStyle(ReadingRoom.accent)
        }
        return Text(Formatters.count(preview?.totalBooks ?? 0, "book")).foregroundStyle(.secondary)
    }
}

private struct StatusPill: View {
    let isNearby: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(isNearby ? ReadingRoom.positive : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                .shadow(color: isNearby ? ReadingRoom.positive.opacity(0.8) : .clear, radius: 3)
            (isNearby ? Text("Nearby") : Text("Not nearby")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background((isNearby ? ReadingRoom.positive : Color.secondary).opacity(0.14), in: Capsule())
    }
}

struct LocalNetworkDeniedView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Local Network Access Is Off", systemImage: "wifi.exclamationmark")
                .font(.headline)
            Text("Lukusali needs access to the local network to find your other devices nearby. Turn it on in Settings → Privacy & Security → Local Network.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Open Settings") { openURL(Self.settingsURL) }
        }
    }

    private static var settingsURL: URL {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)!
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!
        #endif
    }
}

// MARK: - Linking sheet

/// Shown on both devices while linking: a wait for the other device, the code to compare,
/// a wait for the other device to confirm, then how it ended.
struct LinkingSheet: View {
    @State private var radar = PeerService.shared

    /// Cancels whatever linking is under way here, with no failure note.
    static func cancel(_ radar: PeerService) {
        radar.cancelJoin()
        radar.answerCode(false)
        radar.stopLinking()
        radar.dismissLinkResult()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                content
            }
            .padding(32)
            .frame(minWidth: 320, minHeight: 260)
            .navigationTitle("Link Device")
            .toolbar {
                if radar.linkResult != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { radar.dismissLinkResult() }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { Self.cancel(radar) }
                    }
                    if radar.codePrompt != nil {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Codes Match") { radar.answerCode(true) }
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var content: some View {
        if let result = radar.linkResult {
            switch result {
            case .linked(let name):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.green)
                Text("Linked with \(name)")
                    .font(.headline)
                Text("You can now see the books on \(name) in Devices when both devices are close together.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.orange)
                Text("Linking Failed")
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        } else if let prompt = radar.codePrompt {
            Text("Check that \(prompt.peerName) shows the same code")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("\(prompt.code.prefix(3)) \(prompt.code.suffix(3))")
                .font(.system(size: 48, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .accessibilityLabel(prompt.code.map(String.init).joined(separator: " "))
            Text("Tap Codes Match on both devices. If the codes differ, tap Cancel.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        } else if radar.awaitingPeerConfirmation {
            ProgressView()
            Text("Waiting for \(radar.confirmingPeerName ?? String(localized: "the other device")) to confirm…")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        } else if let name = radar.joiningPeerName {
            ProgressView()
            Text("Connecting to \(name)…")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
            Text("On your other device, open Devices and choose “Link with \(radar.me.name)”.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Another device's library

/// Loads covers one at a time over the browsing session, which the view's task owns.
@Observable
final class RemoteCoverLoader {
    private(set) var images: [String: CGImage] = [:]
    /// Bumped on each attach, so cells that appeared before the session was ready ask again.
    private(set) var generation = 0
    @ObservationIgnored private var session: SecureSession?
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private let gate = SerialGate()

    func attach(_ session: SecureSession) {
        self.session = session
        // Covers that failed over an earlier session may be asked for again.
        requested = Set(images.keys)
        generation += 1
    }

    func detach(_ session: SecureSession) {
        if self.session === session { self.session = nil }
    }

    func load(_ id: String) async {
        guard let session, !requested.contains(id) else { return }
        requested.insert(id)
        await gate.enter()
        let data = try? await RadarClient.cover(session, bookID: id)
        await gate.leave()
        guard let data else { return }
        let image = await Task.detached(priority: .utility) { ImageUtil.cgImage(from: data, maxPixel: 400) }.value
        if let image { images[id] = image }
    }
}

struct DeviceLibraryView: View {
    let peerID: String
    let name: String
    @State private var downloads = RadarDownloads.shared
    @State private var covers = RemoteCoverLoader()
    @State private var books: [RemoteBook]?
    @State private var loadError: String?
    @State private var query = ""
    @State private var localHashes: Set<String> = []
    @Query private var localBooks: [Book]

    private var shown: [RemoteBook] {
        guard let books else { return [] }
        guard !query.isEmpty else { return books }
        return books.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 18, alignment: .top)], spacing: 26) {
                ForEach(shown) { book in
                    RemoteBookCell(book: book,
                                   peerName: name,
                                   cover: covers.images[book.id],
                                   isInLibrary: book.contentHash.map { localHashes.contains($0) } ?? false,
                                   state: downloads.states[book.id],
                                   download: {
                                       downloads.download(book, from: peerID, peerName: name)
                                       // download() skips a book already in the library; show it as such.
                                       refreshLocalHashes()
                                   },
                                   retry: { downloads.retry(book.id) },
                                   dismiss: { downloads.dismiss(book.id) })
                        .task(id: covers.generation) { await covers.load(book.id) }
                }
            }
            .padding()
        }
        .overlay {
            if let loadError {
                ContentUnavailableView("Can’t Open \(name)", systemImage: "wifi.slash", description: Text(loadError))
            } else if books == nil {
                ProgressView()
            } else if books?.isEmpty == true {
                ContentUnavailableView("No Books", systemImage: "books.vertical", description: Text("\(name) has no books yet."))
            }
        }
        .searchable(text: $query, prompt: "Title or author")
        .navigationTitle(name)
        // A finished download adds a book (count) and clears its state; recompute the hashes only then.
        .onChange(of: localBooks.count, initial: true) { refreshLocalHashes() }
        .onChange(of: downloads.states.count) { refreshLocalHashes() }
        .task { await browse() }
    }

    private func refreshLocalHashes() {
        localHashes = Set(localBooks.compactMap(\.contentHash))
    }

    /// Opens the session, lists the books and keeps the session for covers until the view goes away;
    /// it runs again, with a fresh session, when the view comes back.
    private func browse() async {
        loadError = nil
        let session: SecureSession
        do {
            session = try await PeerService.shared.openSession(to: peerID)
        } catch RadarError.notLinked {
            loadError = String(localized: "\(name) no longer has a link to this device. Unlink \(name) here in Settings, then link the two devices again.")
            return
        } catch {
            loadError = Self.unreachableMessage(name)
            return
        }
        defer {
            covers.detach(session)
            Task { await session.close() }
        }
        guard await session.peer.version <= RadarProtocol.version else {
            loadError = String(localized: "\(name) has a newer Lukusali. Update Lukusali on this device to see its books.")
            return
        }
        do {
            books = try await RadarClient.list(session)
        } catch {
            if !Task.isCancelled { loadError = Self.unreachableMessage(name) }
            return
        }
        covers.attach(session)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    private static func unreachableMessage(_ name: String) -> String {
        String(localized: "Keep both devices close together with Lukusali open. If you unlinked this device on \(name), unlink it here too and link again.")
    }
}

struct RemoteBookCell: View {
    let book: RemoteBook
    let peerName: String
    let cover: CGImage?
    let isInLibrary: Bool
    let state: RadarDownloads.State?
    let download: () -> Void
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(0.68, contentMode: .fit)
                .overlay {
                    if let cover {
                        Image(decorative: cover, scale: 1).resizable().scaledToFill()
                    } else {
                        GeneratedCover(title: book.title, author: book.author, format: BookFormat(rawValue: book.format) ?? .txt)
                    }
                }
                .hardbackFinish()
                .accessibilityHidden(true)
            Text(book.title).font(.footnote.weight(.semibold)).lineLimit(2)
            Text(book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            status
        }
    }

    @ViewBuilder private var status: some View {
        if isInLibrary {
            Label("In Library", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        } else {
            switch state {
            case .downloading(let fraction):
                ProgressView(value: fraction)
            case .paused:
                HStack(alignment: .firstTextBaseline) {
                    Label("Waiting for \(peerName)", systemImage: "pause.circle")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    // Resumes on its own when the device comes back; this tries again now.
                    Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                        .labelStyle(.iconOnly)
                        .accessibilityLabel(Text("Try downloading \(book.title) again"))
                }
                .font(.caption)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 4) {
                    Text(message).font(.caption2).foregroundStyle(.red)
                    HStack {
                        Button("Try Again", action: retry)
                            .accessibilityLabel(Text("Try downloading \(book.title) again"))
                        Button("Dismiss", systemImage: "xmark", action: dismiss)
                            .labelStyle(.iconOnly)
                            .accessibilityLabel(Text("Dismiss \(book.title)"))
                    }
                    .font(.caption)
                }
            case nil:
                Button("Download", systemImage: "arrow.down.circle", action: download).font(.caption)
            }
        }
    }
}
