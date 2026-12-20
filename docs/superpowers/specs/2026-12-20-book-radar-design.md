# Book Radar: see and copy books between your own devices

Date: 2026-12-20. Status: design approved, not implemented.

## Goal

A person with Lukusali on a Mac, an iPhone and an iPad can, when the devices are near each other, see the library of each of their other devices and download any book from it into the local library.

### In scope

- Devices near each other only: Bluetooth and peer-to-peer Wi-Fi discovery, no internet, no servers, no iCloud.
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

- The list shows linked devices, with a green dot and a book count when a device is nearby ("MacBook — 214 books").
- Opening a device shows its library in the same cover grid as the local library, with search.
- Books the local library already has carry a checkmark. Others have a Download button; while a book downloads, a progress bar shows. When it is done, the book is in the local library.

**Linking.** "Link Device" on one device shows a six-digit code; the other device lists "MacBook is nearby — link?" and asks for the code. After a match both devices remember each other. Settings lists linked devices. Unlink deletes the shared key on this device at once; from then on the other device cannot connect to it and shows it as "Unlinked" until it is unlinked there too.

## Components

Each unit has one job and is testable on its own. New code goes in `Lukusali/Radar/`.

1. **Pairing** (`Pairing.swift`): the key exchange, the code, and the store of linked devices in the Keychain.
2. **PeerService** (`PeerService.swift`): advertises and browses at the same time with Bonjour over Bluetooth and peer-to-peer Wi-Fi; opens encrypted connections only to linked devices; publishes the set of nearby linked devices.
3. **Protocol** (`RadarProtocol.swift`): message types and framing, independent of the network.
4. **Transfer** (`Transfer.swift`): downloads a file in chunks, resumes after a break, checks the hash, hands the file to import.
5. **Views** (`RadarViews.swift`): Devices list, device library, linking sheet, linked devices in Settings.
6. **Import**: a downloaded book goes through `LibraryStore.importFiles`, the same path as any imported file, so formats, covers and duplicates behave as today. The reading position from the other device is then written to the new `Book`.

## Linking and security

A six-digit code alone is too weak to be a key: a recorded handshake protected by it can be brute-forced offline. The code therefore only confirms a key exchange.

1. Each device makes an ephemeral X25519 key pair (CryptoKit). The connection for linking is unencrypted. Device A sends a commitment, SHA-256 of its public key and a random nonce; device B sends its public key; A then reveals its key and nonce. The commitment stops an attacker from choosing keys until a code matches.
2. Both devices compute the code as six decimal digits from SHA-256 over both public keys and both nonces. The device that started linking shows it; the person types it on the other one. A match means no one sat in between.
3. Both derive a 256-bit shared key with HKDF from the X25519 secret and store it in the Keychain (`kSecAttrSynchronizable` false, accessible after first unlock), together with the peer's stable device ID and name.
4. Three wrong codes cancel the linking attempt.

Every later connection uses TLS 1.3 with that key as a pre-shared key, the identity being the device ID. A device that is not linked fails at the handshake and learns nothing about the library.

## Protocol

Messages are length-prefixed (4-byte big-endian length, then a JSON body) on the TLS connection; file chunks are length-prefixed binary.

- `hello`: device ID, device name, book count, protocol version (starts at 1; a peer with a higher major version is shown as "update Lukusali").
- `listRequest` / `list`: for each book its ID, title, author, format, file size, reading position (`locatorJSON`, progress) and content hash.
- `coverRequest(bookID)` / `cover`: on demand, as a cover scrolls into view.
- `fileRequest(bookID, offset)`: the answer is the file from `offset` in 256 KB chunks, then an end marker with the SHA-256.
- `error(code, message)`: `notFound`, `busy`, `internal`.

**Book identity.** A new optional `contentHash: String?` on `Book` holds the file's SHA-256, computed once in the background for existing books and at import for new ones. Being optional, it needs no data migration beyond SwiftData's automatic one. The checkmark compares hashes, so a renamed file is still recognised.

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

- Unit tests: a correct code links, a wrong code does not, a swapped key is detected; messages encode and decode; a download resumes from an offset; a hash mismatch is rejected.
- Integration test: two `PeerService` instances in one process find each other over loopback, link and transfer a book.
- By hand: Mac, iPhone and iPad, including walking out of range in the middle of a download.
