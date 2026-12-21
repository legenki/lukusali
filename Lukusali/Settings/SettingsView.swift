import SwiftUI
import RadarKit
import SwiftData
import UniformTypeIdentifiers

struct SettingsBackup: Codable {
    var version = 1
    var reader: ReaderSettings
    var catalogs: [Catalog]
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
    @Query(sort: \OPDSCatalog.order) private var catalogs: [OPDSCatalog]
    @Query private var books: [Book]
    @Environment(\.modelContext) private var context
    @State private var exporting = false
    @State private var importing = false
    @State private var backup: BackupDocument?
    @State private var message: String?
    @State private var confirmReset = false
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
                NavigationLink { FoldersView() } label: { Label("Folders", systemImage: "folder") }
                NavigationLink { CatalogsView() } label: { Label("Catalogs", systemImage: "globe") }
                NavigationLink { DevicesView() } label: { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
                Button { Task { await library.scanAll() } } label: { Label("Rescan Library", systemImage: "arrow.clockwise") }
                    .disabled(library.isScanning)
                Button { library.clearCaches(); message = String(localized: "Cache cleared.") } label: {
                    Label("Clear Rendering Cache", systemImage: "trash")
                }
                LabeledContent("Books", value: "\(books.count)")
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
                Button { makeBackup() } label: { Label("Export Settings…", systemImage: "square.and.arrow.up") }
                Button { importing = true } label: { Label("Import Settings…", systemImage: "square.and.arrow.down") }
                Button("Reset Reading Settings", role: .destructive) { confirmReset = true }
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                Text("Lukusali is a native reader for PDF, EPUB, FB2, MOBI, TXT, RTF, DOCX, HTML and CBZ with OPDS catalogs, read aloud, speed reading and hands-free scrolling. Its feature set is inspired by Librera Reader.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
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
        let b = SettingsBackup(reader: store.reader, catalogs: catalogs.map { .init(title: $0.title, url: $0.urlString) })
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
        let existing = Set(catalogs.map(\.urlString))
        for (i, c) in b.catalogs.enumerated() where !existing.contains(c.url) {
            context.insert(OPDSCatalog(title: c.title, urlString: c.url, order: catalogs.count + i))
        }
        message = String(localized: "Settings restored.")
    }
}
