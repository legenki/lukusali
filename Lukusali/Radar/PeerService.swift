import Foundation
import Network
import RadarKit

/// Finds linked devices nearby (Bonjour over Wi-Fi and peer-to-peer Wi-Fi), answers them and links new ones.
///
/// Privacy: this device advertises itself only while it is linking or has at least one linked device. The service
/// instance name is random per launch; the device name is in the TXT record only while linking. The `id` TXT key
/// is always there, so linked devices can recognize each other.
@Observable
final class PeerService {
    static let shared = PeerService()

    struct NearbyPeer: Identifiable, Equatable {
        let id: String
        let name: String
        /// The preferred endpoint, first of `endpoints`.
        let endpoint: NWEndpoint
        /// Every endpoint known for this device, preferred first; a stale one can sit next to the live one.
        let endpoints: [NWEndpoint]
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
    /// The device this one is joining (`startJoin(to:)`), until the join ends or is cancelled here.
    private(set) var joiningPeerName: String?
    /// True after the person tapped Codes Match, until the other device answers or linking ends.
    private(set) var awaitingPeerConfirmation = false
    /// The device named in the last code prompt, for the "waiting to confirm" text.
    private(set) var confirmingPeerName: String?
    /// How the last linking attempt ended, shown until the person dismisses it. Not set when they cancelled here.
    private(set) var linkResult: LinkResult?
    /// Each linked device's remembered first five books, by device id.
    private(set) var previews: [String: DevicePreview] = [:]
    /// The running preview fetch per device; the token tells a finished task whether it is still the current one.
    @ObservationIgnored private var previewTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    /// When each device's last preview fetch started, successful or not, so a failing device is not retried
    /// on every browse update.
    @ObservationIgnored private var lastPreviewAttempt: [String: Date] = [:]
    /// Devices whose stored preview has already been read from disk.
    @ObservationIgnored private var loadedPreviewIDs: Set<String> = []

    enum LinkResult: Equatable {
        case linked(String)
        case failed(String)
    }

    /// True while any linking UI should be on screen.
    var showsLinking: Bool {
        isLinking || codePrompt != nil || joiningPeerName != nil || awaitingPeerConfirmation || linkResult != nil
    }

    @ObservationIgnored let me: DeviceInfo
    @ObservationIgnored private let store: any LinkedDeviceStore
    @ObservationIgnored private let provider: any RadarLibraryProvider
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    /// The prompt on screen and the linking flow waiting for its answer. The ID lets a cancelled flow
    /// dismiss only its own prompt.
    @ObservationIgnored private var codeAnswer: (id: UUID, continuation: CheckedContinuation<Bool, Never>)?
    /// The linking attempt this device is hosting, if any.
    @ObservationIgnored private var hosting: HostingAttempt?
    private var isHostingLink: Bool { hosting != nil }
    /// Joins in progress (`link(with:)`); while any runs, incoming linking requests are refused.
    @ObservationIgnored private var joinsInProgress = 0
    /// The join started by `startJoin(to:)`. The ID lets a cancelled join finish without touching newer state.
    @ObservationIgnored private var joinTask: (id: UUID, task: Task<Void, Never>)?
    /// The connection of that join, closed by `cancelJoin()`.
    @ObservationIgnored private var joinTransport: (id: UUID, transport: NWTransport)?
    /// Sessions this device is serving, by client device id, so unlinking or stopping can hang up on them.
    @ObservationIgnored private var servedSessions: [String: [SecureSession]] = [:]
    /// Accepted connections that have not yet said who they are.
    @ObservationIgnored private var pendingAccepts = 0
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var restartDelay = PeerService.initialRestartDelay
    /// Devices screens on display. While one shows, the browser runs so that devices in Link Device appear.
    @ObservationIgnored private var devicesScreens = 0
    /// The Bonjour instance name: random, kept for this installation, so it says nothing about this device
    /// and a stale record from an earlier launch is replaced rather than left next to the live one.
    @ObservationIgnored private let serviceName = DeviceInfo.serviceInstanceName
    /// The linking state the listener's service was last set for; the service is set again only when it changes,
    /// since every change re-registers it and the device can blink out on its peers.
    @ObservationIgnored private var advertisedLinking: Bool?

