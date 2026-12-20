import Foundation
import Network
import RadarKit

/// Finds linked devices nearby (Bonjour over Bluetooth and peer-to-peer Wi-Fi), answers them and links new ones.
@Observable
final class PeerService {
    static let shared = PeerService()

    struct NearbyPeer: Identifiable, Equatable {
        let id: String
        let name: String
        let endpoint: NWEndpoint
        let isLinking: Bool
    }

    /// The code both devices show while linking; the person compares them and answers on each device.
    struct CodePrompt: Equatable {
        let code: String
        let peerName: String
    }

    private(set) var nearby: [NearbyPeer] = []
    private(set) var linked: [LinkedDevice] = []
    private(set) var isLinking = false
    private(set) var codePrompt: CodePrompt?
    private(set) var localNetworkDenied = false

    @ObservationIgnored let me: DeviceInfo
    @ObservationIgnored private let store: any LinkedDeviceStore
    @ObservationIgnored private let provider: any RadarLibraryProvider
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    /// The prompt on screen and the linking flow waiting for its answer. The ID lets a cancelled flow
    /// dismiss only its own prompt.
    @ObservationIgnored private var codeAnswer: (id: UUID, continuation: CheckedContinuation<Bool, Never>)?
    @ObservationIgnored private var isHostingLink = false

    init(store: any LinkedDeviceStore = KeychainLinkedDeviceStore(),
         provider: any RadarLibraryProvider = LibraryRadarProvider()) {
        self.me = DeviceInfo.current
        self.store = store
        self.provider = provider
        self.linked = store.all()
    }

