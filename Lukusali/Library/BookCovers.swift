import SwiftUI

// MARK: - Cover

struct BookCoverView: View {
    let book: Book
    /// Draws the book ajar with its pages and ribbon (a book in progress).
    var open: Bool = false

    var body: some View {
        if open {
            OpenBookCover { face }
        } else {
            face
        }
    }

    private var face: some View {
        Color.clear
            .aspectRatio(0.68, contentMode: .fit)
            .overlay {
                if let img = CoverCache.shared.image(for: book.uid.uuidString, data: book.coverData) {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    GeneratedCover(title: book.title, author: book.author, format: book.format)
                }
            }
            .hardbackFinish()
    }
}

struct GeneratedCover: View {
    let title: String
    let author: String
    let format: BookFormat

    private var hue: Double {
        let h = title.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Double(h % 360) / 360
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.62),
                                    Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: format.symbol).font(.caption).opacity(0.8)
                Spacer()
                Text(title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(5)
                Text(author).font(.caption2).opacity(0.8).lineLimit(2)
            }
            .foregroundStyle(.white)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// Makes a flat cover look like a hardback: a shaded spine, a soft sheen, a two-layer shadow,
/// tight corners at the spine and rounder ones at the outer edge.
struct HardbackFinish: ViewModifier {
    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                           bottomTrailingRadius: 5, topTrailingRadius: 5, style: .continuous)
        content
            .overlay(alignment: .leading) {
                LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0),
                                       .init(color: .black.opacity(0.1), location: 0.6),
                                       .init(color: .white.opacity(0.18), location: 0.75),
                                       .init(color: .white.opacity(0), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 8)
            }
            .overlay {
                LinearGradient(colors: [.white.opacity(0.12), .clear, .black.opacity(0.18)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
    }
}

extension View {
    func hardbackFinish() -> some View { modifier(HardbackFinish()) }
}

/// A book being read: the cover sits ajar over a cream page block, with a ribbon at the reader's place.
struct OpenBookCover<Cover: View>: View {
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        // Proportions from the mockup: pages are 108% of the cover's width, offset 24% to the right.
        cover()
            .background(alignment: .leading) {
                GeometryReader { proxy in
                    let w = proxy.size.width, h = proxy.size.height
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(LinearGradient(stops: [.init(color: Color(light: 0xE4D8C2, dark: 0xE9DFCC), location: 0),
                                                         .init(color: Color(light: 0xF3EADB, dark: 0xF6EEDF), location: 0.85),
                                                         .init(color: Color(light: 0xD2C4AB, dark: 0xD8CBB4), location: 1)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: w * 1.08, height: h * 0.97)
                            .offset(x: w * 0.24, y: h * 0.03)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
                        // Fine page edges on the right.
                        ForEach(0..<4, id: \.self) { i in
                            Rectangle().fill(Color(light: 0xBFAE93, dark: 0xBFAE93).opacity(0.4))
                                .frame(width: 1, height: h * 0.92)
                                .offset(x: w * 1.22 + CGFloat(i) * 1.6, y: h * 0.055)
                        }
                        // Ribbon hanging below the pages.
                        RibbonShape().fill(ReadingRoom.accentDeep)
                            .frame(width: max(6, w * 0.08), height: h * 0.16)
                            .offset(x: w * 1.0, y: h * 0.98)
                    }
                }
            }
            .overlay(alignment: .trailing) {
                // The shadow where the cover meets the pages.
                LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 10)
                    .offset(x: 10)
                    .allowsHitTesting(false)
            }
            .padding(.trailing, 30)
            .padding(.bottom, 14)
    }
}

/// A bookmark ribbon with a notched end.
struct RibbonShape: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.width * 0.5))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
