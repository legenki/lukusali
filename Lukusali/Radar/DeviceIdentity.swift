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
