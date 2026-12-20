# Book Radar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Lukusali on a Mac, iPhone and iPad shows the libraries of the person's other linked devices nearby and downloads books from them.

**Architecture:** All networking, crypto and protocol code lives in a new framework, `RadarKit`, that has no SwiftData or UI and is covered by a unit test target that does not launch the app. The app adds a thin layer on top: `PeerService` (Bonjour discovery over Bluetooth and peer-to-peer Wi-Fi, accepting and opening connections), `RadarDownloads`, a library provider and the views. Devices link once with a six-digit code that confirms an X25519 key exchange; every later connection is authenticated and encrypted with ChaCha20-Poly1305 session keys derived from the link key.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, Network.framework (`NWListener`, `NWBrowser`, `NWConnection`), CryptoKit, Security (Keychain), Swift Testing, XcodeGen 2.49.

Spec: `docs/superpowers/specs/2026-12-20-book-radar-design.md`.

## Global Constraints

- Deployment targets stay iOS 26.0 and macOS 26.0; Swift 6.0 language mode.
- The app module uses `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor`; `RadarKit` and its tests use `nonisolated`.
- Bonjour service type: `_lukusali._tcp`. Protocol version: `1`. File chunk size: 256 KB (262144 bytes). Largest frame: 16 MiB.
- Devices near each other only: no internet, no servers, no iCloud. The App Privacy answer stays "Data Not Collected".
- Link keys live in the Keychain, never synchronized (`kSecAttrSynchronizable` false, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
- Linking is numeric comparison: both devices show the same six digits and the person taps Codes Match on each. A device stores a link only after its own person confirmed and the other device's proof arrived.
- Tests must never launch the app: launching it touches the real library container `app.lukusali.reader`. Only `RadarKitTests` (not hosted) runs automatically; app-side code is checked by building both platforms and by the manual test in Task 11.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- The repository is public: no keys, IDs or personal data in commits.

**Change from the spec (linking, decided 2026-12-21 after review of Task 3):** typing the code on one device let any nearby device link itself to the device showing the code, because the code comes from public values. Both devices now show the code and the person confirms on each. Task 3 below still shows the first version; the branch has the reworked `PairingFlow` with `confirmCode: @Sendable (String, DeviceInfo) async -> Bool` on both `join` and `host`, `Pairing.proof(key:deviceID:)`, and no `RadarError.wrongCode`. Tasks 8, 10 and 11 below use the new version.

**Change from the spec (encryption):** Network.framework's pre-shared-key support is TLS 1.2 PSK cipher suites with keys added to the listener up front, which does not fit one key per linked device. The plan keeps the spec's security properties (only linked devices connect, everything after the greeting is encrypted and authenticated, fresh keys per connection) with a small authenticated-encryption layer from CryptoKit instead. Task 11 updates the spec to match.

## Test command

Used by every RadarKit task:

```bash
cd /Users/andy/Documents/GitHub/lukusali && xcodegen -q && xcodebuild test -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' -only-testing:RadarKitTests 2>&1 | grep -E "error:|passed|failed|TEST (SUCCEEDED|FAILED)" | tail -40
```

Build check used by every app task:

```bash
cd /Users/andy/Documents/GitHub/lukusali && xcodegen -q && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' -quiet && echo MAC BUILD OK && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-iOS -destination 'generic/platform=iOS Simulator' -quiet && echo IOS BUILD OK
```

## File Structure

```
RadarKit/                         framework, iOS + macOS, nonisolated by default
  RadarMessage.swift              protocol constants, DeviceInfo, RemoteBook, RadarMessage, RadarRecord, RadarError, FrameCodec
  Crypto.swift                    Pairing math, SessionKeys, SymmetricKey.data, LinkedDevice
  Transport.swift                 FrameTransport, MemoryTransport, message helpers, OnceFlag, SerialGate
  SecureSession.swift             encrypted, authenticated record channel
  PairingFlow.swift               host and join sides of linking
  Handshake.swift                 connect and accept for linked devices
  ServerClient.swift              RadarLibraryProvider, RadarServer, RadarClient, FileHasher
  NWTransport.swift               FrameTransport over NWConnection
Tests/RadarKitTests/
  TestSupport.swift               session pairs, result capture, code box
  RadarProtocolTests.swift
  CryptoTests.swift
  PairingFlowTests.swift
  HandshakeTests.swift
  ServerClientTests.swift
  NWTransportTests.swift
Lukusali/Radar/                   app side
  DeviceIdentity.swift            DeviceInfo.current
  LinkedDeviceStore.swift         Keychain store of linked devices
  LibraryRadarProvider.swift      serves the local library to peers
  PeerService.swift               discovery, listener, linking, sessions
  RadarDownloads.swift            downloads, resume, import
  RadarViews.swift                Devices, device library, code sheets
Modified: project.yml, Lukusali/Models/Models.swift, Lukusali/Library/LibraryStore.swift,
          Lukusali/App/RootView.swift, Lukusali/Settings/SettingsView.swift, docs/privacy.md,
          docs/superpowers/specs/2026-12-20-book-radar-design.md
```

---

### Task 1: RadarKit framework, test target and message format

**Files:**
- Modify: `project.yml`
- Create: `RadarKit/RadarMessage.swift`
- Test: `Tests/RadarKitTests/RadarProtocolTests.swift`

**Interfaces:**
- Produces: `RadarProtocol.version/serviceType/chunkSize/maxFrame`; `DeviceInfo(id:name:version:)`; `RemoteBook(id:title:author:format:fileName:fileSize:progress:locatorJSON:contentHash:)`; `RadarErrorCode`; `RadarMessage` (all cases below); `RadarRecord.message(_)`, `.chunk(_)`, `encoded() throws -> Data`, `init(decoding:) throws`; `RadarError`; `FrameCodec.prefixed(_:) -> Data`, `FrameCodec.length(ofHeader:) throws -> Int`.

- [ ] **Step 1: Add the targets to `project.yml`**

Under `targets:`, after the `DjVuLibre:` target, add:

```yaml
  RadarKit:
    type: framework
    platform: [iOS, macOS]
    sources:
      - path: RadarKit
    settings:
      base:
        PRODUCT_NAME: RadarKit
        PRODUCT_BUNDLE_IDENTIFIER: app.lukusali.RadarKit
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_DEFAULT_ACTOR_ISOLATION: nonisolated
        SKIP_INSTALL: YES
  RadarKitTests:
    type: bundle.unit-test
    platform: macOS
    sources:
      - path: Tests/RadarKitTests
    dependencies:
      - target: RadarKit_macOS
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: app.lukusali.RadarKitTests
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_DEFAULT_ACTOR_ISOLATION: nonisolated
```

In `Lukusali-iOS:` change `dependencies:` and add a scheme:

```yaml
    dependencies:
      - target: DjVuLibre_iOS
      - target: RadarKit_iOS
    scheme: {}
```

In `Lukusali-macOS:`:

```yaml
    dependencies:
      - target: DjVuLibre_macOS
      - target: RadarKit_macOS
    scheme:
      testTargets: [RadarKitTests]
```

- [ ] **Step 2: Write the failing test**

`Tests/RadarKitTests/RadarProtocolTests.swift`:

```swift
import Foundation
import Testing
@testable import RadarKit

struct RadarProtocolTests {
    @Test func recordsRoundTrip() throws {
        let book = RemoteBook(id: "b1", title: "Emma", author: "Jane Austen", format: "epub",
                              fileName: "Emma.epub", fileSize: 1234, progress: 0.4,
                              locatorJSON: "{\"chapter\":3}", contentHash: "ab12")
        let records: [RadarRecord] = [
            .message(.list(books: [book])),
            .message(.pairCancel),
            .message(.hello(device: DeviceInfo(id: "d", name: "Mac"), nonce: Data([1, 2]))),
            .message(.fileRequest(bookID: "b1", offset: 10)),
            .message(.error(code: .notFound, message: "gone")),
            .chunk(Data([1, 2, 3])),
        ]
        for record in records {
            #expect(try RadarRecord(decoding: record.encoded()) == record)
        }
    }

    @Test func unknownRecordIsRejected() {
        #expect(throws: RadarError.protocolViolation) { try RadarRecord(decoding: Data([9, 1])) }
        #expect(throws: RadarError.protocolViolation) { try RadarRecord(decoding: Data()) }
    }

    @Test func lengthPrefixRoundTrips() throws {
        let frame = Data(repeating: 7, count: 300)
        let prefixed = FrameCodec.prefixed(frame)
        #expect(prefixed.count == 304)
        #expect(try FrameCodec.length(ofHeader: prefixed.prefix(4)) == 300)
        #expect(prefixed.dropFirst(4) == frame)
    }

    @Test func oversizedFrameIsRejected() {
        #expect(throws: RadarError.protocolViolation) {
            try FrameCodec.length(ofHeader: Data([0xFF, 0xFF, 0xFF, 0xFF]))
        }
    }
}
```

- [ ] **Step 3: Run the tests to see them fail**

Run the test command. Expected: build fails with `cannot find 'RadarRecord' in scope` (and similar).

- [ ] **Step 4: Write the implementation**

`RadarKit/RadarMessage.swift`:

```swift
import Foundation

public enum RadarProtocol {
    public static let version = 1
    public static let serviceType = "_lukusali._tcp"
    public static let chunkSize = 256 * 1024
    public static let maxFrame = 16 * 1024 * 1024
}

public struct DeviceInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var version: Int

    public init(id: String, name: String, version: Int = RadarProtocol.version) {
        self.id = id
        self.name = name
        self.version = version
    }
}

/// A book as another device describes it.
public struct RemoteBook: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var author: String
    public var format: String
    public var fileName: String
    public var fileSize: Int64
    public var progress: Double
    public var locatorJSON: String?
    public var contentHash: String?

    public init(id: String, title: String, author: String, format: String, fileName: String,
                fileSize: Int64, progress: Double, locatorJSON: String?, contentHash: String?) {
        self.id = id
        self.title = title
        self.author = author
        self.format = format
        self.fileName = fileName
        self.fileSize = fileSize
        self.progress = progress
        self.locatorJSON = locatorJSON
        self.contentHash = contentHash
    }
}

public enum RadarErrorCode: String, Codable, Sendable {
    case notFound, busy, badRequest, failed
}

public enum RadarMessage: Codable, Equatable, Sendable {
    // Linking, unencrypted.
    case pairHello(device: DeviceInfo, commitment: Data)
    case pairKey(device: DeviceInfo, publicKey: Data, nonce: Data)
    case pairReveal(publicKey: Data, nonce: Data)
    case pairConfirm(proof: Data)
    case pairCancel
    // Greeting of a linked device, unencrypted.
    case hello(device: DeviceInfo, nonce: Data)
    // Everything below travels encrypted.
    case listRequest
    case list(books: [RemoteBook])
    case coverRequest(bookID: String)
    case cover(bookID: String, data: Data?)
    case fileRequest(bookID: String, offset: Int64)
    case fileEnd(bookID: String, sha256: String)
    case error(code: RadarErrorCode, message: String)
}

/// What one frame carries: a message, or a piece of a file.
public enum RadarRecord: Equatable, Sendable {
    case message(RadarMessage)
    case chunk(Data)

    public func encoded() throws -> Data {
        switch self {
        case .message(let message):
            var data = Data([0])
            data.append(try JSONEncoder().encode(message))
            return data
        case .chunk(let chunk):
            var data = Data([1])
            data.append(chunk)
            return data
        }
    }

    public init(decoding data: Data) throws {
        guard let tag = data.first else { throw RadarError.protocolViolation }
        let body = Data(data.dropFirst())
        switch tag {
        case 0:
            guard let message = try? JSONDecoder().decode(RadarMessage.self, from: body) else {
                throw RadarError.protocolViolation
            }
            self = .message(message)
        case 1:
            self = .chunk(body)
        default:
            throw RadarError.protocolViolation
        }
    }
}

public enum RadarError: Error, Equatable, Sendable {
    case closed
    case protocolViolation
    case notLinked
    case unknownPeer
    case cancelled
    case hashMismatch
    case peer(RadarErrorCode, String)
}

/// Frames on a byte stream: a 4-byte big-endian length, then the frame.
public enum FrameCodec {
    public static func prefixed(_ frame: Data) -> Data {
        let n = UInt32(frame.count)
        var out = Data([UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        out.append(frame)
        return out
    }

    public static func length(ofHeader header: Data) throws -> Int {
        guard header.count == 4 else { throw RadarError.protocolViolation }
        let n = header.reduce(0) { ($0 << 8) | Int($1) }
        guard n <= RadarProtocol.maxFrame else { throw RadarError.protocolViolation }
        return n
    }
}
```

- [ ] **Step 5: Run the tests to see them pass**

Run the test command. Expected: `** TEST SUCCEEDED **`, 4 tests passed.

- [ ] **Step 6: Check that the existing schemes still work**

Run: `xcodebuild -list -project Lukusali.xcodeproj | sed -n '/Schemes/,$p'`
Expected: the list includes `Lukusali-iOS` and `Lukusali-macOS` (used by `scripts/appstore-upload.sh`).

- [ ] **Step 7: Commit**

```bash
git add project.yml RadarKit Tests
git commit -m "Add RadarKit framework with the radar message format

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Keys and the encrypted session

**Files:**
- Create: `RadarKit/Crypto.swift`, `RadarKit/Transport.swift`, `RadarKit/SecureSession.swift`
- Create: `Tests/RadarKitTests/TestSupport.swift`
- Test: `Tests/RadarKitTests/CryptoTests.swift`

**Interfaces:**
- Consumes: `RadarRecord`, `RadarMessage`, `RadarError`, `DeviceInfo` (Task 1).
- Produces:
  - `Pairing.randomNonce() -> Data` (32 bytes), `Pairing.commitment(publicKey:nonce:) -> Data`, `Pairing.code(initiatorKey:initiatorNonce:joinerKey:joinerNonce:) -> String` (six digits), `Pairing.sharedKey(privateKey:peerPublicKey:initiatorNonce:joinerNonce:) throws -> SymmetricKey`, `Pairing.proof(key:deviceID:) -> Data`.
  - `SessionKeys(linkKey:clientNonce:serverNonce:)` with `.clientToServer`, `.serverToClient`.
  - `SymmetricKey.data: Data`.
  - `LinkedDevice(id:name:key:)`, `.id`, `.name`, `.keyData`, `.key`; `Codable`, `Identifiable`.
  - `protocol FrameTransport: AnyObject, Sendable { send(_: Data) async throws; receive() async throws -> Data; close() async }`, plus extension `send(_: RadarMessage)` and `receiveMessage() -> RadarMessage`.
  - `actor MemoryTransport` with `static func pair() async -> (MemoryTransport, MemoryTransport)`.
  - `final class OnceFlag` with `claim() -> Bool`; `actor SerialGate` with `enter()`, `leave()`.
  - `actor SecureSession(transport:peer:sendKey:receiveKey:)` with `peer`, `send(_: RadarRecord)`, `send(_: RadarMessage)`, `receive() -> RadarRecord`, `receiveMessage() -> RadarMessage`, `close()`.

- [ ] **Step 1: Write the test support and failing tests**

`Tests/RadarKitTests/TestSupport.swift`:

```swift
import CryptoKit
import Foundation
@testable import RadarKit

let macInfo = DeviceInfo(id: "mac", name: "MacBook")
let phoneInfo = DeviceInfo(id: "phone", name: "iPhone")

/// Two ends of an encrypted session over memory. `serverLinkKey` lets a test give the server a different key.
func sessionPair(serverLinkKey: SymmetricKey? = nil) async -> (client: SecureSession, server: SecureSession) {
    let (clientEnd, serverEnd) = await MemoryTransport.pair()
    let link = SymmetricKey(size: .bits256)
    let clientNonce = Pairing.randomNonce()
    let serverNonce = Pairing.randomNonce()
    let clientKeys = SessionKeys(linkKey: link, clientNonce: clientNonce, serverNonce: serverNonce)
    let serverKeys = SessionKeys(linkKey: serverLinkKey ?? link, clientNonce: clientNonce, serverNonce: serverNonce)
    let client = SecureSession(transport: clientEnd, peer: macInfo,
                               sendKey: clientKeys.clientToServer, receiveKey: clientKeys.serverToClient)
    let server = SecureSession(transport: serverEnd, peer: phoneInfo,
                               sendKey: serverKeys.serverToClient, receiveKey: serverKeys.clientToServer)
    return (client, server)
}

func capture<T: Sendable>(_ body: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}

extension Result {
    var error: Failure? { if case .failure(let e) = self { e } else { nil } }
}

/// Holds the code a host shows, for the joiner side of a test to read.
actor CodeBox {
    private var code: String?
    private var waiters: [CheckedContinuation<String, Never>] = []

    func set(_ value: String) {
        code = value
        for waiter in waiters { waiter.resume(returning: value) }
        waiters = []
    }

    func wait() async -> String {
        if let code { return code }
        return await withCheckedContinuation { waiters.append($0) }
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
```

`Tests/RadarKitTests/CryptoTests.swift`:

```swift
import CryptoKit
import Foundation
import Testing
@testable import RadarKit

struct CryptoTests {
    @Test func codeIsSixDigitsAndDependsOnEveryInput() {
        let code = Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([4]))
        #expect(code.count == 6)
        #expect(code.allSatisfy(\.isNumber))
        #expect(code == Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([4])))
        #expect(code != Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([5])))
    }

    @Test func commitmentBindsKeyAndNonce() {
        let a = Pairing.commitment(publicKey: Data([1, 2]), nonce: Data([3]))
        #expect(a == Pairing.commitment(publicKey: Data([1, 2]), nonce: Data([3])))
        #expect(a != Pairing.commitment(publicKey: Data([1, 3]), nonce: Data([3])))
        #expect(a != Pairing.commitment(publicKey: Data([1, 2]), nonce: Data([4])))
    }

    @Test func bothSidesDeriveTheSameLinkKey() throws {
        let host = Curve25519.KeyAgreement.PrivateKey()
        let joiner = Curve25519.KeyAgreement.PrivateKey()
        let hostNonce = Pairing.randomNonce()
        let joinerNonce = Pairing.randomNonce()
        let a = try Pairing.sharedKey(privateKey: host, peerPublicKey: joiner.publicKey.rawRepresentation,
                                      initiatorNonce: hostNonce, joinerNonce: joinerNonce)
        let b = try Pairing.sharedKey(privateKey: joiner, peerPublicKey: host.publicKey.rawRepresentation,
                                      initiatorNonce: hostNonce, joinerNonce: joinerNonce)
        #expect(a.data == b.data)
        #expect(a.data.count == 32)
    }

    @Test func linkedDeviceKeepsItsKey() throws {
        let key = SymmetricKey(size: .bits256)
        let device = LinkedDevice(id: "mac", name: "MacBook", key: key)
        let decoded = try JSONDecoder().decode(LinkedDevice.self, from: JSONEncoder().encode(device))
        #expect(decoded == device)
        #expect(decoded.key.data == key.data)
    }

    @Test func recordsTravelBothWays() async throws {
        let (client, server) = await sessionPair()
        try await client.send(.listRequest)
        #expect(try await server.receiveMessage() == .listRequest)
        try await server.send(.chunk(Data([5, 6])))
        #expect(try await client.receive() == .chunk(Data([5, 6])))
        try await client.send(.coverRequest(bookID: "a"))
        #expect(try await server.receiveMessage() == .coverRequest(bookID: "a"))
    }

    @Test func wrongKeyIsRejected() async throws {
        let (client, server) = await sessionPair(serverLinkKey: SymmetricKey(size: .bits256))
        try await client.send(.listRequest)
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test func forgedFrameIsRejected() async throws {
        let (clientEnd, serverEnd) = await MemoryTransport.pair()
        let server = SecureSession(transport: serverEnd, peer: phoneInfo,
                                   sendKey: SymmetricKey(size: .bits256), receiveKey: SymmetricKey(size: .bits256))
        try await clientEnd.send(Data(repeating: 0, count: 40))
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test func closingWakesTheOtherSide() async throws {
        let (client, server) = await sessionPair()
        async let received = capture { try await server.receive() }
        await client.close()
        #expect(await received.error as? RadarError == .closed)
    }
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run the test command. Expected: build fails with `cannot find 'SecureSession' in scope`.

- [ ] **Step 3: Write `RadarKit/Crypto.swift`**

```swift
import CryptoKit
import Foundation

public enum Pairing {
    public static func randomNonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    /// Hides the joiner's key until the host has sent its own.
    public static func commitment(publicKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: Data("lukusali-commit-v1".utf8) + publicKey + nonce))
    }

    /// The six digits a person compares: equal on both devices only if no one sat in between.
    public static func code(initiatorKey: Data, initiatorNonce: Data, joinerKey: Data, joinerNonce: Data) -> String {
        let digest = Data(SHA256.hash(data: Data("lukusali-code-v1".utf8) + initiatorKey + initiatorNonce + joinerKey + joinerNonce))
        let number = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06u", number % 1_000_000)
    }

    public static func sharedKey(privateKey: Curve25519.KeyAgreement.PrivateKey, peerPublicKey: Data,
                                 initiatorNonce: Data, joinerNonce: Data) throws -> SymmetricKey {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: initiatorNonce + joinerNonce,
                                              sharedInfo: Data("lukusali-link-v1".utf8), outputByteCount: 32)
    }

    /// Proves to the host that the joiner typed the right code and holds the same key.
    public static func proof(key: SymmetricKey, deviceID: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("lukusali-confirm-v1:\(deviceID)".utf8), using: key))
    }
}

/// Fresh keys for one connection, one per direction.
public struct SessionKeys: Sendable {
    public let clientToServer: SymmetricKey
    public let serverToClient: SymmetricKey

    public init(linkKey: SymmetricKey, clientNonce: Data, serverNonce: Data) {
        let salt = clientNonce + serverNonce
        clientToServer = HKDF<SHA256>.deriveKey(inputKeyMaterial: linkKey, salt: salt,
                                                info: Data("lukusali-c2s-v1".utf8), outputByteCount: 32)
        serverToClient = HKDF<SHA256>.deriveKey(inputKeyMaterial: linkKey, salt: salt,
                                                info: Data("lukusali-s2c-v1".utf8), outputByteCount: 32)
    }
}

extension SymmetricKey {
    public var data: Data { withUnsafeBytes { Data($0) } }
}

/// Another device of the same person, linked with a code.
public struct LinkedDevice: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var keyData: Data

    public init(id: String, name: String, key: SymmetricKey) {
        self.id = id
        self.name = name
        self.keyData = key.data
    }

    public var key: SymmetricKey { SymmetricKey(data: keyData) }
}
```

- [ ] **Step 4: Write `RadarKit/Transport.swift`**

```swift
import Foundation
import os

/// Moves whole frames between two devices.
public protocol FrameTransport: AnyObject, Sendable {
    func send(_ frame: Data) async throws
    func receive() async throws -> Data
    func close() async
}

extension FrameTransport {
    /// Sends an unencrypted message (linking and greeting only).
    public func send(_ message: RadarMessage) async throws {
        try await send(RadarRecord.message(message).encoded())
    }

    public func receiveMessage() async throws -> RadarMessage {
        guard case .message(let message) = try RadarRecord(decoding: try await receive()) else {
            throw RadarError.protocolViolation
        }
        return message
    }
}

/// Two connected ends in memory, for tests.
public actor MemoryTransport: FrameTransport {
    private var peer: MemoryTransport?
    private var inbox: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var closed = false

    public static func pair() async -> (MemoryTransport, MemoryTransport) {
        let a = MemoryTransport()
        let b = MemoryTransport()
        await a.connect(to: b)
        await b.connect(to: a)
        return (a, b)
    }

    private func connect(to other: MemoryTransport) { peer = other }

    private func deliver(_ frame: Data) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            inbox.append(frame)
        }
    }

    private func peerClosed() {
        closed = true
        waiter?.resume(throwing: RadarError.closed)
        waiter = nil
    }

    public func send(_ frame: Data) async throws {
        guard !closed, let peer else { throw RadarError.closed }
        await peer.deliver(frame)
    }

    public func receive() async throws -> Data {
        if !inbox.isEmpty { return inbox.removeFirst() }
        if closed { throw RadarError.closed }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        waiter?.resume(throwing: RadarError.closed)
        waiter = nil
        await peer?.peerClosed()
    }
}

/// Lets exactly one of several callbacks resume a continuation.
public final class OnceFlag: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public func claim() -> Bool {
        lock.withLock { claimed in
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

/// Runs callers one at a time, in arrival order.
public actor SerialGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func enter() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func leave() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
```

- [ ] **Step 5: Write `RadarKit/SecureSession.swift`**

```swift
import CryptoKit
import Foundation

/// An encrypted, authenticated channel to a linked device.
/// Send one request at a time: frames carry a counter, so overlapping sends from two tasks would arrive out of order.
public actor SecureSession {
    public let peer: DeviceInfo
    private let transport: any FrameTransport
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    public init(transport: any FrameTransport, peer: DeviceInfo, sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.transport = transport
        self.peer = peer
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    private static func nonce(_ counter: UInt64) -> ChaChaPoly.Nonce {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
        return try! ChaChaPoly.Nonce(data: bytes)
    }

    public func send(_ record: RadarRecord) async throws {
        let box = try ChaChaPoly.seal(try record.encoded(), using: sendKey, nonce: Self.nonce(sendCounter))
        sendCounter += 1
        try await transport.send(box.ciphertext + box.tag)
    }

    public func send(_ message: RadarMessage) async throws {
        try await send(.message(message))
    }

    public func receive() async throws -> RadarRecord {
        let frame = try await transport.receive()
        guard frame.count >= 16 else { throw RadarError.notLinked }
        let plain: Data
        do {
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(receiveCounter),
                                               ciphertext: frame.dropLast(16), tag: frame.suffix(16))
            plain = try ChaChaPoly.open(box, using: receiveKey)
        } catch {
            throw RadarError.notLinked
        }
        receiveCounter += 1
        return try RadarRecord(decoding: plain)
    }

    public func receiveMessage() async throws -> RadarMessage {
        guard case .message(let message) = try await receive() else { throw RadarError.protocolViolation }
        return message
    }

    public func close() async {
        await transport.close()
    }
}
```

- [ ] **Step 6: Run the tests to see them pass**

Run the test command. Expected: `** TEST SUCCEEDED **`, 12 tests passed.

- [ ] **Step 7: Commit**

```bash
git add RadarKit Tests
git commit -m "Add radar keys and the encrypted session

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Linking with a code

> **Superseded in part.** After review, linking became numeric comparison (see "Change from the spec (linking)" above). The code below is the first version; the branch holds the reworked one (commit "Link devices by comparing the code on both screens").

**Files:**
- Create: `RadarKit/PairingFlow.swift`
- Test: `Tests/RadarKitTests/PairingFlowTests.swift`

**Interfaces:**
- Consumes: `FrameTransport`, `send(_: RadarMessage)`, `receiveMessage()`, `Pairing`, `LinkedDevice` (Task 2).
- Produces:
  - `PairingFlow.join(over: any FrameTransport, me: DeviceInfo, enterCode: @Sendable (Int) async -> String?) async throws -> LinkedDevice`. `enterCode` gets the attempt number (1...3) and returns the typed code, or nil to cancel. Sends `pairHello` first.
  - `PairingFlow.host(over: any FrameTransport, me: DeviceInfo, joiner: DeviceInfo, commitment: Data, showCode: @Sendable (String, DeviceInfo) async -> Void) async throws -> LinkedDevice`. Called after the caller has read the joiner's `pairHello`.
  - Errors: `RadarError.wrongCode` on the joiner after three wrong codes, `RadarError.cancelled` on the host when the joiner gives up, `RadarError.protocolViolation` when the reveal does not match the commitment.

- [ ] **Step 1: Write the failing tests**

`Tests/RadarKitTests/PairingFlowTests.swift`:

```swift
import CryptoKit
import Foundation
import Testing
@testable import RadarKit

struct PairingFlowTests {
    /// Runs the host on one end and the joiner on the other. `typed` gets the shown code and the attempt number.
    func link(typed: @escaping @Sendable (String, Int) -> String?) async
        -> (host: Result<LinkedDevice, Error>, joiner: Result<LinkedDevice, Error>, attempts: Int) {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let shown = CodeBox()
        let attempts = Counter()
        async let host = capture {
            guard case .pairHello(let joiner, let commitment) = try await hostEnd.receiveMessage() else {
                throw RadarError.protocolViolation
            }
            return try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: joiner, commitment: commitment) { code, _ in
                await shown.set(code)
            }
        }
        async let joiner = capture {
            try await PairingFlow.join(over: joinerEnd, me: phoneInfo) { attempt in
                await attempts.increment()
                return typed(await shown.wait(), attempt)
            }
        }
        let results = await (host, joiner)
        return (results.0, results.1, await attempts.value)
    }

    @Test func rightCodeLinksBothDevices() async throws {
        let result = await link { code, _ in code }
        let host = try result.host.get()
        let joiner = try result.joiner.get()
        #expect(host.id == "phone" && host.name == "iPhone")
        #expect(joiner.id == "mac" && joiner.name == "MacBook")
        #expect(host.keyData == joiner.keyData)
        #expect(result.attempts == 1)
    }

    @Test func secondAttemptCanSucceed() async throws {
        let result = await link { code, attempt in attempt == 1 ? (code == "000000" ? "111111" : "000000") : code }
        #expect(try result.host.get().keyData == result.joiner.get().keyData)
        #expect(result.attempts == 2)
    }

    @Test func threeWrongCodesCancel() async {
        let result = await link { code, _ in code == "000000" ? "111111" : "000000" }
        #expect(result.joiner.error as? RadarError == .wrongCode)
        #expect(result.host.error as? RadarError == .cancelled)
        #expect(result.attempts == 3)
    }

    @Test func cancellingStopsBothSides() async {
        let result = await link { _, _ in nil }
        #expect(result.joiner.error as? RadarError == .cancelled)
        #expect(result.host.error as? RadarError == .cancelled)
    }

    @Test func revealThatBreaksTheCommitmentIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let promised = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let other = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        async let host = capture {
            try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: phoneInfo,
                                       commitment: Pairing.commitment(publicKey: promised, nonce: nonce)) { _, _ in }
        }
        guard case .pairKey = try await joinerEnd.receiveMessage() else { Issue.record("expected pairKey"); return }
        try await joinerEnd.send(.pairReveal(publicKey: other, nonce: nonce))
        #expect(await host.error as? RadarError == .protocolViolation)
    }
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run the test command. Expected: build fails with `cannot find 'PairingFlow' in scope`.

- [ ] **Step 3: Write `RadarKit/PairingFlow.swift`**

```swift
import CryptoKit
import Foundation

/// Linking two devices: the host shows a code, the joiner types it.
/// The joiner commits to its key before it sees the host's key, so a device in the middle cannot pick keys
/// that make both codes match; the code is checked on the joiner and never sent.
public enum PairingFlow {
    public static func join(over transport: any FrameTransport, me: DeviceInfo,
                            enterCode: @Sendable (Int) async -> String?) async throws -> LinkedDevice {
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = privateKey.publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        try await transport.send(.pairHello(device: me, commitment: Pairing.commitment(publicKey: publicKey, nonce: nonce)))
        guard case .pairKey(let host, let hostKey, let hostNonce) = try await transport.receiveMessage() else {
            throw RadarError.protocolViolation
        }
        try await transport.send(.pairReveal(publicKey: publicKey, nonce: nonce))
        let expected = Pairing.code(initiatorKey: hostKey, initiatorNonce: hostNonce, joinerKey: publicKey, joinerNonce: nonce)

        for attempt in 1...3 {
            guard let typed = await enterCode(attempt) else {
                try? await transport.send(.pairCancel)
                await transport.close()
                throw RadarError.cancelled
            }
            if typed == expected {
                let key = try Pairing.sharedKey(privateKey: privateKey, peerPublicKey: hostKey,
                                                initiatorNonce: hostNonce, joinerNonce: nonce)
                try await transport.send(.pairConfirm(proof: Pairing.proof(key: key, joinerID: me.id)))
                return LinkedDevice(id: host.id, name: host.name, key: key)
            }
        }
        try? await transport.send(.pairCancel)
        await transport.close()
        throw RadarError.wrongCode
    }

    public static func host(over transport: any FrameTransport, me: DeviceInfo, joiner: DeviceInfo, commitment: Data,
                            showCode: @Sendable (String, DeviceInfo) async -> Void) async throws -> LinkedDevice {
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = privateKey.publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        try await transport.send(.pairKey(device: me, publicKey: publicKey, nonce: nonce))
        guard case .pairReveal(let joinerKey, let joinerNonce) = try await transport.receiveMessage() else {
            throw RadarError.protocolViolation
        }
        guard Pairing.commitment(publicKey: joinerKey, nonce: joinerNonce) == commitment else {
            await transport.close()
            throw RadarError.protocolViolation
        }
        await showCode(Pairing.code(initiatorKey: publicKey, initiatorNonce: nonce, joinerKey: joinerKey, joinerNonce: joinerNonce), joiner)
        let key = try Pairing.sharedKey(privateKey: privateKey, peerPublicKey: joinerKey,
                                        initiatorNonce: nonce, joinerNonce: joinerNonce)
        let answer: RadarMessage
        do {
            answer = try await transport.receiveMessage()
        } catch RadarError.closed {
            throw RadarError.cancelled
        }
        switch answer {
        case .pairConfirm(let proof) where proof == Pairing.proof(key: key, joinerID: joiner.id):
            return LinkedDevice(id: joiner.id, name: joiner.name, key: key)
        case .pairCancel:
            await transport.close()
            throw RadarError.cancelled
        default:
            await transport.close()
            throw RadarError.protocolViolation
        }
    }
}
```

- [ ] **Step 4: Run the tests to see them pass**

Run the test command. Expected: `** TEST SUCCEEDED **`, 17 tests passed.

- [ ] **Step 5: Commit**

```bash
git add RadarKit/PairingFlow.swift Tests/RadarKitTests/PairingFlowTests.swift
git commit -m "Link two devices with a six-digit code

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Greeting between linked devices

**Files:**
- Create: `RadarKit/Handshake.swift`
- Test: `Tests/RadarKitTests/HandshakeTests.swift`

**Interfaces:**
- Consumes: `FrameTransport`, `SessionKeys`, `SecureSession`, `LinkedDevice`, `Pairing.randomNonce()`.
- Produces:
  - `Handshake.connect(over: any FrameTransport, me: DeviceInfo, link: LinkedDevice) async throws -> SecureSession` (client; sends `hello` first; throws `.unknownPeer` if the answer comes from another device).
  - `Handshake.accept(over: any FrameTransport, me: DeviceInfo, client: DeviceInfo, clientNonce: Data, lookup: @Sendable (String) -> LinkedDevice?) async throws -> SecureSession` (server; called after reading the client's `hello`; closes and throws `.unknownPeer` for a device that is not linked).

- [ ] **Step 1: Write the failing tests**

`Tests/RadarKitTests/HandshakeTests.swift`:

```swift
import CryptoKit
import Foundation
import Testing
@testable import RadarKit

struct HandshakeTests {
    /// The phone connects to the Mac. `macKnows` is what the Mac has stored for the phone.
    func connect(macKnows: LinkedDevice?, phoneKnows: LinkedDevice) async
        -> (client: Result<SecureSession, Error>, server: Result<SecureSession, Error>) {
        let (phoneEnd, macEnd) = await MemoryTransport.pair()
        async let server = capture {
            guard case .hello(let client, let nonce) = try await macEnd.receiveMessage() else { throw RadarError.protocolViolation }
            return try await Handshake.accept(over: macEnd, me: macInfo, client: client, clientNonce: nonce) { id in
                macKnows?.id == id ? macKnows : nil
            }
        }
        async let client = capture { try await Handshake.connect(over: phoneEnd, me: phoneInfo, link: phoneKnows) }
        return await (client, server)
    }

    @Test func linkedDevicesTalk() async throws {
        let key = SymmetricKey(size: .bits256)
        let result = await connect(macKnows: LinkedDevice(id: "phone", name: "iPhone", key: key),
                                   phoneKnows: LinkedDevice(id: "mac", name: "MacBook", key: key))
        let client = try result.client.get()
        let server = try result.server.get()
        #expect(client.peer == macInfo)
        #expect(server.peer == phoneInfo)
        try await client.send(.listRequest)
        #expect(try await server.receiveMessage() == .listRequest)
        try await server.send(.list(books: []))
        #expect(try await client.receiveMessage() == .list(books: []))
    }

    @Test func deviceThatIsNotLinkedIsRefused() async {
        let result = await connect(macKnows: nil,
                                   phoneKnows: LinkedDevice(id: "mac", name: "MacBook", key: SymmetricKey(size: .bits256)))
        #expect(result.server.error as? RadarError == .unknownPeer)
        #expect(result.client.error as? RadarError == .closed)
    }

    @Test func deviceWithTheWrongKeyCannotRead() async throws {
        let result = await connect(macKnows: LinkedDevice(id: "phone", name: "iPhone", key: SymmetricKey(size: .bits256)),
                                   phoneKnows: LinkedDevice(id: "mac", name: "MacBook", key: SymmetricKey(size: .bits256)))
        let client = try result.client.get()
        let server = try result.server.get()
        try await client.send(.listRequest)
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test func answerFromAnotherDeviceIsRefused() async {
        let key = SymmetricKey(size: .bits256)
        let result = await connect(macKnows: LinkedDevice(id: "phone", name: "iPhone", key: key),
                                   phoneKnows: LinkedDevice(id: "ipad", name: "iPad", key: key))
        #expect(result.client.error as? RadarError == .unknownPeer)
    }
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run the test command. Expected: build fails with `cannot find 'Handshake' in scope`.

- [ ] **Step 3: Write `RadarKit/Handshake.swift`**

```swift
import Foundation

/// The greeting between linked devices. Both send a fresh nonce, so every connection gets new keys.
/// A device without the link key cannot read or write anything after the greeting.
public enum Handshake {
    public static func connect(over transport: any FrameTransport, me: DeviceInfo, link: LinkedDevice) async throws -> SecureSession {
        let nonce = Pairing.randomNonce()
        try await transport.send(.hello(device: me, nonce: nonce))
        guard case .hello(let peer, let peerNonce) = try await transport.receiveMessage() else {
            throw RadarError.protocolViolation
        }
        guard peer.id == link.id else {
            await transport.close()
            throw RadarError.unknownPeer
        }
        let keys = SessionKeys(linkKey: link.key, clientNonce: nonce, serverNonce: peerNonce)
        return SecureSession(transport: transport, peer: peer, sendKey: keys.clientToServer, receiveKey: keys.serverToClient)
    }

    public static func accept(over transport: any FrameTransport, me: DeviceInfo, client: DeviceInfo, clientNonce: Data,
                              lookup: @Sendable (String) -> LinkedDevice?) async throws -> SecureSession {
        guard let link = lookup(client.id) else {
            await transport.close()
            throw RadarError.unknownPeer
        }
        let nonce = Pairing.randomNonce()
        try await transport.send(.hello(device: me, nonce: nonce))
        let keys = SessionKeys(linkKey: link.key, clientNonce: clientNonce, serverNonce: nonce)
        return SecureSession(transport: transport, peer: client, sendKey: keys.serverToClient, receiveKey: keys.clientToServer)
    }
}
```

- [ ] **Step 4: Run the tests to see them pass**

Run the test command. Expected: `** TEST SUCCEEDED **`, 21 tests passed.

- [ ] **Step 5: Commit**

```bash
git add RadarKit/Handshake.swift Tests/RadarKitTests/HandshakeTests.swift
git commit -m "Greet linked devices with fresh session keys

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Serving a library and downloading from it

**Files:**
- Create: `RadarKit/ServerClient.swift`
- Test: `Tests/RadarKitTests/ServerClientTests.swift`

**Interfaces:**
- Consumes: `SecureSession`, `RadarMessage`, `RadarRecord`, `RadarError`, `RemoteBook`.
- Produces:
  - `protocol RadarLibraryProvider: Sendable { books() async -> [RemoteBook]; cover(bookID:) async -> Data?; fileURL(bookID:) async -> URL?; contentHash(bookID:) async -> String? }`.
  - `RadarServer.serve(_ session: SecureSession, provider: any RadarLibraryProvider) async` (answers until the connection ends).
  - `RadarClient.list(_:) async throws -> [RemoteBook]`, `RadarClient.cover(_:bookID:) async throws -> Data?`, `RadarClient.download(_:bookID:expectedSize:to:progress:) async throws -> String` (fix round: refuses more than `expectedSize` bytes; appends to the partial file from its current size; returns the SHA-256 the sender reported).
  - `FileHasher.sha256(of: URL) throws -> String` (lowercase hex).

- [ ] **Step 1: Write the failing tests**

`Tests/RadarKitTests/ServerClientTests.swift`:

```swift
import Foundation
import Testing
@testable import RadarKit

struct StubLibrary: RadarLibraryProvider {
    var entries: [RemoteBook] = []
    var covers: [String: Data] = [:]
    var files: [String: URL] = [:]
    func books() async -> [RemoteBook] { entries }
    func cover(bookID: String) async -> Data? { covers[bookID] }
    func fileURL(bookID: String) async -> URL? { files[bookID] }
    func contentHash(bookID: String) async -> String? { nil }
}

struct ServerClientTests {
    let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "radar-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func makeFile(size: Int) throws -> URL {
        var generator = SystemRandomNumberGenerator()
        let data = Data((0..<size).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let url = folder.appending(path: "\(UUID().uuidString).epub")
        try data.write(to: url)
        return url
    }

    func serving(_ library: StubLibrary) async -> SecureSession {
        let (client, server) = await sessionPair()
        Task { await RadarServer.serve(server, provider: library) }
        return client
    }

    @Test func listAndCover() async throws {
        let book = RemoteBook(id: "b1", title: "Emma", author: "Jane Austen", format: "epub", fileName: "Emma.epub",
                              fileSize: 10, progress: 0.5, locatorJSON: nil, contentHash: "aa")
        let client = await serving(StubLibrary(entries: [book], covers: ["b1": Data([9, 9])]))
        #expect(try await RadarClient.list(client) == [book])
        #expect(try await RadarClient.cover(client, bookID: "b1") == Data([9, 9]))
        #expect(try await RadarClient.cover(client, bookID: "nope") == nil)
        await client.close()
    }

    @Test func downloadArrivesWhole() async throws {
        let source = try makeFile(size: 600_000)
        let client = await serving(StubLibrary(files: ["b1": source]))
        let target = folder.appending(path: "b1.part")
        let progress = Counter()
        let reported = try await RadarClient.download(client, bookID: "b1", to: target) { _ in
            Task { await progress.increment() }
        }
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        #expect(reported == (try FileHasher.sha256(of: source)))
        #expect(try FileHasher.sha256(of: target) == reported)
        await client.close()
    }

    @Test func downloadResumesFromThePartialFile() async throws {
        let source = try makeFile(size: 300_000)
        let target = folder.appending(path: "b1.part")
        try Data(contentsOf: source).prefix(100_000).write(to: target)
        let client = await serving(StubLibrary(files: ["b1": source]))
        _ = try await RadarClient.download(client, bookID: "b1", to: target) { _ in }
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        await client.close()
    }

    @Test func missingBookIsReported() async throws {
        let client = await serving(StubLibrary())
        await #expect(throws: RadarError.peer(.notFound, "")) {
            try await RadarClient.download(client, bookID: "gone", to: folder.appending(path: "gone.part")) { _ in }
        }
        await client.close()
    }

    @Test func hashOfAKnownFile() throws {
        let url = folder.appending(path: "abc.txt")
        try Data("abc".utf8).write(to: url)
        #expect(try FileHasher.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run the test command. Expected: build fails with `cannot find type 'RadarLibraryProvider' in scope`.

- [ ] **Step 3: Write `RadarKit/ServerClient.swift`**

```swift
import CryptoKit
import Foundation

/// What a device shares with its linked devices.
public protocol RadarLibraryProvider: Sendable {
    func books() async -> [RemoteBook]
    func cover(bookID: String) async -> Data?
    func fileURL(bookID: String) async -> URL?
    func contentHash(bookID: String) async -> String?
}

public enum FileHasher {
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public enum RadarServer {
    /// Answers requests until the other device hangs up. Runs off the caller's actor: it reads files.
    @concurrent
    public static func serve(_ session: SecureSession, provider: any RadarLibraryProvider) async {
        do {
            while true {
                switch try await session.receiveMessage() {
                case .listRequest:
                    try await session.send(.list(books: await provider.books()))
                case .coverRequest(let id):
                    try await session.send(.cover(bookID: id, data: await provider.cover(bookID: id)))
                case .fileRequest(let id, let offset):
                    try await sendFile(id, from: offset, over: session, provider: provider)
                default:
                    try await session.send(.error(code: .badRequest, message: ""))
                }
            }
        } catch {
            await session.close()
        }
    }

    private static func sendFile(_ id: String, from offset: Int64, over session: SecureSession,
                                 provider: any RadarLibraryProvider) async throws {
        guard let url = await provider.fileURL(bookID: id), let handle = try? FileHandle(forReadingFrom: url) else {
            try await session.send(.error(code: .notFound, message: ""))
            return
        }
        defer { try? handle.close() }
        let hash: String
        if let known = await provider.contentHash(bookID: id) {
            hash = known
        } else {
            hash = try FileHasher.sha256(of: url)
        }
        try handle.seek(toOffset: UInt64(max(offset, 0)))
        while let chunk = try handle.read(upToCount: RadarProtocol.chunkSize), !chunk.isEmpty {
            try await session.send(.chunk(chunk))
        }
        try await session.send(.fileEnd(bookID: id, sha256: hash))
    }
}

public enum RadarClient {
    public static func list(_ session: SecureSession) async throws -> [RemoteBook] {
        try await session.send(.listRequest)
        switch try await session.receiveMessage() {
        case .list(let books): return books
        case .error(let code, let message): throw RadarError.peer(code, message)
        default: throw RadarError.protocolViolation
        }
    }

    public static func cover(_ session: SecureSession, bookID: String) async throws -> Data? {
        try await session.send(.coverRequest(bookID: bookID))
        switch try await session.receiveMessage() {
        case .cover(_, let data): return data
        case .error(let code, let message): throw RadarError.peer(code, message)
        default: throw RadarError.protocolViolation
        }
    }

    /// Appends the rest of a book to `partial`, starting at its current size.
    /// Returns the SHA-256 the sender reported for the whole file; checking it is the caller's job.
    /// Runs off the caller's actor: it writes the file.
    @concurrent
    public static func download(_ session: SecureSession, bookID: String, to partial: URL,
                                progress: @Sendable (Int64) -> Void) async throws -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: partial.path) {
            fm.createFile(atPath: partial.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        var written = Int64(try handle.seekToEnd())
        try await session.send(.fileRequest(bookID: bookID, offset: written))
        while true {
            switch try await session.receive() {
            case .chunk(let data):
                try handle.write(contentsOf: data)
                written += Int64(data.count)
                progress(written)
            case .message(.fileEnd(_, let sha256)):
                try handle.synchronize()
                return sha256
            case .message(.error(let code, let message)):
                throw RadarError.peer(code, message)
            default:
                throw RadarError.protocolViolation
            }
        }
    }
}
```

- [ ] **Step 4: Run the tests to see them pass**

Run the test command. Expected: `** TEST SUCCEEDED **`, 26 tests passed.

- [ ] **Step 5: Commit**

```bash
git add RadarKit/ServerClient.swift Tests/RadarKitTests/ServerClientTests.swift
git commit -m "Serve a library to linked devices and download from it

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Frames over a real network connection

**Files:**
- Create: `RadarKit/NWTransport.swift`
- Test: `Tests/RadarKitTests/NWTransportTests.swift`

**Interfaces:**
- Consumes: `FrameTransport`, `FrameCodec`, `OnceFlag`, `Handshake`, `RadarServer`, `RadarClient` (earlier tasks).
- Produces: `final class NWTransport: FrameTransport` with `init(_ connection: NWConnection)`, `start() async throws` (waits until the connection is ready), plus the `FrameTransport` methods.

- [ ] **Step 1: Write the failing test**

`Tests/RadarKitTests/NWTransportTests.swift`:

```swift
import CryptoKit
import Foundation
import Network
import Testing
@testable import RadarKit

struct NWTransportTests {
    @Test func linkedDevicesTransferABookOverLoopback() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "radar-nw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "book.epub")
        try Data((0..<400_000).map { UInt8($0 % 251) }).write(to: source)
        let book = RemoteBook(id: "b1", title: "Book", author: "", format: "epub", fileName: "book.epub",
                              fileSize: 400_000, progress: 0, locatorJSON: nil, contentHash: nil)
        let library = StubLibrary(entries: [book], files: ["b1": source])
        let key = SymmetricKey(size: .bits256)
        let macKnows = LinkedDevice(id: "phone", name: "iPhone", key: key)

        let listener = try NWListener(using: .tcp, on: .any)
        let (connections, newConnection) = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { newConnection.yield($0) }
        let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { continuation in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { continuation.resume(returning: listener.port!) }
                case .failed(let error): if once.claim() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: .global())
        }
        defer { listener.cancel() }

        @Sendable func serveOnce() async throws {
            var iterator = connections.makeAsyncIterator()
            guard let connection = await iterator.next() else { return }
            let transport = NWTransport(connection)
            try await transport.start()
            guard case .hello(let client, let nonce) = try await transport.receiveMessage() else { return }
            let session = try await Handshake.accept(over: transport, me: macInfo, client: client, clientNonce: nonce) { _ in macKnows }
            await RadarServer.serve(session, provider: library)
        }
        async let served: Void = serveOnce()

        let transport = NWTransport(NWConnection(host: "127.0.0.1", port: port, using: .tcp))
        try await transport.start()
        let session = try await Handshake.connect(over: transport, me: phoneInfo,
                                                  link: LinkedDevice(id: "mac", name: "MacBook", key: key))
        #expect(try await RadarClient.list(session) == [book])
        let target = folder.appending(path: "b1.part")
        let reported = try await RadarClient.download(session, bookID: "b1", expectedSize: 400_000, to: target) { _ in }
        #expect(try FileHasher.sha256(of: target) == reported)
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        await session.close()
        try await served
    }
}
```

- [ ] **Step 2: Run the test to see it fail**

Run the test command. Expected: build fails with `cannot find 'NWTransport' in scope`.

- [ ] **Step 3: Write `RadarKit/NWTransport.swift`**

```swift
import Foundation
import Network

/// Length-prefixed frames over a Network.framework connection.
public final class NWTransport: FrameTransport, @unchecked Sendable {
    public let connection: NWConnection
    private let queue = DispatchQueue(label: "app.lukusali.radar.connection")

    public init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// Starts the connection and waits until it is ready.
    public func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume() }
                case .failed(let error), .waiting(let error):
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: RadarError.closed) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    public func send(_ frame: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: FrameCodec.prefixed(frame), completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    public func receive() async throws -> Data {
        let length = try FrameCodec.length(ofHeader: try await read(4))
        return length == 0 ? Data() : try await read(length)
    }

    private func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: RadarError.closed)
                }
            }
        }
    }

    public func close() async {
        connection.cancel()
    }
}
```

- [ ] **Step 4: Run the tests to see them pass**

Run the test command. Expected: `** TEST SUCCEEDED **`, 27 tests passed. If macOS asks whether the test runner may accept incoming connections, allow it once.

- [ ] **Step 5: Commit**

```bash
git add RadarKit/NWTransport.swift Tests/RadarKitTests/NWTransportTests.swift
git commit -m "Carry radar frames over Network.framework connections

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: App groundwork: book hashes, identity, Keychain, permissions