    private static let maxPendingAccepts = 8
    private static let maxSessionsPerDevice = 4
    private static let maxSessions = 16
    /// A served session that sends no valid sealed request in this time is closed.
    private static let firstRequestTimeout: Duration = .seconds(15)
    private static let initialRestartDelay = 2
    private static let maxRestartDelay = 60

    /// A hosted linking attempt: its connection, the flow running over it and the deadline that ends it.
    private final class HostingAttempt {
        let transport: NWTransport
        var flow: Task<LinkedDevice, any Error>?
        var deadline: Task<Void, Never>?

        init(transport: NWTransport) {
            self.transport = transport
        }
    }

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
        // A peer that is gone is noticed after about 25 seconds, so its sessions stop counting toward the cap.
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    // MARK: Lifecycle

    /// Advertising and answering: only while linking or linked to at least one device.
    private var wantsListener: Bool { isLinking || !linked.isEmpty }
    /// Browsing: also while a Devices screen shows, so that a device in Link Device can be joined from here.
    private var wantsBrowser: Bool { wantsListener || devicesScreens > 0 }

    /// Starts or stops the listener and the browser to match `wantsListener` and `wantsBrowser`,
    /// and keeps the advertised TXT record up to date.
    private func updateNetworking() {
        if wantsListener {
            if let listener {
                if advertisedLinking != isLinking {
                    listener.service = advertisedService()
                    advertisedLinking = isLinking
                }
            } else {
                startListener()
            }
        } else if let listener {
            listener.cancel()
            self.listener = nil
        }
        if wantsBrowser {
            if browser == nil { startBrowser() }
        } else if let browser {
            browser.cancel()
            self.browser = nil
            nearby = []
            RadarDownloads.shared.peersChanged(nearbyIDs: [])
        }
        if listener == nil && browser == nil {
            restartTask?.cancel()
            restartTask = nil
            restartDelay = Self.initialRestartDelay
        }
    }

    /// At launch: starts only for people who already use the radar, so that no one else sees the network prompt
    /// and nothing is advertised for them.
    func startIfLinked() {
        linked = store.all()
        updateNetworking()
    }

    /// A Devices screen appeared: browse, so that devices showing Link Device can be joined.
    func devicesScreenAppeared() {
        devicesScreens += 1
        linked = store.all()
        updateNetworking()
        refreshPreviews(screenReopened: true)
    }

    /// A Devices screen went away: stop browsing unless linking or linked.
    func devicesScreenDisappeared() {
        devicesScreens = max(devicesScreens - 1, 0)
        updateNetworking()
    }

    /// A new link was saved: advertise for it and fill in the content hashes the radar uses.
    private func didLink() {
        linked = store.all()
        updateNetworking()
        Task { await LibraryStore.shared.indexContentHashes() }
    }

    /// Stops finding and answering devices: ends linking, hangs up on served sessions and dismisses the code prompt.
    func stop() {
        restartTask?.cancel()
        restartTask = nil
        restartDelay = Self.initialRestartDelay
        stopNetworking()
        isLinking = false
        cancelJoin()
        answerCode(false)
        awaitingPeerConfirmation = false
        if let hosting { endHosting(hosting) }
        let sessions = servedSessions.values.flatMap { $0 }
        servedSessions = [:]
        for session in sessions {
            Task { await session.close() }
        }
    }

    /// Cancels the listener and browser only; linking and served sessions carry on.
    private func stopNetworking() {
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
        nearby = []
        RadarDownloads.shared.peersChanged(nearbyIDs: [])
    }

    /// iOS stops listeners in the background; start again when the app comes back.
    func refresh() {
        guard listener != nil || browser != nil else { return }
        stopNetworking()
        updateNetworking()
    }

