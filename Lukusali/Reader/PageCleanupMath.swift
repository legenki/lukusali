import Foundation

/// How the reader cleans scanned pages while drawing them.
nonisolated enum PageCleanupMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, whitenPaper, blackAndWhite
    var id: String { rawValue }
}

nonisolated struct PageCleanupSettings: Codable, Hashable, Sendable {
    var mode: PageCleanupMode = .off
    /// 0...1; how far the page moves from the original towards the cleaned page.
    var strength: Double = 0.8

    static let off = PageCleanupSettings()
    var isActive: Bool { mode != .off && strength > 0 }
}

/// The arithmetic behind page cleanup, kept apart from Core Image so it can be tested.
nonisolated enum PageCleanupMath {
    /// The paper is the colour this fraction of pixels is darker than; ink and pictures fall below it.
    static let paperPercentile = 0.95
    /// Paper darker than this is treated as this, so dark pages are not blown out.
    static let darkestPaper = 0.35
    /// Black point at full strength, per mode: values below it become black.
    static let fullBlackPoint: [PageCleanupMode: Double] = [.off: 0, .whitenPaper: 0.06, .blackAndWhite: 0.18]

    /// The value (0...1) below which `fraction` of a channel's 256-bin histogram lies.
    static func percentile(_ histogram: [Int], fraction: Double) -> Double {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return 1 }
        let target = max(1, Int((Double(total) * fraction).rounded(.up)))
        var seen = 0
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen >= target { return Double(value) / 255 }
        }
        return 1
    }

    /// The paper colour of an RGBA8 bitmap: a bright percentile of each channel.
    static func paperColor(rgba: [UInt8]) -> SIMD3<Double> {
        var r = [Int](repeating: 0, count: 256), g = r, b = r
        var i = 0
        while i + 3 < rgba.count {
            r[Int(rgba[i])] += 1
            g[Int(rgba[i + 1])] += 1
            b[Int(rgba[i + 2])] += 1
            i += 4
        }
        return SIMD3(percentile(r, fraction: paperPercentile),
                     percentile(g, fraction: paperPercentile),
                     percentile(b, fraction: paperPercentile))
    }

    /// Per-channel gains that map `paper` to white: 1 for white paper, at most `1 / darkestPaper`.
    static func whiteningGains(paper: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(1 / max(paper.x, darkestPaper), 1 / max(paper.y, darkestPaper), 1 / max(paper.z, darkestPaper))
    }

    /// Rec. 709 luminance of a colour.
    static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// Gains moved from 1 towards `gains` by `strength` (0...1).
    static func scaledGains(_ gains: SIMD3<Double>, strength: Double) -> SIMD3<Double> {
        let s = min(max(strength, 0), 1)
        return SIMD3(repeating: 1) + (gains - SIMD3(repeating: 1)) * s
    }

    /// The black point for a mode at a strength.
    static func blackPoint(for mode: PageCleanupMode, strength: Double) -> Double {
        (fullBlackPoint[mode] ?? 0) * min(max(strength, 0), 1)
    }

    /// `out = in * scale + bias`: applies `gain`, then stretches so `blackPoint` becomes 0 and 1 stays 1.
    static func channelTransform(gain: Double, blackPoint: Double) -> (scale: Double, bias: Double) {
        let bp = min(max(blackPoint, 0), 0.9)
        return (gain / (1 - bp), -bp / (1 - bp))
    }
}