**Files:**
- Modify: `Lukusali/Models/Models.swift` (the `Book` class)
- Modify: `Lukusali/Library/LibraryStore.swift` (imports, `addBook`)
- Create: `Lukusali/Radar/DeviceIdentity.swift`, `Lukusali/Radar/LinkedDeviceStore.swift`, `Lukusali/Radar/LibraryRadarProvider.swift`
- Modify: `project.yml` (Info.plist keys, macOS entitlement)

**Interfaces:**
- Consumes: `DeviceInfo`, `RemoteBook`, `LinkedDevice`, `RadarLibraryProvider`, `FileHasher` from RadarKit.
- Produces:
  - `Book.contentHash: String?`.
  - `LibraryStore.indexContentHashes() async`, `LibraryStore.radarBooks() -> [RemoteBook]`, `LibraryStore.radarBook(id:) -> Book?`.
  - `RemoteBook.init(book: Book)`.
  - `DeviceInfo.current: DeviceInfo` (MainActor).
  - `protocol LinkedDeviceStore: Sendable { all() -> [LinkedDevice]; save(_:) throws; remove(id:) throws }`, `KeychainLinkedDeviceStore()`.
  - `final class LibraryRadarProvider: RadarLibraryProvider`.

These pieces sit on SwiftData and the Keychain, which only run inside the app; they are checked by the build here and by hand in Task 11 (see Global Constraints).

