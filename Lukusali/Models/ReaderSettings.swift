import Foundation
import SwiftUI

nonisolated enum ReaderTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case light, paper, sepia, gray, dark, black, custom
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .light: "Day"
        case .paper: "Paper"
        case .sepia: "Sepia"
        case .gray: "Dusk"
        case .dark: "Night"
        case .black: "Black"
        case .custom: "Custom"
        }
    }

    var backgroundHex: String {
        switch self {
        case .light: "#FFFFFF"
        case .paper: "#F7F5EE"
        case .sepia: "#F4ECD8"
        case .gray: "#4A4A4F"
        case .dark: "#1C1C1E"
        case .black: "#000000"
        case .custom: "#FFFFFF"
        }
    }

    var foregroundHex: String {
        switch self {
        case .light: "#1C1C1E"
        case .paper: "#2B2A26"
        case .sepia: "#5B4636"
        case .gray: "#E6E6E8"
        case .dark: "#E5E5E7"
        case .black: "#B8B8BE"
        case .custom: "#1C1C1E"
        }
    }

    var isDark: Bool { [.gray, .dark, .black].contains(self) }
}

nonisolated enum ReadingLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case paged, scroll
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .paged ? "Pages" : "Scroll" }
}

nonisolated enum PDFLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case continuous, single, twoUp, twoUpContinuous
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .continuous: "Continuous"
        case .single: "Single page"
        case .twoUp: "Two pages"
        case .twoUpContinuous: "Two pages, continuous"
        }
    }
}

nonisolated struct ReaderFont: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let css: String

    static let all: [ReaderFont] = [
        .init(id: "publisher", name: "Publisher", css: ""),
        .init(id: "system", name: "San Francisco", css: "-apple-system, system-ui, sans-serif"),
        .init(id: "newyork", name: "New York", css: "ui-serif, 'New York', Georgia, serif"),
        .init(id: "georgia", name: "Georgia", css: "Georgia, serif"),
        .init(id: "palatino", name: "Palatino", css: "Palatino, 'Palatino Linotype', serif"),
        .init(id: "charter", name: "Charter", css: "Charter, 'Bitstream Charter', serif"),
        .init(id: "iowan", name: "Iowan Old Style", css: "'Iowan Old Style', serif"),
        .init(id: "baskerville", name: "Baskerville", css: "Baskerville, serif"),
        .init(id: "times", name: "Times New Roman", css: "'Times New Roman', Times, serif"),
        .init(id: "avenir", name: "Avenir Next", css: "'Avenir Next', Avenir, sans-serif"),
        .init(id: "helvetica", name: "Helvetica Neue", css: "'Helvetica Neue', Helvetica, sans-serif"),
        .init(id: "rounded", name: "SF Rounded", css: "ui-rounded, -apple-system, sans-serif"),
        .init(id: "mono", name: "Menlo", css: "ui-monospace, Menlo, monospace"),
    ]

    static func find(_ id: String) -> ReaderFont { all.first { $0.id == id } ?? all[1] }
}

