import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Device previews on disk: Application Support/DevicePreviews/<device id>/preview.json plus cover JPEGs.
@MainActor
final class DevicePreviewStore {
    static let shared = DevicePreviewStore()
    /// Covers are stored with their long side at most this many pixels.
    static let coverLongSide: CGFloat = 400

    private var cache: [String: DevicePreview] = [:]

    private var root: URL {
        URL.applicationSupportDirectory.appending(path: "DevicePreviews", directoryHint: .isDirectory)
    }

    private func folder(_ deviceID: String) -> URL {
        // Device ids are random identifiers; keep only safe characters in the folder name.
        let safe = String(deviceID.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" })
        return root.appending(path: safe.isEmpty ? "unknown" : safe, directoryHint: .isDirectory)
    }

    func preview(for deviceID: String) -> DevicePreview? {
        if let cached = cache[deviceID] { return cached }
        let url = folder(deviceID).appending(path: "preview.json")
        guard let data = try? Data(contentsOf: url),
              let preview = try? JSONDecoder().decode(DevicePreview.self, from: data) else { return nil }
        cache[deviceID] = preview
        return preview
    }

    func coverURL(deviceID: String, entry: DevicePreview.Entry) -> URL? {
        // Only a plain file name, so a tampered preview.json cannot point outside the folder.
        guard let file = entry.coverFile else { return nil }
        let name = (file as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { return nil }
        return folder(deviceID).appending(path: name)
    }

    /// Replaces the device's preview in one step: writes a new folder, then swaps it in.
    func save(_ preview: DevicePreview, covers: [String: Data]) {
        var preview = preview
        let fm = FileManager.default
        let target = folder(preview.deviceID)
        let staging = root.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for i in preview.entries.indices {
                guard let data = covers[preview.entries[i].id], let jpeg = Self.downscaledJPEG(data) else { continue }
                let name = "cover-\(i).jpg"
                try jpeg.write(to: staging.appending(path: name))
                preview.entries[i].coverFile = name
            }
            try JSONEncoder().encode(preview).write(to: staging.appending(path: "preview.json"))
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: target)
            }
            cache[preview.deviceID] = preview
        } catch {
            try? fm.removeItem(at: staging)
        }
    }

    func remove(deviceID: String) {
        cache[deviceID] = nil
        try? FileManager.default.removeItem(at: folder(deviceID))
    }

    private static func downscaledJPEG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: coverLongSide,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