    /// Restarts after a failure, waiting 2, 4, 8 ... up to 60 seconds between attempts.
    private func restartLater() {
        guard restartTask == nil else { return }
        let delay = restartDelay
        restartDelay = min(delay * 2, Self.maxRestartDelay)
        restartTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            self.restartTask = nil
            self.refresh()
        }
    }

    private func networkReady() {
        restartDelay = Self.initialRestartDelay
    }

    /// A task that closes `transport` after `delay` unless it is cancelled first.
    private func closeAfter(_ delay: Duration, _ transport: NWTransport) -> Task<Void, Never> {
        Task {
            do { try await Task.sleep(for: delay) } catch { return }
            await transport.close()
        }
    }

    // MARK: Advertising and accepting

    private func advertisedService() -> NWListener.Service {
        var txt = NWTXTRecord()
        // Linked devices find each other by this ID; it is random and says nothing about the person.
        txt["id"] = me.id
        txt["v"] = "\(RadarProtocol.version)"
        // The name is shown only to devices nearby while this one is linking.
        if isLinking {
            txt["name"] = me.name
            txt["link"] = "1"
        }
        return NWListener.Service(name: serviceName, type: RadarProtocol.serviceType, txtRecord: txt)
    }

    private func startListener() {
        guard let listener = try? NWListener(using: Self.parameters()) else { return }
        listener.service = advertisedService()
        advertisedLinking = isLinking
        listener.newConnectionHandler = { [weak self, weak listener] connection in
            let source = listener
            Task { @MainActor in
                // A connection to a listener that was replaced or stopped is not answered.
                if let self, let source, self.listener === source { self.accept(connection) } else { connection.cancel() }
            }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            let source = listener
            Task { @MainActor in
                guard let self, let source, self.listener === source else { return }
                switch state {
                case .ready: self.networkReady()
                case .failed: self.restartLater()
                default: break
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func accept(_ connection: NWConnection) {
        // Connections that have not said who they are yet are capped, so a flood cannot pile them up.
        guard pendingAccepts < Self.maxPendingAccepts else {
            connection.cancel()
            return
        }
        pendingAccepts += 1
        let transport = NWTransport(connection)
        Task {
            let first: RadarMessage?
            do {
                try await transport.start()
                // A peer that connects and says nothing is hung up on instead of holding the connection open.
                let watchdog = closeAfter(.seconds(10), transport)
                defer { watchdog.cancel() }
                first = try await transport.receiveMessage()
            } catch {
                first = nil
            }
            pendingAccepts -= 1
            guard let first else {
                await transport.close()
                return
            }
            do {
                switch first {
                case .pairHello(let joiner, let commitment):
                    try await host(over: transport, joiner: joiner, commitment: commitment)
                case .hello(let client, let nonce):
                    try await serve(over: transport, client: client, nonce: nonce)
                default:
                    await transport.close()
                }
            } catch {
                await transport.close()
            }
        }
    }

    /// Hosts a linking attempt started by `joiner`. The joiner has 30 seconds to reach the code prompt; once it shows,
    /// the attempt ends if it has not finished within 2 minutes.
    private func host(over transport: NWTransport, joiner: DeviceInfo, commitment: Data) async throws {
        // One linking attempt at a time, only while this device is showing Link Device, and never while
        // the person is linking from here to another device.
        guard isLinking, hosting == nil, joinsInProgress == 0, joiner.id != me.id else {
            await transport.close()
            return
        }
        let attempt = HostingAttempt(transport: transport)
        hosting = attempt
        defer {
            attempt.deadline?.cancel()
            if hosting === attempt { hosting = nil }
        }
        armDeadline(for: attempt, after: .seconds(30))
        let me = me
        let flow = Task {
            try await PairingFlow.host(over: transport, me: me, joiner: joiner, commitment: commitment,
                                       save: { device in try await self.saveHostedLink(device, attempt: attempt) },
                                       undo: { device in await self.forgetLink(device.id) }) { code, peer in
                await self.hostReachedPrompt(attempt)
                return await self.confirm(code: code, peerName: peer.name, onlyWhileLinking: true)
            }
        }
        attempt.flow = flow
        let device: LinkedDevice
        do {
            device = try await flow.value
        } catch {
            // Only an attempt the person confirmed here and did not cancel here gets a failure note.
            if awaitingPeerConfirmation && hosting === attempt {
                awaitingPeerConfirmation = false
                linkResult = .failed(Self.failureMessage(error, peerName: joiner.name))
            }
            throw error
        }
        await transport.close()
        guard hosting === attempt else {
            // Ended here after both sides saved: do not keep a link the person no longer expects.
            forgetLink(device.id)
            throw RadarError.cancelled
        }
        hosting = nil
        awaitingPeerConfirmation = false
        linkResult = .linked(device.name)
        didLink()
        stopLinking()
    }

    /// Stores a link the person confirmed here, unless the attempt was ended meanwhile.
    private func saveHostedLink(_ device: LinkedDevice, attempt: HostingAttempt) throws {
        guard hosting === attempt else { throw RadarError.cancelled }
        try store.save(device)
        linked = store.all()
    }

    /// Takes back a link stored during linking when the other device could not store its side.
    private func forgetLink(_ id: String) {
        try? store.remove(id: id)
        linked = store.all()
    }

    static func failureMessage(_ error: any Error, peerName: String) -> String {
        if case RadarError.peer(.failed, _) = error {
            return String(localized: "\(peerName) could not save the link. Check the message there and try again.")
        }
        if let keychain = error as? KeychainError, keychain.status == errSecMissingEntitlement {
            return String(localized: "This build can't store link keys because it isn't signed with a development team.")
        }
        if case RadarError.cancelled = error {
            return String(localized: "Linking was cancelled. If the codes did not match, someone else may have tried to link. Start again on \(peerName).")
        }
        return String(localized: "Could not link with \(peerName). Keep both devices close together and try again.")
    }

    private func hostReachedPrompt(_ attempt: HostingAttempt) {
        guard hosting === attempt else { return }
        armDeadline(for: attempt, after: .seconds(120))
    }

    private func armDeadline(for attempt: HostingAttempt, after delay: Duration) {
        attempt.deadline?.cancel()
        attempt.deadline = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.endHosting(attempt)
        }
    }

    /// Ends a hosted attempt: cancelling the flow dismisses its prompt, closing the transport fails its receives.
    private func endHosting(_ attempt: HostingAttempt) {
        if hosting === attempt, awaitingPeerConfirmation {
            awaitingPeerConfirmation = false
            linkResult = .failed(Self.failureMessage(RadarError.cancelled, peerName: confirmingPeerName ?? ""))
        }
        attempt.deadline?.cancel()
        attempt.flow?.cancel()
        if hosting === attempt { hosting = nil }
        let transport = attempt.transport
        Task { await transport.close() }
    }

    /// Answers a linked device's requests until it hangs up, is unlinked or the service stops.
    private func serve(over transport: NWTransport, client: DeviceInfo, nonce: Data) async throws {
        let store = store
        // On success the session owns the transport; serve closes it when the peer is done.
        let session = try await Handshake.accept(over: transport, me: me, client: client, clientNonce: nonce) { id in
            store.all().first { $0.id == id }
        }
        // Unlinked or stopped during the greeting, or too many sessions open already: a device that only claims
        // a linked ID could otherwise open connections until this one runs out of memory.
        guard listener != nil, linked.contains(where: { $0.id == client.id }) else {
            await session.close()
            return
        }
        let total = servedSessions.values.reduce(0) { $0 + $1.count }
        guard (servedSessions[client.id]?.count ?? 0) < Self.maxSessionsPerDevice, total < Self.maxSessions else {
            // The client pauses on busy and tries again when one of its downloads ends.
            try? await session.send(.error(code: .busy, message: ""))
            await session.close()
            return
        }
        servedSessions[client.id, default: []].append(session)
        await RadarServer.serve(session, provider: provider, firstRequestTimeout: Self.firstRequestTimeout)
        servedSessions[client.id]?.removeAll { $0 === session }
        if servedSessions[client.id]?.isEmpty == true { servedSessions[client.id] = nil }
    }

    /// Shows the code and waits until the person taps Codes Match (true) or Cancel (false).
    /// A newer prompt, stopLinking or cancelling the waiting task answers false. The continuation is resumed exactly
    /// once: whoever takes it out of `codeAnswer` resumes it.
    private func confirm(code: String, peerName: String, onlyWhileLinking: Bool = false) async -> Bool {
        if onlyWhileLinking && !isLinking { return false }
        if Task.isCancelled { return false }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let previous = codeAnswer {
                    codeAnswer = nil
                    previous.continuation.resume(returning: false)
                }
                codeAnswer = (id, continuation)
                codePrompt = CodePrompt(code: code, peerName: peerName)
                confirmingPeerName = peerName
                awaitingPeerConfirmation = false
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
        if match && codeAnswer != nil { awaitingPeerConfirmation = true }
        finishPrompt(nil, answer: match)
    }

    /// Clears the note about how the last linking attempt ended.
    func dismissLinkResult() {
        linkResult = nil
    }

    // MARK: Browsing

    private func startBrowser() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: RadarProtocol.serviceType, domain: nil), using: Self.parameters())
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            let source = browser
            Task { @MainActor in
                guard let self, let source, self.browser === source else { return }
                self.update(results)
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            let source = browser
            Task { @MainActor in
                guard let self, let source, self.browser === source else { return }
                self.browserChanged(state)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var byID: [String: NearbyPeer] = [:]
        for result in results {
            guard case .bonjour(let txt) = result.metadata, let id = txt["id"], id != me.id else { continue }
            // Only a device that is linking sends its name; linked devices are shown by the name saved with the link.
            let candidate = NearbyPeer(id: id, name: txt["name"] ?? "Lukusali", endpoint: result.endpoint,
                                       endpoints: [result.endpoint], isLinking: txt["link"] == "1")
            // The same device can show up on several interfaces; keep one entry per device, chosen the same way
            // every time, and show it as linking if any of its entries says so.
            guard let current = byID[id] else {
                byID[id] = candidate
                continue
            }
            let isLinking = current.isLinking || candidate.isLinking
            let kept = Self.prefers(candidate.endpoint, over: current.endpoint) ? candidate : current
            // The name comes from an entry that is linking, if any: only those carry one.
            let named = candidate.isLinking && !current.isLinking ? candidate : (current.isLinking ? current : kept)
            // All endpoints are kept, preferred first, so openSession can fall back from a stale one.
            let endpoints = (current.endpoints + candidate.endpoints).sorted { Self.prefers($0, over: $1) }
            byID[id] = NearbyPeer(id: id, name: named.name, endpoint: endpoints[0], endpoints: endpoints, isLinking: isLinking)
        }
        nearby = byID.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        RadarDownloads.shared.peersChanged(nearbyIDs: Set(byID.keys))
        if devicesScreens > 0 { refreshPreviews(screenReopened: false) }
    }

    /// An endpoint not tied to one interface wins; otherwise the smallest description, so the choice is stable.
    private static func prefers(_ a: NWEndpoint, over b: NWEndpoint) -> Bool {
        let aAny = isInterfaceFree(a), bAny = isInterfaceFree(b)
        if aAny != bAny { return aAny }
        return a.debugDescription < b.debugDescription
    }

    private static func isInterfaceFree(_ endpoint: NWEndpoint) -> Bool {
        if case .service(_, _, _, let interface) = endpoint { return interface == nil }
        return false
    }

    private func browserChanged(_ state: NWBrowser.State) {
        // -65570 is kDNSServiceErr_PolicyDenied: the person turned off Local Network access.
        switch state {
        case .waiting(.dns(-65570)), .failed(.dns(-65570)):
            localNetworkDenied = true
        case .ready:
            localNetworkDenied = false
            networkReady()
        default:
            break
        }
        if case .failed = state { restartLater() }
    }

    // MARK: Linking

    func startLinking() {
        linkResult = nil
        linked = store.all()
        isLinking = true
        updateNetworking()
    }

    func stopLinking() {
        isLinking = false
        answerCode(false)
        // Stopped here: no failure note for the hosted attempt.
        awaitingPeerConfirmation = false
        if let hosting { endHosting(hosting) }
        updateNetworking()
    }

    /// Joins `peer` in the background, keeping `joiningPeerName` and `linkResult` up to date. One join at a time.
    func startJoin(to peer: NearbyPeer) {
        guard joinTask == nil else { return }
        let id = UUID()
        linkResult = nil
        joiningPeerName = peer.name
        let task = Task {
            let result: LinkResult
            do {
                try await link(with: peer, joinID: id)
                result = .linked(peer.name)
            } catch {
                result = .failed(Self.failureMessage(error, peerName: peer.name))
            }
            // A join cancelled here has already cleared its state and shows no note.
            guard joinTask?.id == id else { return }
            joinTask = nil
            joiningPeerName = nil
            awaitingPeerConfirmation = false
            linkResult = result
        }
        joinTask = (id, task)
    }

    /// Cancels the join started here; its prompt is answered with false and no note is shown.
    func cancelJoin() {
        guard let join = joinTask else { return }
        joinTask = nil
        joiningPeerName = nil
        awaitingPeerConfirmation = false
        join.task.cancel()
        if let joined = joinTransport, joined.id == join.id {
            joinTransport = nil
            let transport = joined.transport
            Task { await transport.close() }
        }
        answerCode(false)
    }

    /// Links with a device that is waiting in Link Device. Both devices show the same code for the person to compare.
    /// PairingFlow closes the transport on any error; a prompt it opened is always answered before it returns,
    /// and cancelling this task answers it with false. If the code has not appeared 30 seconds after connecting,
    /// the attempt is abandoned.
    func link(with peer: NearbyPeer) async throws {
        try await link(with: peer, joinID: nil)
    }

    /// `joinID` ties the transport to the join started by `startJoin(to:)`, so `cancelJoin()` can close it at once:
    /// NW receives do not notice task cancellation.
    private func link(with peer: NearbyPeer, joinID: UUID?) async throws {
        joinsInProgress += 1
        defer { joinsInProgress -= 1 }
        let transport = NWTransport(NWConnection(to: peer.endpoint, using: Self.parameters()))
        if let joinID {
            guard joinTask?.id == joinID else {
                await transport.close()
                throw RadarError.cancelled
            }
            joinTransport = (joinID, transport)
        }
        defer { if let joinID, joinTransport?.id == joinID { joinTransport = nil } }
        // Armed before connecting, so a connection that never gets going is closed too.
        let watchdog = closeAfter(.seconds(30), transport)
        defer { watchdog.cancel() }
        do {
            try await transport.start()
        } catch {
            await transport.close()
            throw error
        }
        _ = try await PairingFlow.join(over: transport, me: me,
                                       save: { device in try await self.saveJoinedLink(device) },
                                       undo: { device in await self.forgetLink(device.id) }) { code, host in
            watchdog.cancel()
            return await self.confirm(code: code, peerName: host.name)
        }
        await transport.close()
        didLink()
    }

    /// Stores a link this device joined, unless the person cancelled after Codes Match.
    private func saveJoinedLink(_ device: LinkedDevice) throws {
        try Task.checkCancellation()
        try store.save(device)
        linked = store.all()
    }

    /// Forgets a device and hangs up on any session it has open with this one.
    func unlink(_ id: String) {
        try? store.remove(id: id)
        linked = store.all()
        previewTasks.removeValue(forKey: id)?.task.cancel()
        lastPreviewAttempt[id] = nil
        loadedPreviewIDs.remove(id)
        previews[id] = nil
        DevicePreviewStore.shared.remove(deviceID: id)
        for session in servedSessions.removeValue(forKey: id) ?? [] {
            Task { await session.close() }
        }
        // The last link gone and not linking: stop advertising.
        updateNetworking()
    }

    // MARK: Previews

    /// Fetches the preview of every linked device that is nearby and due for one.
    func refreshPreviews(screenReopened: Bool) {
        // Reopening the screen refetches, but not within this long of the last attempt
        // (for example when coming back from a device's library).
        let reopenCooldown: TimeInterval = 60
        let now = Date.now
        for link in linked {
            let id = link.id
            if loadedPreviewIDs.insert(id).inserted, let stored = DevicePreviewStore.shared.preview(for: id) {
                previews[id] = stored
            }
            guard nearby.contains(where: { $0.id == id }), previewTasks[id] == nil else { continue }
            let attempt = lastPreviewAttempt[id]
            if screenReopened, let attempt, now.timeIntervalSince(attempt) < reopenCooldown { continue }
            let last = [attempt, previews[id]?.fetchedAt].compactMap { $0 }.max()
            guard DevicePreview.shouldRefresh(last: last, now: now, screenReopened: screenReopened) else { continue }
            lastPreviewAttempt[id] = now
            let token = UUID()
            let task = Task { [weak self] in
                await self?.fetchPreview(id)
                if self?.previewTasks[id]?.token == token { self?.previewTasks[id] = nil }
            }
            previewTasks[id] = (token, task)
        }
    }

    /// Lists the device's books and fetches the first five covers, one at a time.
    /// A failure keeps the previous preview.
    private func fetchPreview(_ id: String) async {
        guard let session = try? await openSession(to: id) else { return }
        defer { Task { await session.close() } }
        guard await session.peer.version <= RadarProtocol.version,
              let books = try? await RadarClient.list(session) else { return }
        let preview = DevicePreview.make(deviceID: id, books: books, fetchedAt: .now)
        var covers: [String: Data] = [:]
        for entry in preview.entries {
            if Task.isCancelled { return }
            if let data = try? await RadarClient.cover(session, bookID: entry.id) { covers[entry.id] = data }
        }
        // The device may have been unlinked while the fetch was running.
        guard !Task.isCancelled, linked.contains(where: { $0.id == id }) else { return }
        DevicePreviewStore.shared.save(preview, covers: covers)
        previews[id] = DevicePreviewStore.shared.preview(for: id) ?? preview
    }

    // MARK: Sessions

    /// An encrypted session with a linked device that is nearby. The caller closes it.
    /// If more than one endpoint is known for the device (a stale record can sit next to the live one),
    /// each is tried in turn, preferred first.
    func openSession(to peerID: String) async throws -> SecureSession {
        guard let peer = nearby.first(where: { $0.id == peerID }) else { throw RadarError.closed }
        guard let link = linked.first(where: { $0.id == peerID }) else { throw RadarError.notLinked }
        var lastError: any Error = RadarError.closed
        for endpoint in peer.endpoints {
            try Task.checkCancellation()
            do {
                return try await openSession(at: endpoint, link: link)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func openSession(at endpoint: NWEndpoint, link: LinkedDevice) async throws -> SecureSession {
        let transport = NWTransport(NWConnection(to: endpoint, using: Self.parameters()))
        do {
            try await transport.start()
        } catch {
            await transport.close()
            throw error
        }
        // The greeting gets 15 seconds; Handshake closes the transport on the error that follows.
        let watchdog = closeAfter(.seconds(15), transport)
        defer { watchdog.cancel() }
        return try await Handshake.connect(over: transport, me: me, link: link)
    }
}
