# Book Radar: see and copy books between your own devices

Date: 2026-12-20. Status: implemented on the `book-radar` branch; updated 2026-12-21 to match the code.

## Goal

A person with Lukusali on a Mac, an iPhone and an iPad can, when the devices are near each other, see the library of each of their other devices and download any book from it into the local library.

### In scope

- Devices near each other only: Bonjour discovery over Wi-Fi and peer-to-peer Wi-Fi on the local network (Bluetooth is not used), no internet, no servers, no iCloud.
- Only the person's own devices, linked once with a six-digit code.
- Browsing another device's library and downloading books from it.
- What travels with a book: the file, title, author, cover and reading position.

### Out of scope for this version

- Bookmarks and highlights (may follow later).
- Access from a distance (would need iCloud).
- Sharing with another person by link. This is a separate project, to be designed after this one, on top of the same transport.
- Running in the background: the radar works while Lukusali is open on both devices.

## User experience

**Devices section.** A new "Devices" tab in the sidebar's Sources group, next to Folders and Catalogs (`AppTab.devices`).

- The list shows linked devices, with a green dot when a device is nearby.
- Opening a device shows its library in the same cover grid as the local library, with search.
- Books the local library already has carry a checkmark ("In Library"); the app detects them by `contentHash`, so a renamed file is still recognised. Others have a Download button; while a book downloads, a progress bar shows. When it is done, the book is in the local library.

**Linking.** "Link Device" on one device waits for the other; the other device lists "Link with MacBook". Both devices then show the same six-digit code, and the person taps Codes Match on each. After both confirm, the devices remember each other. Settings lists linked devices. Unlink deletes the shared key on this device at once; from then on the other device cannot open this one's library, and its Devices screen explains that it needs to unlink and link again. As built, the joining device shows "Connecting to MacBook…" until the code appears, and after Codes Match each sheet shows "Waiting for MacBook to confirm…" until the other person confirms too.

## Components

Each unit has one job and is testable on its own. The network-independent core is the `RadarKit` framework (`RadarKit/`); the app side is in `Lukusali/Radar/`.

1. **Crypto** (`RadarKit/Crypto.swift`): key exchange, commitment, the code, the link proof, session keys and `LinkedDevice`.
2. **Linking** (`RadarKit/PairingFlow.swift`): the host and joiner sides of linking.
3. **Greeting** (`RadarKit/Handshake.swift`) and **session** (`RadarKit/SecureSession.swift`): the greeting of linked devices and the sealed channel after it.
4. **Protocol** (`RadarKit/RadarMessage.swift`, `RadarKit/Transport.swift`, `RadarKit/NWTransport.swift`): message types, records, framing and frame limits, the in-memory and Network.framework transports.
5. **Server and client** (`RadarKit/ServerClient.swift`): answers list, cover and file requests; downloads a file in chunks and resumes from a partial file.
6. **PeerService** (`Lukusali/Radar/PeerService.swift`): advertises, browses, accepts and links. It advertises only while linking or while linked to at least one device, and browses also while Devices is on screen; it opens encrypted sessions only to linked devices and publishes the set of nearby devices.
7. **Linked devices** (`Lukusali/Radar/LinkedDeviceStore.swift`) and **device identity** (`Lukusali/Radar/DeviceIdentity.swift`): the Keychain store and this device's random ID and name.
8. **Downloads** (`Lukusali/Radar/RadarDownloads.swift`): pause, resume, hash check and import.
9. **Library side** (`Lukusali/Radar/LibraryRadarProvider.swift`): what this device serves, and the content-hash pass for older books.
10. **Views** (`Lukusali/Radar/RadarViews.swift`): Devices list, device library, linking sheet, linked devices in Settings.
11. **Import**: a downloaded book goes through `LibraryStore.importFiles`, the same path as any imported file, so formats, covers and duplicates behave as today. The reading position from the other device is then written to the new `Book`.

## Linking and security

A six-digit code alone is too weak to be a key: a recorded handshake protected by it can be brute-forced offline. The code therefore only confirms a key exchange.

1. Each device makes an ephemeral X25519 key pair (CryptoKit). The connection for linking is unencrypted. Device A sends a commitment, SHA-256 of its public key and a random nonce; device B sends its public key; A then reveals its key and nonce. The commitment stops an attacker from choosing keys until a code matches.
2. Both devices compute the code as six decimal digits from SHA-256 over both public keys and both nonces, and both show it. The person confirms on each device that the codes match; each device then sends an HMAC proof made with the new key, and stores the link only after its own person confirmed and the other device's proof checked out. Each device then sends `pairSaved`; a device that cannot store the link sends an error instead, and a device that stored the link but does not hear `pairSaved` back removes it again, so a link is not left on one side only. Matching codes mean no one sat in between; confirming on both devices means a stranger nearby cannot link itself to either one.
3. Both derive a 256-bit shared key with HKDF from the X25519 secret and store it in the data protection Keychain (`kSecUseDataProtectionKeychain`, `kSecAttrSynchronizable` false, accessible after first unlock, this device only), together with the peer's device ID and name. A peer that uses this device's own ID is refused.

