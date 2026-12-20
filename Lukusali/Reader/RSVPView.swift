import SwiftUI

/// Rapid serial visual presentation: one word at a time with an optimal recognition point.
struct RSVPView: View {
    let engine: any ReaderEngine
    let language: String?
    @Environment(\.dismiss) private var dismiss
    @State private var settings = SettingsStore.shared
    @State private var words: [String] = []
    @State private var index = 0
    @State private var playing = false
    @State private var loading = true
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Spacer()
                if loading {
                    ProgressView()
                } else if words.isEmpty {
                    ContentUnavailableView("No Text", systemImage: "text.badge.xmark")
                } else {
                    wordView(words[min(index, words.count - 1)])
                        .frame(maxWidth: .infinity)
                        .frame(height: 90)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle() }
                    ProgressView(value: Double(index), total: Double(max(1, words.count - 1)))
                        .padding(.horizontal, 40)
                }
                Spacer()
                GlassEffectContainer {
                    VStack(spacing: 16) {
                        HStack(spacing: 30) {
                            Button { jump(-10) } label: { Image(systemName: "gobackward.10") }
                            Button { toggle() } label: {
                                Image(systemName: playing ? "pause.fill" : "play.fill").font(.title).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.glassProminent)
                            Button { jump(10) } label: { Image(systemName: "goforward.10") }
                        }
                        .font(.title2)
                        HStack {
                            Text("\(Int(settings.reader.rsvpWPM)) wpm").monospacedDigit().frame(width: 80, alignment: .leading)
                            Slider(value: $settings.reader.rsvpWPM, in: 100...1000, step: 25)
                        }
                    }
                    .padding(20)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                }
                .padding()
            }
            .navigationTitle("Speed Reading")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { stop(); dismiss() } } }
        }
        .task { await load() }
        .onDisappear(perform: stop)
    }

    private func wordView(_ word: String) -> some View {
        let chars = Array(word)
        let orp = Self.orp(chars.count)
        let before = String(chars.prefix(orp))
        let pivot = chars.indices.contains(orp) ? String(chars[orp]) : ""
        let after = chars.count > orp + 1 ? String(chars[(orp + 1)...]) : ""
        return HStack(spacing: 0) {
            Text(before).frame(maxWidth: .infinity, alignment: .trailing)
            Text(pivot).foregroundStyle(.red)
            Text(after).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 44, weight: .medium, design: .serif))
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .overlay(alignment: .top) { Rectangle().fill(.secondary).frame(width: 2, height: 10).offset(y: -14) }
    }

    static func orp(_ length: Int) -> Int {
        switch length {
        case 0...1: 0
        case 2...5: 1
        case 6...9: 2
        case 10...13: 3
        default: 4
        }
    }

    private func load() async {
        let unit = await engine.speechUnit(fromVisible: true)
        words = (unit?.text ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
        loading = false
    }

    private func toggle() { playing ? stop() : play() }

    private func play() {
        guard !words.isEmpty else { return }
        playing = true
        task = Task {
            while !Task.isCancelled && playing {
                if index >= words.count - 1 {
                    if await engine.advanceForSpeech(), let next = await engine.speechUnit(fromVisible: false) {
                        words = next.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                        index = 0
                        continue
                    }
                    playing = false
                    return
                }
                let w = words[index]
                var delay = 60.0 / settings.reader.rsvpWPM
                if let last = w.last, ".!?;:…".contains(last) { delay *= 2.2 } else if w.last == "," { delay *= 1.5 }
                if w.count > 9 { delay *= 1.3 }
                try? await Task.sleep(for: .seconds(delay))
                if !Task.isCancelled { index += 1 }
            }
        }
    }

    private func stop() {
        playing = false
        task?.cancel()
    }

    private func jump(_ d: Int) { index = max(0, min(words.count - 1, index + d)) }
}
