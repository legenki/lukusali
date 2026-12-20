import Foundation

@Observable
final class RadarDownloads {
    static let shared = RadarDownloads()
    func peersChanged(nearbyIDs: Set<String>) {}
}