- [ ] **Step 1: Add `contentHash` to `Book`**

In `Lukusali/Models/Models.swift`, in `final class Book`, after `var summary: String?` add:

```swift
    /// SHA-256 of the file, lowercase hex. Recognises the same book on another device.
    var contentHash: String?
```

- [ ] **Step 2: Hash new books on import**

In `Lukusali/Library/LibraryStore.swift` add `import RadarKit` below `import SwiftUI`. In `addBook(at:folderID:relativePath:)`, after `book.coverData = meta.cover` add:

```swift
        book.contentHash = await Task.detached(priority: .utility) { try? FileHasher.sha256(of: url) }.value
```

- [ ] **Step 3: Write `Lukusali/Radar/LibraryRadarProvider.swift`**

```swift
import Foundation
import RadarKit
import SwiftData

/// Serves this device's library to linked devices.
/// `nonisolated`: with approachable concurrency a main-actor class would get a main-actor conformance,
/// which cannot be used as a `Sendable` provider from RadarKit.
nonisolated final class LibraryRadarProvider: RadarLibraryProvider {
    nonisolated func books() async -> [RemoteBook] {
        await MainActor.run { LibraryStore.shared.radarBooks() }
    }

    nonisolated func cover(bookID: String) async -> Data? {
        await MainActor.run { LibraryStore.shared.radarBook(id: bookID)?.coverData }
    }

    nonisolated func fileURL(bookID: String) async -> URL? {
        await MainActor.run {
            LibraryStore.shared.radarBook(id: bookID).flatMap { LibraryStore.shared.url(for: $0) }
        }
    }

    nonisolated func contentHash(bookID: String) async -> String? {
        await MainActor.run { LibraryStore.shared.radarBook(id: bookID)?.contentHash }
    }
}

extension LibraryStore {
    func radarBooks() -> [RemoteBook] {
        let books = (try? context.fetch(FetchDescriptor<Book>(sortBy: [SortDescriptor(\.title)]))) ?? []
        return books.compactMap { url(for: $0) == nil ? nil : RemoteBook(book: $0) }
    }

    func radarBook(id: String) -> Book? {
        UUID(uuidString: id).flatMap { book(uid: $0) }
    }

    /// Fills in `contentHash` for books added before Book Radar existed.
    func indexContentHashes() async {
        let missing = FetchDescriptor<Book>(predicate: #Predicate { $0.contentHash == nil })
        guard let books = try? context.fetch(missing), !books.isEmpty else { return }
        for (index, book) in books.enumerated() {
            guard let url = url(for: book) else { continue }
            book.contentHash = await Task.detached(priority: .utility) { try? FileHasher.sha256(of: url) }.value
            if index % 20 == 19 { try? context.save() }
        }
        try? context.save()
    }
}

extension RemoteBook {
    init(book: Book) {
        self.init(id: book.uid.uuidString, title: book.title, author: book.author, format: book.formatRaw,
                  fileName: book.fileName, fileSize: book.fileSize, progress: book.progress,
                  locatorJSON: book.locatorJSON, contentHash: book.contentHash)
    }
}
```

