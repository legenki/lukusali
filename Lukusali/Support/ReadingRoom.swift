import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The app's "Reading Room" look: warm ink in dark mode, warm paper in light mode, amber accent.
/// The reader screens keep their own themes and do not use this.
enum ReadingRoom {
    static let backgroundTop = Color(light: 0xF7F1E7, dark: 0x221B16)
    static let backgroundBottom = Color(light: 0xEFE6D8, dark: 0x120E0B)
    static let glow = Color(light: 0xE8A85C, dark: 0xE8A85C, lightOpacity: 0.14, darkOpacity: 0.16)
    static let text = Color(light: 0x2A211B, dark: 0xF3EBDD)
    static let secondaryText = Color(light: 0x2A211B, dark: 0xF3EBDD, lightOpacity: 0.6, darkOpacity: 0.55)
    static let accent = Color(light: 0xB8732E, dark: 0xE8A85C)
    static let accentDeep = Color(light: 0xA9522E, dark: 0xC8643C)
    static let positive = Color(light: 0x5E7F4C, dark: 0xA8D08D)
    static let tileTop = Color(light: 0xB3A493, dark: 0xA0907F)
    static let tileBottom = Color(light: 0x7A6B5E, dark: 0x5E5047)
    static let glassFill = Color(light: 0xFFFFFF, dark: 0xFFF4E6, lightOpacity: 0.55, darkOpacity: 0.07)
    static let glassStroke = Color(light: 0x2A211B, dark: 0xFFF4E6, lightOpacity: 0.08, darkOpacity: 0.12)

    /// Amber to terracotta: the selected tile, progress bars and the Resume button.
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [Color(light: 0xD89A55, dark: 0xF2BE78), accentDeep], startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    /// A colour that follows the system appearance. Hex values are 0xRRGGBB.
    init(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        func components(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255)
        }
        let l = components(light), d = components(dark)
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: d.0, green: d.1, blue: d.2, alpha: darkOpacity)
                : UIColor(red: l.0, green: l.1, blue: l.2, alpha: lightOpacity)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: d.0, green: d.1, blue: d.2, alpha: darkOpacity)
                : NSColor(srgbRed: l.0, green: l.1, blue: l.2, alpha: lightOpacity)
        })
        #endif
    }
}

/// The Reading Room background: a vertical gradient with a soft glow in the top-right corner.
struct ReadingRoomBackground: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [ReadingRoom.backgroundTop, ReadingRoom.backgroundBottom], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [ReadingRoom.glow, .clear], center: UnitPoint(x: 0.85, y: 0.05),
                               startRadius: 0, endRadius: max(proxy.size.width, proxy.size.height) * 0.6)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Puts the Reading Room background behind a whole screen, including lists and forms.
    func readingRoomBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            // Fill the whole screen, not just the content (an empty-state view is small).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ReadingRoomBackground() }
    }

    /// A glass card: a warm translucent fill, a hairline stroke and continuous corners.
    func readingRoomCard(radius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(ReadingRoom.glassFill, in: shape)
            .overlay(shape.strokeBorder(ReadingRoom.glassStroke, lineWidth: 1))
    }
}

/// An SF Symbol on a small rounded square with a warm gradient: amber when selected, stone otherwise.
struct IconTile: View {
    let systemImage: String
    let selected: Bool
    var size: CGFloat = 26

    init(_ systemImage: String, selected: Bool, size: CGFloat = 26) {
        self.systemImage = systemImage
        self.selected = selected
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Color(light: 0xFFF8EE, dark: 0xFFF8EE))
            .frame(width: size, height: size)
            .background {
                shape.fill(selected
                           ? ReadingRoom.accentGradient
                           : LinearGradient(colors: [ReadingRoom.tileTop, ReadingRoom.tileBottom], startPoint: .top, endPoint: .bottom))
            }
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// A thin amber line under a shelf of books that fades out at both ends.
struct ShelfLedge: View {
    var body: some View {
        LinearGradient(stops: [.init(color: ReadingRoom.accent.opacity(0), location: 0),
                               .init(color: ReadingRoom.accent.opacity(0.28), location: 0.5),
                               .init(color: ReadingRoom.accent.opacity(0), location: 1)],
                       startPoint: .leading, endPoint: .trailing)
            .frame(height: 3)
            .clipShape(Capsule())
            .accessibilityHidden(true)
    }
}
