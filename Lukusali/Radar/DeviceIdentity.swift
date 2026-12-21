import Foundation
import RadarKit
#if os(macOS)
import SystemConfiguration
#else
import UIKit
#endif

extension DeviceInfo {
    /// This device: a random ID made on first use, and the name the system gives it.
    static var current: DeviceInfo { cached }

    private static let cached: DeviceInfo = {
        let defaults = UserDefaults.standard
        let id: String
        if let saved = defaults.string(forKey: "radar.deviceID") {
            id = saved
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: "radar.deviceID")
        }
        #if os(macOS)
        let name = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
        #else
        let name = UIDevice.current.name
        #endif
        return DeviceInfo(id: id, name: name)
    }()

    /// The Bonjour service instance name: random, made on first use and kept for this installation,
    /// next to the device ID. It carries no device name.
    static let serviceInstanceName: String = {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: "radar.serviceName") { return saved }
        let name = UUID().uuidString
        defaults.set(name, forKey: "radar.serviceName")
        return name
    }()
}