- [ ] **Step 4: Write `Lukusali/Radar/DeviceIdentity.swift`**

```swift
import Foundation
import RadarKit
#if os(iOS)
import UIKit
#endif

extension DeviceInfo {
    /// This device: a random ID made on first use, and the name the system gives it.
    static var current: DeviceInfo {
        let defaults = UserDefaults.standard
        let id: String
        if let saved = defaults.string(forKey: "radar.deviceID") {
            id = saved
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: "radar.deviceID")
        }
        #if os(macOS)
        let name = Host.current().localizedName ?? "Mac"
        #else
        let name = UIDevice.current.name
        #endif
        return DeviceInfo(id: id, name: name)
    }
}
```

- [ ] **Step 5: Write `Lukusali/Radar/LinkedDeviceStore.swift`**

All linked devices are kept as one Keychain item (a JSON array): reading several items at once is not supported by the file-based keychain the sandboxed Mac app uses.

```swift
import Foundation
import RadarKit
import Security

nonisolated protocol LinkedDeviceStore: Sendable {
    func all() -> [LinkedDevice]
    func save(_ device: LinkedDevice) throws
    func remove(id: String) throws
}

nonisolated struct KeychainError: Error {
    let status: OSStatus
}

/// Linked devices and their keys, in the Keychain, never synchronized to other devices.
nonisolated struct KeychainLinkedDeviceStore: LinkedDeviceStore {
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.lukusali.radar",
        kSecAttrAccount as String: "linked-devices",
    ]

    func all() -> [LinkedDevice] {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return [] }
        return ((try? JSONDecoder().decode([LinkedDevice].self, from: data)) ?? []).sorted { $0.name < $1.name }
    }

    func save(_ device: LinkedDevice) throws {
        var devices = all().filter { $0.id != device.id }
        devices.append(device)
        try write(devices)
    }

    func remove(id: String) throws {
        try write(all().filter { $0.id != id })
    }

    private func write(_ devices: [LinkedDevice]) throws {
        SecItemDelete(query as CFDictionary)
        guard !devices.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = try JSONEncoder().encode(devices)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
```

