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
    @State private var errorMessage: String?

    var body: some View {
        List {
            if radar.localNetworkDenied {
                Section { LocalNetworkDeniedView() }
            }
            Section("My Devices") {
                if radar.linked.isEmpty {
                    Text("No linked devices yet. Open Lukusali on your other device, keep both close together and tap Link Device on one of them.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(radar.linked) { link in
                    let isNearby = radar.nearby.contains { $0.id == link.id }
                    NavigationLink {
                        DeviceLibraryView(peerID: link.id, name: link.name)
                    } label: {
                        DeviceRow(name: link.name, isNearby: isNearby)
                    }
                    .disabled(!isNearby)
                    .contextMenu {
                        Button("Unlink", systemImage: "link.badge.minus", role: .destructive) { radar.unlink(link.id) }
                    }
                    .swipeActions {
                        Button("Unlink", role: .destructive) { radar.unlink(link.id) }
                    }
                }
            }
            let ready = radar.nearby.filter { peer in peer.isLinking && !radar.linked.contains { $0.id == peer.id } }
            if !ready.isEmpty {
                Section("Ready to Link") {
                    ForEach(ready) { peer in
                        Button { join(peer) } label: { Label("Link with \(peer.name)", systemImage: "link") }
                    }
                }
            }
        }
        .navigationTitle("Devices")
        .toolbar {
            ToolbarItem {
                Button { radar.startLinking() } label: { Label("Link Device", systemImage: "plus") }
            }
        }
        .sheet(isPresented: Binding(get: { radar.isLinking || radar.codePrompt != nil },
                                    set: { if !$0 { radar.stopLinking(); radar.answerCode(false) } })) {
            LinkingSheet()
        }
        .alert("Linking Failed", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear { radar.start() }
    }

    private func join(_ peer: PeerService.NearbyPeer) {
        Task {
            do {
                try await radar.link(with: peer)
            } catch RadarError.cancelled {
                errorMessage = String(localized: "Linking was cancelled. If the codes did not match, someone else may have tried to link. Start again on \(peer.name).")
            } catch {
                errorMessage = String(localized: "Could not link with \(peer.name). Keep both devices close together and try again.")
            }
        }
    }
}

struct DeviceRow: View {
    let name: String
    let isNearby: Bool

    var body: some View {
        HStack {
            Label(name, systemImage: "laptopcomputer.and.iphone")
            Spacer()
            Circle()
                .fill(isNearby ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)
            (isNearby ? Text("Nearby") : Text("Not nearby"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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

/// Shown on both devices while linking: first a wait for the other device, then the code to compare.
struct LinkingSheet: View {
    @State private var radar = PeerService.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let prompt = radar.codePrompt {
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
                } else {
                    ProgressView()
                    Text("On your other device, open Devices and choose “Link with \(radar.me.name)”.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(32)
            .frame(minWidth: 320, minHeight: 260)
            .navigationTitle("Link Device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        radar.answerCode(false)
                        radar.stopLinking()
                    }
                }
                if radar.codePrompt != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Codes Match") { radar.answerCode(true) }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

// MARK: - Another device's library

/// Loads covers one at a time over the browsing session.
@Observable
final class RemoteCoverLoader {
    private(set) var images: [String: CGImage] = [:]
    @ObservationIgnored private var session: SecureSession?
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private let gate = SerialGate()

    /// Takes ownership of the session. Returns false, closing it, if the view has already gone away.
    func attach(_ session: SecureSession) async -> Bool {
        guard !isClosed else {
            await session.close()
            return false
        }
        self.session = session
        return true
    }

    func load(_ id: String) async {
        guard let session, !requested.contains(id) else { return }
        requested.insert(id)
        await gate.enter()
        let data = try? await RadarClient.cover(session, bookID: id)
        await gate.leave()
        if let data, let image = ImageUtil.cgImage(from: data, maxPixel: 400) {
            images[id] = image
        }
    }

    func close() async {
        isClosed = true
        let session = session
        self.session = nil
        await session?.close()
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
    @Query private var localBooks: [Book]

    private var shown: [RemoteBook] {
        guard let books else { return [] }
        guard !query.isEmpty else { return books }
        return books.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let local = Set(localBooks.compactMap(\.contentHash))
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 18, alignment: .top)], spacing: 26) {
                ForEach(shown) { book in
                    RemoteBookCell(book: book,
                                   peerName: name,
                                   cover: covers.images[book.id],
                                   isInLibrary: book.contentHash.map { local.contains($0) } ?? false,
                                   state: downloads.states[book.id],
                                   download: { downloads.download(book, from: peerID, peerName: name) },
                                   retry: { downloads.retry(book.id) },
                                   dismiss: { downloads.dismiss(book.id) })
                        .task { await covers.load(book.id) }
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
        .task { await load() }
        .onDisappear { Task { await covers.close() } }
    }

    private func load() async {
        do {
            let session = try await PeerService.shared.openSession(to: peerID)
            guard await session.peer.version <= RadarProtocol.version else {
                await session.close()
                loadError = String(localized: "\(name) has a newer Lukusali. Update Lukusali on this device to see its books.")
                return
            }
            let list: [RemoteBook]
            do {
                list = try await RadarClient.list(session)
            } catch {
                await session.close()
                throw error
            }
            guard await covers.attach(session) else { return }
            books = list
        } catch {
            loadError = String(localized: "Keep both devices close together with Lukusali open. If you unlinked this device on \(name), unlink it here too and link again.")
        }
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
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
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
                }
                .font(.caption)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 4) {
                    Text(message).font(.caption2).foregroundStyle(.red)
                    HStack {
                        Button("Try Again", action: retry)
                        Button("Dismiss", systemImage: "xmark", action: dismiss)
                            .labelStyle(.iconOnly)
                    }
                    .font(.caption)
                }
            case nil:
                Button("Download", systemImage: "arrow.down.circle", action: download).font(.caption)
            }
        }
    }
}