nonisolated struct ReaderSettings: Codable, Equatable, Sendable {
    // Appearance
    var theme: ReaderTheme = .light
    var customBackground: String = "#FFFFFF"
    var customForeground: String = "#1C1C1E"
    var useCustomLinkColor = false
    var linkColor: String = "#0A84FF"
    var dimLevel: Double = 0

    // Typography
    var fontID: String = "newyork"
    var fontSize: Double = 19
    var lineHeight: Double = 1.5
    var paragraphSpacing: Double = 0.5
    var firstLineIndent: Double = 1.2
    var horizontalMargin: Double = 28
    var verticalMargin: Double = 32
    var justify = true
    var hyphenate = true
    var dropCaps = false
    var overridePublisherStyles = true
    var customCSS: String = ""
    var forceRTL = false

    // Layout & behavior
    var layout: ReadingLayout = .paged
    var tapZones = true
    var keepScreenOn = true
    var showProgressFooter = true

    // PDF
    var pdfLayout: PDFLayout = .continuous
    var pdfHorizontal = false
    var pdfRTL = false
    var pdfApplyTheme = true
    var pdfPageShadows = true

    // Comics
    var comicRTL = false

    // Scanned pages
    /// The last page cleanup chosen in any book; books without their own choice start with it.
    var pageCleanup = PageCleanupSettings()

    // TTS
    var ttsVoiceID: String? = nil
    var ttsRate: Double = 0.5
    var ttsPitch: Double = 1.0
    var ttsHighlight = true

    // Hands-free
    var autoScrollSpeed: Double = 40
    var autoPageInterval: Double = 20
    var rsvpWPM: Double = 300

    var backgroundHex: String { theme == .custom ? customBackground : theme.backgroundHex }
    var foregroundHex: String { theme == .custom ? customForeground : theme.foregroundHex }
    var isDark: Bool {
        if theme == .custom { return Color(hex: customBackground).luminance < 0.4 }
        return theme.isDark
    }

    init() {}

    // Decode tolerantly so that new fields keep their defaults.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ current: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? current }
        theme = d(.theme, theme); customBackground = d(.customBackground, customBackground)
        customForeground = d(.customForeground, customForeground); useCustomLinkColor = d(.useCustomLinkColor, useCustomLinkColor)
        linkColor = d(.linkColor, linkColor); dimLevel = d(.dimLevel, dimLevel)
        fontID = d(.fontID, fontID); fontSize = d(.fontSize, fontSize); lineHeight = d(.lineHeight, lineHeight)
        paragraphSpacing = d(.paragraphSpacing, paragraphSpacing); firstLineIndent = d(.firstLineIndent, firstLineIndent)
        horizontalMargin = d(.horizontalMargin, horizontalMargin); verticalMargin = d(.verticalMargin, verticalMargin)
        justify = d(.justify, justify); hyphenate = d(.hyphenate, hyphenate); dropCaps = d(.dropCaps, dropCaps)
        overridePublisherStyles = d(.overridePublisherStyles, overridePublisherStyles); customCSS = d(.customCSS, customCSS)
        forceRTL = d(.forceRTL, forceRTL); layout = d(.layout, layout); tapZones = d(.tapZones, tapZones)
        keepScreenOn = d(.keepScreenOn, keepScreenOn); showProgressFooter = d(.showProgressFooter, showProgressFooter)
        pdfLayout = d(.pdfLayout, pdfLayout); pdfHorizontal = d(.pdfHorizontal, pdfHorizontal); pdfRTL = d(.pdfRTL, pdfRTL)
        pdfApplyTheme = d(.pdfApplyTheme, pdfApplyTheme); pdfPageShadows = d(.pdfPageShadows, pdfPageShadows)
        comicRTL = d(.comicRTL, comicRTL); pageCleanup = d(.pageCleanup, pageCleanup); ttsVoiceID = d(.ttsVoiceID, ttsVoiceID); ttsRate = d(.ttsRate, ttsRate)
        ttsPitch = d(.ttsPitch, ttsPitch); ttsHighlight = d(.ttsHighlight, ttsHighlight)
        autoScrollSpeed = d(.autoScrollSpeed, autoScrollSpeed); autoPageInterval = d(.autoPageInterval, autoPageInterval)
        rsvpWPM = d(.rsvpWPM, rsvpWPM)
    }
}

@Observable
final class SettingsStore {
    static let shared = SettingsStore()
    private static let key = "reader.settings.v1"

    var reader: ReaderSettings {
        didSet { if reader != oldValue { save() } }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let value = try? JSONDecoder().decode(ReaderSettings.self, from: data) {
            reader = value
        } else {
            reader = ReaderSettings()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(reader) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func reset() { reader = ReaderSettings() }
}

// MARK: - Color helpers

extension Color {
    nonisolated init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b: Double
        if s.count == 3 {
            r = Double((v >> 8) & 0xF) / 15; g = Double((v >> 4) & 0xF) / 15; b = Double(v & 0xF) / 15
        } else {
            r = Double((v >> 16) & 0xFF) / 255; g = Double((v >> 8) & 0xFF) / 255; b = Double(v & 0xFF) / 255
        }
        self.init(.sRGB, red: r, green: g, blue: b)
    }

    nonisolated var rgbComponents: (Double, Double, Double) {
        let cg = self.resolve(in: EnvironmentValues()).cgColor
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let comps = cg.converted(to: space, intent: .defaultIntent, options: nil)?.components, comps.count >= 3 {
            return (Double(comps[0]), Double(comps[1]), Double(comps[2]))
        }
        return (0, 0, 0)
    }

    nonisolated var luminance: Double {
        let (r, g, b) = rgbComponents
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    nonisolated var hexString: String {
        let (r, g, b) = rgbComponents
        func c(_ x: Double) -> Int { max(0, min(255, Int((x * 255).rounded()))) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}