- [ ] **Step 5b: Add the permissions to `project.yml`**

In `Lukusali-iOS:` → `info:` → `properties:`, after `ITSAppUsesNonExemptEncryption: false`, add:

```yaml
        NSLocalNetworkUsageDescription: Lukusali finds your other devices nearby so you can copy books between them.
        NSBonjourServices: [_lukusali._tcp]
```

Add the same two lines in `Lukusali-macOS:` → `info:` → `properties:`. In `Lukusali-macOS:` → `entitlements:` → `properties:` add:

```yaml
        com.apple.security.network.server: true
```

`ITSAppUsesNonExemptEncryption` stays `false`: the radar only uses encryption that ships with the operating system (CryptoKit) to protect the person's own data between their own devices, which is exempt.

- [ ] **Step 6: Build both platforms**

Run the build check. Expected: `MAC BUILD OK` and `IOS BUILD OK`.

- [ ] **Step 7: Run the RadarKit tests again**

Run the test command. Expected: `** TEST SUCCEEDED **`, 27 tests passed.

- [ ] **Step 8: Commit**

```bash
git add project.yml Lukusali/Models/Models.swift Lukusali/Library/LibraryStore.swift Lukusali/Radar
git commit -m "Hash library books and store linked devices in the Keychain

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: PeerService

**Files:**
- Create: `Lukusali/Radar/PeerService.swift`

**Interfaces:**
- Consumes: `DeviceInfo.current`, `LinkedDeviceStore`, `KeychainLinkedDeviceStore`, `LibraryRadarProvider` (Task 7); `NWTransport`, `PairingFlow`, `Handshake`, `RadarServer`, `SecureSession`, `RadarProtocol` (RadarKit); `RadarDownloads.shared.peersChanged(nearbyIDs:)` (Task 9, which this task also stubs, see Step 1).
- Produces (all MainActor):
  - `PeerService.shared`; `struct NearbyPeer: Identifiable, Equatable { id, name, endpoint: NWEndpoint, isLinking }`.
  - Observable state: `nearby: [NearbyPeer]`, `linked: [LinkedDevice]`, `isLinking: Bool`, `codePrompt: CodePrompt?` (`struct CodePrompt: Equatable { code, peerName }`), `localNetworkDenied: Bool`, and `me: DeviceInfo`.
  - `start()`, `startIfLinked()`, `stop()`, `refresh()`, `startLinking()`, `stopLinking()`, `answerCode(_ match: Bool)`, `link(with:) async throws`, `unlink(_ id: String)`, `openSession(to peerID: String) async throws -> SecureSession`.

- [ ] **Step 1: Stub the download hook so this task builds on its own**

Create `Lukusali/Radar/RadarDownloads.swift` with only:

```swift
import Foundation

