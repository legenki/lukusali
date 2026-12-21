import SwiftUI
import RadarKit
import SwiftData
import UniformTypeIdentifiers

struct SettingsBackup: Codable {
    var version = 1
    var reader: ReaderSettings
    /// Written by versions that had OPDS catalogs. Old backups still import; their catalogs are ignored.
    var catalogs: [Catalog]? = nil
    struct Catalog: Codable { var title: String; var url: String }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct SettingsView: View {
    @State private var store = SettingsStore.shared
    @State private var library = LibraryStore.shared
    @Query private var books: [Book]
    @State private var exporting = false
    @State private var importing = false
    @State private var backup: BackupDocument?
    @State private var message: String?
    @State private var confirmReset = false
    @State private var confirmClearActivity = false
    @State private var radar = PeerService.shared
    @State private var unlinking: LinkedDevice?

    var body: some View {
        Form {
            Section("Reading") {
                Picker("Default theme", selection: $store.reader.theme) {
                    ForEach(ReaderTheme.allCases) { Text($0.title).tag($0) }
                }
                Picker("Font", selection: $store.reader.fontID) {
                    ForEach(ReaderFont.all) { Text($0.name).tag($0.id) }
                }
                Stepper("Font size: \(Int(store.reader.fontSize)) pt", value: $store.reader.fontSize, in: 10...48)
                Picker("Layout", selection: $store.reader.layout) {
                    ForEach(ReadingLayout.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Tap zones turn pages", isOn: $store.reader.tapZones)
                Toggle("Keep screen on", isOn: $store.reader.keepScreenOn)
                Toggle("Progress footer", isOn: $store.reader.showProgressFooter)
            }
            Section("PDF") {
                Picker("Page layout", selection: $store.reader.pdfLayout) {
                    ForEach(PDFLayout.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Apply reading theme to PDF", isOn: $store.reader.pdfApplyTheme)
            }
            Section("Read Aloud") {
                LabeledContent("Speed") { Slider(value: $store.reader.ttsRate, in: 0...1) }
                NavigationLink("Voice") { VoicePicker(selection: $store.reader.ttsVoiceID, language: nil) }
            }
            Section("Library") {
                NavigationLink { FoldersView() } label: { Label { Text("Folders") } icon: { IconTile("folder", selected: false, size: 24) } }
                Button { Task { await library.scanAll() } } label: { Label { Text("Rescan Library") } icon: { IconTile("arrow.clockwise", selected: false, size: 24) } }
                    .disabled(library.isScanning)
                Button { library.clearCaches(); message = String(localized: "Cache cleared.") } label: {
                    Label { Text("Clear Rendering Cache") } icon: { IconTile("trash", selected: false, size: 24) }
                }
                LabeledContent("Books", value: "\(books.count)")
            }
            Section {
                Button("Clear Reading Activity", role: .destructive) { confirmClearActivity = true }
            } header: {
                Text("Reading Activity")
            } footer: {
                Text("Minutes and pages read are counted on this device only.")
            }
            .confirmationDialog("Clear all reading activity?", isPresented: $confirmClearActivity, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { LibraryStore.shared.clearReadingActivity() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Minutes, pages and reading speeds will be deleted from this device.")
            }
            Section("Linked Devices") {
                if radar.linked.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                }
                ForEach(radar.linked) { link in
                    LabeledContent(link.name) {
                        Button("Unlink", role: .destructive) { unlinking = link }
                    }
                }
            }
            .confirmationDialog("Unlink \(unlinking?.name ?? "")?",
                                isPresented: Binding(get: { unlinking != nil }, set: { if !$0 { unlinking = nil } }),
                                titleVisibility: .visible,
                                presenting: unlinking) { link in
                Button("Unlink", role: .destructive) { radar.unlink(link.id) }
            } message: { link in
                Text("\(link.name) will no longer be able to see this library, and you will need to link again to see its books.")
            }
            Section("Backup") {
                Button { makeBackup() } label: { Label { Text("Export Settings…") } icon: { IconTile("square.and.arrow.up", selected: false, size: 24) } }
                Button { importing = true } label: { Label { Text("Import Settings…") } icon: { IconTile("square.and.arrow.down", selected: false, size: 24) } }
                Button("Reset Reading Settings", role: .destructive) { confirmReset = true }
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                Text("Lukusali is a native reader for PDF, EPUB, FB2, MOBI, DjVu, TXT, RTF, DOCX, HTML and CBZ with read aloud, speed reading and hands-free scrolling. Its feature set is inspired by Librera Reader.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .readingRoomBackground()
        .fileExporter(isPresented: $exporting, document: backup, contentType: .json, defaultFilename: "Lukusali Settings") { result in
            if case .failure(let e) = result { message = e.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { restore(url) }
        }
        .alert("Reset all reading settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { store.reset() }
            Button("Cancel", role: .cancel) {}
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }

    private func makeBackup() {
        let b = SettingsBackup(reader: store.reader)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(b) else { return }
        backup = BackupDocument(data: data)
        exporting = true
    }

    private func restore(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let b = try? JSONDecoder().decode(SettingsBackup.self, from: data) else {
            message = String(localized: "This file is not a Lukusali backup.")
            return
        }
        store.reader = b.reader
        message = String(localized: "Settings restored.")
    }
}