    private static func parameters() -> NWParameters {
        // Keepalive notices a peer that walked away without closing the connection.
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    // MARK: Lifecycle

    func start() {
        guard listener == nil else { return }
        linked = store.all()
        startListener()
        startBrowser()
    }

    /// Starts at launch only for people who already use the radar, so that no one else sees the network prompt.
    func startIfLinked() {
        if !linked.isEmpty { start() }
    }

    func stop() {
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
        nearby = []
    }

    /// iOS stops listeners in the background; start again when the app comes back.
    func refresh() {
        guard listener != nil else { return }
        stop()
        start()
    }

    private func restartLater() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            refresh()
        }
    }

    // MARK: Advertising and accepting

    private func advertisedService() -> NWListener.Service {
        var txt = NWTXTRecord()
        txt["id"] = me.id
        txt["name"] = me.name
        txt["v"] = "\(RadarProtocol.version)"
        if isLinking { txt["link"] = "1" }
        return NWListener.Service(name: me.id, type: RadarProtocol.serviceType, txtRecord: txt)
    }

    private func startListener() {
        guard let listener = try? NWListener(using: Self.parameters()) else { return }
        listener.service = advertisedService()
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                if let self { self.accept(connection) } else { connection.cancel() }
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                if case .failed = state { self?.restartLater() }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func accept(_ connection: NWConnection) {
        let transport = NWTransport(connection)
        let store = store
        let me = me
        let provider = provider
        Task {
            do {
                try await transport.start()
                // A peer that connects and says nothing is hung up on instead of holding the connection open.
                let watchdog = Task {
                    try await Task.sleep(for: .seconds(10))
                    await transport.close()
                }
                let first: RadarMessage
                do {
                    first = try await transport.receiveMessage()
                    watchdog.cancel()
                } catch {
                    watchdog.cancel()
                    throw error
                }
                switch first {
                case .pairHello(let joiner, let commitment):
                    // One linking attempt at a time, and only while this device is showing Link Device.
                    guard isLinking, !isHostingLink else {
                        await transport.close()
                        return
                    }
                    isHostingLink = true
                    defer { isHostingLink = false }
                    let device = try await PairingFlow.host(over: transport, me: me, joiner: joiner, commitment: commitment) { code, peer in
                        await self.confirm(code: code, peerName: peer.name, onlyWhileLinking: true)
                    }
                    await transport.close()
                    try store.save(device)
                    linked = store.all()
                    stopLinking()
                case .hello(let client, let nonce):
                    // On success the session owns the transport; serve closes it when the peer is done.
                    let session = try await Handshake.accept(over: transport, me: me, client: client, clientNonce: nonce) { id in
                        store.all().first { $0.id == id }
                    }
                    await RadarServer.serve(session, provider: provider)
                default:
                    await transport.close()
                }
            } catch {
                await transport.close()
            }
        }
    }

    /// Shows the code and waits until the person taps Codes Match (true) or Cancel (false).
    /// A newer prompt, stopLinking or cancelling the waiting task answers false. The continuation is resumed exactly
    /// once: whoever takes it out of `codeAnswer` resumes it.
    private func confirm(code: String, peerName: String, onlyWhileLinking: Bool = false) async -> Bool {
        if onlyWhileLinking && !isLinking { return false }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let previous = codeAnswer {
                    codeAnswer = nil
                    previous.continuation.resume(returning: false)
                }
                codeAnswer = (id, continuation)
                codePrompt = CodePrompt(code: code, peerName: peerName)
            }
        } onCancel: {
            Task { @MainActor in self.finishPrompt(id, answer: false) }
        }
    }

    /// Answers the prompt on screen, or only the prompt with `id` if given.
    private func finishPrompt(_ id: UUID?, answer: Bool) {
        guard let pending = codeAnswer, id == nil || pending.id == id else { return }
        codeAnswer = nil
        codePrompt = nil
        pending.continuation.resume(returning: answer)
    }

    func answerCode(_ match: Bool) {
        finishPrompt(nil, answer: match)
    }

    // MARK: Browsing

    private func startBrowser() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: RadarProtocol.serviceType, domain: nil), using: Self.parameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.update(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.browserChanged(state) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var byID: [String: NearbyPeer] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata, let id = txt["id"], id != me.id else { continue }
            // The same device can show up on several interfaces; keep one entry per device.
            if byID[id] == nil {
                byID[id] = NearbyPeer(id: id, name: txt["name"] ?? "Lukusali", endpoint: result.endpoint, isLinking: txt["link"] == "1")
            }
        }
        nearby = byID.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        RadarDownloads.shared.peersChanged(nearbyIDs: Set(byID.keys))
    }

    private func browserChanged(_ state: NWBrowser.State) {
        // -65570 is kDNSServiceErr_PolicyDenied: the person turned off Local Network access.
        switch state {
        case .waiting(.dns(-65570)), .failed(.dns(-65570)):
            localNetworkDenied = true
        case .ready:
            localNetworkDenied = false
        default:
            break
        }
        if case .failed = state { restartLater() }
    }

    // MARK: Linking

    func startLinking() {
        start()
        isLinking = true
        listener?.service = advertisedService()
    }

    func stopLinking() {
        isLinking = false
        answerCode(false)
        listener?.service = advertisedService()
    }

    /// Links with a device that is waiting in Link Device. Both devices show the same code for the person to compare.
    /// PairingFlow closes the transport on any error; a prompt it opened is always answered before it returns,
    /// and cancelling this task answers it with false.
    func link(with peer: NearbyPeer) async throws {
        let transport = NWTransport(NWConnection(to: peer.endpoint, using: Self.parameters()))
        do {
            try await transport.start()
        } catch {
            await transport.close()
            throw error
        }
        let device = try await PairingFlow.join(over: transport, me: me) { code, host in
            await self.confirm(code: code, peerName: host.name)
        }
        await transport.close()
        try store.save(device)
        linked = store.all()
    }

    func unlink(_ id: String) {
        try? store.remove(id: id)
        linked = store.all()
    }

    // MARK: Sessions

    /// An encrypted session with a linked device that is nearby. The caller closes it.
    func openSession(to peerID: String) async throws -> SecureSession {
        guard let peer = nearby.first(where: { $0.id == peerID }) else { throw RadarError.closed }
        guard let link = linked.first(where: { $0.id == peerID }) else { throw RadarError.notLinked }
        let transport = NWTransport(NWConnection(to: peer.endpoint, using: Self.parameters()))
        do {
            try await transport.start()
        } catch {
            await transport.close()
            throw error
        }
        return try await Handshake.connect(over: transport, me: me, link: link)
    }
}