@Observable
final class RadarDownloads {
    static let shared = RadarDownloads()
    func peersChanged(nearbyIDs: Set<String>) {}
}
```

Task 9 replaces this file.

- [ ] **Step 2: Write `Lukusali/Radar/PeerService.swift`**

```swift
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
    @ObservationIgnored private var codeAnswer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var isHostingLink = false

    init(store: any LinkedDeviceStore = KeychainLinkedDeviceStore(),
         provider: any RadarLibraryProvider = LibraryRadarProvider()) {
        self.me = DeviceInfo.current
        self.store = store
        self.provider = provider
        self.linked = store.all()
    }

    private static func parameters() -> NWParameters {
        let parameters = NWParameters.tcp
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
            Task { @MainActor in self?.accept(connection) }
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
                switch try await transport.receiveMessage() {
                case .pairHello(let joiner, let commitment):
                    // One linking attempt at a time, and only while this device is showing Link Device.
                    guard isLinking, !isHostingLink else {
                        await transport.close()
                        return
                    }
                    isHostingLink = true
                    defer { isHostingLink = false }
                    let device = try await PairingFlow.host(over: transport, me: me, joiner: joiner, commitment: commitment) { code, peer in
                        await self.confirm(code: code, peerName: peer.name)
                    }
                    await transport.close()
                    try store.save(device)
                    linked = store.all()
                    stopLinking()
                case .hello(let client, let nonce):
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
    private func confirm(code: String, peerName: String) async -> Bool {
        codeAnswer?.resume(returning: false)
        codePrompt = CodePrompt(code: code, peerName: peerName)
        return await withCheckedContinuation { codeAnswer = $0 }
    }

    func answerCode(_ match: Bool) {
        codePrompt = nil
        codeAnswer?.resume(returning: match)
        codeAnswer = nil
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
        nearby = results.compactMap { result -> NearbyPeer? in
            guard case .bonjour(let txt) = result.metadata, let id = txt["id"], id != me.id else { return nil }
            return NearbyPeer(id: id, name: txt["name"] ?? "Lukusali", endpoint: result.endpoint, isLinking: txt["link"] == "1")
        }
        .sorted { $0.name < $1.name }
        RadarDownloads.shared.peersChanged(nearbyIDs: Set(nearby.map(\.id)))
    }

    private func browserChanged(_ state: NWBrowser.State) {
        // -65570 is kDNSServiceErr_PolicyDenied: the person turned off Local Network access.
        switch state {
        case .waiting(.dns(-65570)), .failed(.dns(-65570)):
            localNetworkDenied = true
        case .ready:
            localNetworkDenied = false
        case .failed:
            restartLater()
        default:
            break
        }
    }

    // MARK: Linking

    func startLinking() {
        start()
        isLinking = true
        listener?.service = advertisedService()
    }

    func stopLinking() {
        isLinking = false
        if codePrompt != nil { answerCode(false) }
        listener?.service = advertisedService()
    }

    /// Links with a device that is waiting in Link Device. Both devices show the same code for the person to compare.
    func link(with peer: NearbyPeer) async throws {
        let transport = NWTransport(NWConnection(to: peer.endpoint, using: Self.parameters()))
        try await transport.start()
        let device: LinkedDevice
        do {
            device = try await PairingFlow.join(over: transport, me: me) { code, host in
                await self.confirm(code: code, peerName: host.name)
            }
        } catch {
            if codePrompt != nil { answerCode(false) }
            throw error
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
        try await transport.start()
        return try await Handshake.connect(over: transport, me: me, link: link)
    }
}
```

- [ ] **Step 3: Build both platforms**

Run the build check. Expected: `MAC BUILD OK` and `IOS BUILD OK`. If the compiler rejects the `.dns(-65570)` patterns, replace that `switch` with:

```swift
        if case .waiting(let error) = state, case .dns(let code) = error, code == -65570 { localNetworkDenied = true }
        if case .failed(let error) = state, case .dns(let code) = error, code == -65570 { localNetworkDenied = true }
        if case .ready = state { localNetworkDenied = false }
        if case .failed = state { restartLater() }
```

- [ ] **Step 4: Commit**

```bash
git add Lukusali/Radar/PeerService.swift Lukusali/Radar/RadarDownloads.swift
git commit -m "Find, link and answer nearby devices

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: Downloads with resume and import

**Files:**
- Replace: `Lukusali/Radar/RadarDownloads.swift`

**Interfaces:**
- Consumes: `PeerService.shared.openSession(to:)` (Task 8); `RadarClient.download`, `FileHasher`, `RadarError`, `RemoteBook` (RadarKit); `LibraryStore.shared.importFiles(_:)`, `LibraryStore.shared.context`, `Book.contentHash` (Task 7).
- Produces (MainActor): `RadarDownloads.shared`; `enum State: Equatable { case downloading(Double), paused, failed(String) }`; `states: [String: State]` keyed by the remote book ID; `download(_ book: RemoteBook, from peerID: String, peerName: String)`; `retry(_ id: String)`; `peersChanged(nearbyIDs:)`.

- [ ] **Step 1: Write `Lukusali/Radar/RadarDownloads.swift`**

```swift
import Foundation
import RadarKit

/// Downloads books from linked devices: pauses when a device goes away, resumes when it is back,
/// checks the hash and adds the book to the library.
@Observable
final class RadarDownloads {
    static let shared = RadarDownloads()

    enum State: Equatable {
        case downloading(Double)
        case paused
        case failed(String)
    }

    private struct Item {
        let book: RemoteBook
        let peerID: String
        let peerName: String
    }

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var items: [String: Item] = [:]
    @ObservationIgnored private var running: Set<String> = []

    static var partialFolder: URL { URL.cachesDirectory.appending(path: "Radar") }

    func download(_ book: RemoteBook, from peerID: String, peerName: String) {
        items[book.id] = Item(book: book, peerID: peerID, peerName: peerName)
        start(book.id)
    }

    func retry(_ id: String) {
        start(id)
    }

    func peersChanged(nearbyIDs: Set<String>) {
        for (id, item) in items where states[id] == .paused && nearbyIDs.contains(item.peerID) {
            start(id)
        }
    }

    private func start(_ id: String) {
        guard let item = items[id], !running.contains(id) else { return }
        running.insert(id)
        states[id] = .downloading(0)
        Task {
            await run(item)
            running.remove(id)
        }
    }

    private func run(_ item: Item) async {
        let fm = FileManager.default
        let book = item.book
        try? fm.createDirectory(at: Self.partialFolder, withIntermediateDirectories: true)
        let partial = Self.partialFolder.appending(path: "\(item.peerID)-\(book.id).part")
        let total = Double(max(book.fileSize, 1))
        do {
            let session = try await PeerService.shared.openSession(to: item.peerID)
            let expected: String
            do {
                expected = try await RadarClient.download(session, bookID: book.id, expectedSize: book.fileSize, to: partial) { written in
                    Task { @MainActor in
                        if case .downloading? = self.states[book.id] {
                            self.states[book.id] = .downloading(min(Double(written) / total, 1))
                        }
                    }
                }
            } catch {
                await session.close()
                throw error
            }
            await session.close()
            let actual = try await Task.detached(priority: .utility) { try FileHasher.sha256(of: partial) }.value
            guard actual == expected else { throw RadarError.hashMismatch }

            let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: Self.safeFileName(book.fileName))
            try fm.moveItem(at: partial, to: file)
            let imported = await LibraryStore.shared.importFiles([file])
            try? fm.removeItem(at: folder)
            if let local = imported.first {
                local.contentHash = actual
                if local.progress == 0 {
                    local.progress = book.progress
                    local.locatorJSON = book.locatorJSON
                }
                try? LibraryStore.shared.context.save()
            }
            items[book.id] = nil
            states[book.id] = nil
        } catch {
            let state = Self.state(for: error, peerName: item.peerName)
            states[book.id] = state
            if case .failed = state {
                items[book.id] = nil
                try? fm.removeItem(at: partial)
            }
        }
    }

    /// A lost connection pauses; everything else fails with a message.
    private static func state(for error: Error, peerName: String) -> State {
        let nsError = error as NSError
        if (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC)) {
            return .failed(String(localized: "Not enough free space for this book."))
        }
        switch error {
        case RadarError.peer(.notFound, _):
            return .failed(String(localized: "This book is no longer on \(peerName)."))
        case RadarError.hashMismatch, RadarError.protocolViolation, RadarError.peer(.badRequest, _):
            return .failed(String(localized: "The book arrived damaged. Try again."))
        default:
            return .paused
        }
    }

    private static func safeFileName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Book" : cleaned
    }
}
```

- [ ] **Step 2: Build both platforms**

Run the build check. Expected: `MAC BUILD OK` and `IOS BUILD OK`.

- [ ] **Step 3: Commit**

```bash
git add Lukusali/Radar/RadarDownloads.swift
git commit -m "Download books from linked devices with resume

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: Devices screens, tab and settings

**Files:**
- Create: `Lukusali/Radar/RadarViews.swift`
- Modify: `Lukusali/App/RootView.swift` (`AppTab`, the Sources section, TabView modifiers)
- Modify: `Lukusali/Settings/SettingsView.swift` (Library section, new Linked Devices section)

**Interfaces:**
- Consumes: `PeerService` (Task 8), `RadarDownloads` (Task 9), `RadarClient`, `SerialGate`, `SecureSession`, `RemoteBook`, `RadarError` (RadarKit); `GeneratedCover`, `ImageUtil`, `BookFormat`, `Book`, `LibraryStore.indexContentHashes()` (app).
- Produces: `DevicesView`, `DeviceLibraryView(peerID:name:)`, `RemoteBookCell`, `LinkingSheet`, `RemoteCoverLoader`, `DeviceRow`, `LocalNetworkDeniedView`; `AppTab.devices`.

- [ ] **Step 1: Write `Lukusali/Radar/RadarViews.swift`**

```swift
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

// MARK: - Linking sheets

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
    @ObservationIgnored private let gate = SerialGate()

    func attach(_ session: SecureSession) {
        self.session = session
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
        await session?.close()
        session = nil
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
                                   cover: covers.images[book.id],
                                   isInLibrary: book.contentHash.map { local.contains($0) } ?? false,
                                   state: downloads.states[book.id],
                                   download: { downloads.download(book, from: peerID, peerName: name) },
                                   retry: { downloads.retry(book.id) })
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
            guard session.peer.version <= RadarProtocol.version else {
                await session.close()
                loadError = String(localized: "\(name) has a newer Lukusali. Update Lukusali on this device to see its books.")
                return
            }
            let list = try await RadarClient.list(session)
            covers.attach(session)
            books = list
        } catch {
            loadError = String(localized: "Keep both devices close together with Lukusali open. If you unlinked this device on \(name), unlink it here too and link again.")
        }
    }
}