Every later connection starts with a greeting in which both devices send a random nonce. Each derives two session keys (one per direction) from the link key and both nonces with HKDF, and everything after the greeting is sealed with ChaCha20-Poly1305 with a per-message counter. A `hello` naming a device ID the server has no link for gets an `error(notLinked)` before the server hangs up, so the other device can tell the person to link again. The server answers any `hello` that names a linked device ID, because the greeting itself proves nothing; a device without the link key is refused at its first sealed frame, which fails to open and closes the connection, and it cannot read or forge anything. (TLS with a pre-shared key was considered: Network.framework offers it only as TLS 1.2 PSK cipher suites with keys added to the listener up front, which does not fit one key per linked device.)

## Protocol

Frames are length-prefixed (4-byte big-endian length). A frame holds a record: a tag byte, then a JSON message or a binary file chunk. Linking messages and `hello` are unencrypted; everything after `hello` is sealed.

**Limits.** An unencrypted frame (the first message, the greeting, linking) may be at most 64 KiB; a sealed frame at most 16 MiB. A device serves at most 4 sessions to one linked device and 16 in all; a session over the cap gets `error(busy)` and is closed. A session whose first sealed request does not arrive within 15 seconds is closed. A client runs at most 2 downloads from one device at a time; the rest wait as paused and start as running ones end. TCP keepalive (idle 10 s, interval 5 s, 3 probes) drops sessions of a device that walked away.

**Discovery.** The Bonjour service `_lukusali._tcp` has a random instance name kept for the installation (next to the device ID). When several endpoints are known for one `id`, a session tries each in turn. The TXT record is set again only when the linking state changes. It has `id` (the device's random ID, so linked devices recognise each other) and `v`; only while linking it also has `name` and `link=1`. Linked devices are shown by the name saved with the link.

- `hello`: device ID, device name, protocol version and a random nonce (starts at 1; a peer with a higher major version is shown as "update Lukusali"). The book count comes from `list`.
- `listRequest` / `list`: for each book its ID, title, author, format, file size, reading position (`locatorJSON`, progress) and content hash.
- `coverRequest(bookID)` / `cover`: on demand, as a cover scrolls into view.
- `fileRequest(bookID, offset)`: the answer is the file from `offset` in 256 KB chunks, then `fileEnd` with the SHA-256 of the whole file.
- `error(code, message)`: `notFound`, `busy`, `badRequest`, `failed`.

**Book identity.** A new optional `contentHash: String?` on `Book` holds the file's SHA-256, computed at import for new ones. For existing books it is filled in by a background pass that runs only once a device is linked (at launch and right after a new link), one pass at a time, skipping iCloud files that are not downloaded; the server hashes a book on demand when its hash is missing. Being optional, it needs no data migration beyond SwiftData's automatic one. The checkmark compares hashes, so a renamed file is still recognised.

## Errors

- The peer goes away: the download pauses and resumes from the received offset when the peer is back.
- A corrupted transfer: the file is written to a temporary folder and imported only if its SHA-256 matches.
- The file is gone on the other device: a clear message ("This book is no longer on MacBook").
- No disk space: a clear message instead of a silent failure.
- Local network access denied: a screen that explains why it is needed, with a button to Settings.

## Platform requirements

- Info.plist: `NSLocalNetworkUsageDescription` and `NSBonjourServices` with `_lukusali._tcp`.
- macOS entitlement `com.apple.security.network.server`.
- `docs/privacy.md`: a paragraph saying books move only between the person's linked devices, directly, without servers. The App Privacy answer stays "Data Not Collected".

## Testing

- Unit tests (`RadarKitTests`, which never launch the app):
  - Crypto: the code, commitment, link key, proof and session keys; a wrong key, forged, reflected and replayed frames are rejected; concurrent sends stay in order.
  - Linking: confirming on both devices links, cancelling on either does not; a broken commitment, a wrong proof, a malformed key, a peer with this device's own ID and an oversized linking message are rejected; a joiner that disconnects cancels.
  - Greeting: linked devices talk; an unlinked device, a wrong key and an answer from another device are refused.
  - Protocol: records and length prefixes round-trip; oversized frames are rejected, with the 64 KiB limit for unencrypted messages and 16 MiB for sealed frames.
  - Server and client: list and cover; a download arrives whole and resumes from a partial file; oversized streams, larger partials, offsets past the end and missing books are handled; a silent client is closed after the first-request timeout.
  - Network.framework over loopback: a book transfers between two transports; an oversized first message is refused before its body arrives; `start` times out with nobody listening.
- Integration test with two `PeerService` instances: not written. Discovery, linking and transfer between real devices are left to the manual checklist.
- By hand: Mac, iPhone and iPad, including walking out of range in the middle of a download.