struct RemoteBookCell: View {
    let book: RemoteBook
    let cover: CGImage?
    let isInLibrary: Bool
    let state: RadarDownloads.State?
    let download: () -> Void
    let retry: () -> Void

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
                Button("Resume", systemImage: "arrow.clockwise", action: retry).font(.caption)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 4) {
                    Text(message).font(.caption2).foregroundStyle(.red)
                    Button("Try Again", action: download).font(.caption)
                }
            case nil:
                Button("Download", systemImage: "arrow.down.circle", action: download).font(.caption)
            }
        }
    }
}
```

- [ ] **Step 2: Add the tab in `Lukusali/App/RootView.swift`**

Change the enum:

```swift
enum AppTab: String, Hashable {
    case library, recent, favorites, bookmarks, folders, catalogs, devices, settings, search
}
```

In `RootView`, next to the other `@Environment` properties, add:

```swift
    @Environment(\.scenePhase) private var scenePhase
```

Inside `TabSection("Sources") { ... }`, after the `Tab("Catalogs", ...)` block and its `.customizationID("catalogs")`, add:

```swift
                if !isCompact {
                    Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: AppTab.devices) {
                        NavigationStack { DevicesView() }
                    }
                    .customizationID("devices")
                }
```

After `.tabViewCustomization($customization)` add:

```swift
        .task {
            PeerService.shared.startIfLinked()
            await library.indexContentHashes()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { PeerService.shared.refresh() }
        }
```

- [ ] **Step 3: Add Devices to `Lukusali/Settings/SettingsView.swift`**

Next to the other `@State` properties at the top of `SettingsView`, add:

```swift
    @State private var radar = PeerService.shared
```

In `Section("Library") { ... }`, after the `CatalogsView` link, add:

```swift
                NavigationLink { DevicesView() } label: { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
```

After the closing brace of `Section("Library")`, add:

```swift
            Section("Linked Devices") {
                if radar.linked.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                }
                ForEach(radar.linked) { link in
                    LabeledContent(link.name) {
                        Button("Unlink", role: .destructive) { radar.unlink(link.id) }
                    }
                }
            }
```

- [ ] **Step 4: Build both platforms**

Run the build check. Expected: `MAC BUILD OK` and `IOS BUILD OK`.

- [ ] **Step 5: Commit**

```bash
git add Lukusali/Radar/RadarViews.swift Lukusali/App/RootView.swift Lukusali/Settings/SettingsView.swift
git commit -m "Add the Devices section for linked devices nearby

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 11: Privacy text, spec update and the test on real devices

**Files:**
- Modify: `docs/privacy.md`
- Modify: `docs/superpowers/specs/2026-12-20-book-radar-design.md`

- [ ] **Step 1: Add the radar to `docs/privacy.md`**

In the section that lists what the app does over the network, add this paragraph:

```markdown
**Devices nearby.** If you link your own devices in Devices, Lukusali finds them over Bluetooth and Wi-Fi when they are close to each other and copies books between them directly, without the internet or any server. Only devices you linked with a six-digit code can connect, and everything they exchange is encrypted. The link keys stay in each device's Keychain.
```

- [ ] **Step 2: Bring the spec in line with the plan**

In `docs/superpowers/specs/2026-12-20-book-radar-design.md`, replace the paragraph that starts with "Every later connection uses TLS 1.3" with:

```markdown
Every later connection starts with a greeting in which both devices send a random nonce. Each derives two session keys (one per direction) from the link key and both nonces with HKDF, and everything after the greeting is sealed with ChaCha20-Poly1305 with a per-message counter. A device without the link key is refused at the greeting, or cannot read or forge anything after it. (TLS with a pre-shared key was considered: Network.framework offers it only as TLS 1.2 PSK cipher suites with keys added to the listener up front, which does not fit one key per linked device.)
```

In the User experience section, replace `with a green dot and a book count when a device is nearby ("MacBook — 214 books")` with `with a green dot when a device is nearby`.

Replace the Linking paragraph's first two sentences with: `**Linking.** "Link Device" on one device waits for the other; the other device lists "Link with MacBook". Both devices then show the same six-digit code, and the person taps Codes Match on each. After both confirm, the devices remember each other.`

In the Security section, replace step 2 with: `2. Both devices compute the code as six decimal digits from SHA-256 over both public keys and both nonces, and both show it. The person confirms on each device that the codes match; each device then sends an HMAC proof made with the new key, and stores the link only after its own person confirmed and the other device's proof checked out. Matching codes mean no one sat in between; confirming on both devices means a stranger nearby cannot link itself to either one.` and delete step 4 (three wrong codes).

Replace the `hello` bullet in the Protocol section with:

```markdown
- `hello`: device ID, device name, protocol version and a random nonce (starts at 1; a peer with a higher major version is shown as "update Lukusali"). The book count comes from `list`.
```

Replace the `fileRequest` bullet with:

```markdown
- `fileRequest(bookID, offset)`: the answer is the file from `offset` in 256 KB chunks, then `fileEnd` with the SHA-256 of the whole file.
```

Replace the Settings sentence in the Linking paragraph of the User experience section with:

```markdown
Settings lists linked devices. Unlink deletes the shared key on this device at once; from then on the other device cannot open this one's library, and its Devices screen explains that it needs to unlink and link again.
```

Replace the first line of the Testing section's unit-test bullet with:

```markdown
- Unit tests (`RadarKitTests`, which never launch the app): confirming on both devices links, cancelling on either does not, a broken commitment, a wrong proof and a malformed key are detected; records encode and decode; sessions reject a wrong key and forged frames; a download resumes from an offset; a missing book is reported.
```

- [ ] **Step 3: Run all tests and both builds**

Run the test command, then the build check. Expected: `** TEST SUCCEEDED **` (27 tests), `MAC BUILD OK`, `IOS BUILD OK`.

- [ ] **Step 4: Test on real devices**

Install the Debug build on the Mac and on the iPhone (and the iPad if at hand). Check each item and note the result:

1. On the iPhone, open Settings → Devices. iOS asks for Local Network access: allow it.
2. On the Mac, open Devices and click Link Device. On the iPhone, "Ready to Link" shows the Mac.
3. Tap it on the iPhone: both devices show the same six digits. Tap Cancel on the Mac: both sheets close and nothing is linked. Start again, tap Codes Match on both: both devices list each other under My Devices, with a green dot.
4. On the iPhone, open the Mac: its books appear with covers; books the iPhone already has show "In Library".
5. Download a large PDF. Halfway through, turn Wi-Fi and Bluetooth off on the iPhone: the book shows Resume. Turn them back on: the download continues and the book opens in the Library at the Mac's reading position.
6. Unlink the Mac on the iPhone. On the Mac, opening the iPhone's library shows the "unlink it here too" message.
7. Deny Local Network access in iOS Settings and open Devices: the explanation with Open Settings appears.
8. Library, reading and catalogs still work as before on both devices.

- [ ] **Step 5: Commit and push**

```bash
git add docs/privacy.md docs/superpowers/specs/2026-12-20-book-radar-design.md
git commit -m "Describe Book Radar in the privacy policy and update its spec

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git push origin main
```
