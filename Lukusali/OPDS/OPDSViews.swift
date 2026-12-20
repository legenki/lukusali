import SwiftUI
import SwiftData

struct CatalogsView: View {
    @Query(sort: \OPDSCatalog.order) private var catalogs: [OPDSCatalog]
    @Environment(\.modelContext) private var context
    @State private var editing: OPDSCatalog?
    @State private var adding = false

    var body: some View {
        List {
            Section {
                ForEach(catalogs) { c in
                    NavigationLink {
                        if let url = c.url { OPDSFeedView(url: url, title: c.title, isRoot: true) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(c.title, systemImage: "books.vertical.circle")
                            Text(c.urlString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .contextMenu {
                        Button { editing = c } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { context.delete(c) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { context.delete(c) }
                        Button("Edit") { editing = c }.tint(.blue)
                    }
                }
                .onMove { from, to in
                    var list = catalogs
                    list.move(fromOffsets: from, toOffset: to)
                    for (i, c) in list.enumerated() { c.order = i }
                }
            } footer: {
                Text("OPDS catalogs let you browse and download books from online libraries.")
            }
        }
        .navigationTitle("Catalogs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("Add Catalog", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $adding) { CatalogEditor(catalog: nil, nextOrder: catalogs.count) }
        .sheet(item: $editing) { CatalogEditor(catalog: $0, nextOrder: catalogs.count) }
    }
}

struct CatalogEditor: View {
    let catalog: OPDSCatalog?
    let nextOrder: Int
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var url = ""

    var body: some View {
        NavigationStack {
            Form {
                if let u = catalog?.url, OPDSCredentials.login(for: u) != nil {
                    Section {
                        Button("Sign Out", role: .destructive) { OPDSCredentials.remove(for: u); dismiss() }
                    } footer: {
                        Text("Signed in as \(OPDSCredentials.login(for: u)?.user ?? "").")
                    }
                }
                TextField("Name", text: $title)
                TextField("URL", text: $url)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
            }
            .formStyle(.grouped)
            .navigationTitle(catalog == nil ? "Add Catalog" : "Edit Catalog")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var u = url.trimmingCharacters(in: .whitespaces)
                        if !u.contains("://") { u = "https://" + u }
                        let name = title.isEmpty ? (URL(string: u)?.host() ?? u) : title
                        if let catalog { catalog.title = name; catalog.urlString = u }
                        else { context.insert(OPDSCatalog(title: name, urlString: u, order: nextOrder)) }
                        dismiss()
                    }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { title = catalog?.title ?? ""; url = catalog?.urlString ?? "" }
        }
    }
}

@Observable
final class OPDSFeedModel {
    var feed: OPDSFeed?
    var entries: [OPDSEntry] = []
    var error: String?
    var needsLogin = false
    var loading = false
    var loadingMore = false
    var downloads: [String: DownloadState] = [:]

    enum DownloadState: Equatable { case running, done(UUID), failed(String) }

    func load(_ url: URL) async {
        loading = true
        defer { loading = false }
        do {
            let f = try await OPDSClient.fetch(url)
            feed = f
            entries = f.entries
            error = nil
            needsLogin = false
        } catch {
            if case OPDSError.needsLogin = error { needsLogin = true } else { needsLogin = false }
            self.error = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let next = feed?.next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let f = try? await OPDSClient.fetch(next) {
            feed?.next = f.next
            entries += f.entries.filter { e in !entries.contains { $0.id == e.id } }
        }
    }

    func download(_ entry: OPDSEntry, _ link: OPDSLink) async {
        downloads[entry.id] = .running
        do {
            let file = try await OPDSClient.download(link, title: entry.title)
            let books = await LibraryStore.shared.importFiles([file])
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            if let b = books.first {
                if b.author.isEmpty { b.author = entry.authors.joined(separator: ", ") }
                if b.summary == nil { b.summary = entry.summary }
                downloads[entry.id] = .done(b.uid)
            } else {
                downloads[entry.id] = .failed(LibraryStore.shared.lastError ?? String(localized: "Import failed"))
            }
        } catch {
            downloads[entry.id] = .failed(error.localizedDescription)
        }
    }
}

struct OPDSFeedView: View {
    let url: URL
    let title: String
    /// A catalog's root shows the name the user knows it by, not the feed's own title.
    var isRoot = false
    @State private var model = OPDSFeedModel()
    @State private var query = ""
    @State private var signingIn = false

    var body: some View {
        List {
            if let error = model.error {
                if model.needsLogin {
                    ContentUnavailableView {
                        Label("Sign In Required", systemImage: "person.badge.key")
                    } description: { Text(error) } actions: {
                        Button("Sign In") { signingIn = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView {
                        Label("Can't Load Catalog", systemImage: "wifi.exclamationmark")
                    } description: { Text(error) } actions: {
                        Button("Try Again") { Task { await model.load(url) } }
                    }
                }
            }
            ForEach(model.entries) { entry in
                if let nav = entry.navigation {
                    NavigationLink {
                        OPDSFeedView(url: nav.href, title: entry.title)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                            if let s = entry.summary { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    }
                } else if entry.isPublication {
                    OPDSPublicationRow(entry: entry, model: model)
                        .onAppear { if entry.id == model.entries.last?.id { Task { await model.loadMore() } } }
                }
            }
            if model.loadingMore { HStack { Spacer(); ProgressView(); Spacer() } }
        }
        .overlay { if model.loading && model.entries.isEmpty { ProgressView() } }
        .navigationTitle(!isRoot && model.feed?.title.isEmpty == false ? model.feed!.title : title)
        .modifier(OPDSSearchModifier(enabled: model.feed?.searchLink != nil, query: $query) { q in
            guard let link = model.feed?.searchLink,
                  let u = try? await OPDSClient.searchURL(for: link, query: q) else { return }
            await model.load(u)
        })
        .refreshable { await model.load(url) }
        .sheet(isPresented: $signingIn) {
            OPDSSignInSheet(url: url) { Task { await model.load(url) } }
        }
        .task { if model.feed == nil { await model.load(url) } }
    }
}

private struct OPDSSearchModifier: ViewModifier {
    let enabled: Bool
    @Binding var query: String
    var run: (String) async -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .searchable(text: $query, prompt: "Search catalog")
                .onSubmit(of: .search) { Task { await run(query) } }
        } else {
            content
        }
    }
}

struct OPDSPublicationRow: View {
    let entry: OPDSEntry
    let model: OPDSFeedModel
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: entry.thumbnail) { phase in
                if let img = phase.image { img.resizable().scaledToFill() }
                else { GeneratedCover(title: entry.title, author: entry.authors.first ?? "", format: .epub) }
            }
            .frame(width: 56, height: 82)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(.body.weight(.medium)).lineLimit(3)
                if !entry.authors.isEmpty {
                    Text(entry.authors.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
                }
                if let s = entry.summary {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(expanded ? nil : 3)
                        .onTapGesture { withAnimation { expanded.toggle() } }
                }
                downloadControl
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var downloadControl: some View {
        switch model.downloads[entry.id] {
        case .running:
            HStack { ProgressView().controlSize(.small); Text("Downloading…").font(.caption) }
        case .done(let uid):
            Button {
                if let b = LibraryStore.shared.book(uid: uid) { ReaderRouter.shared.open(b) }
            } label: { Label("Read", systemImage: "book") }
            .buttonStyle(.glassProminent)
            .controlSize(.small)
        case .failed(let msg):
            VStack(alignment: .leading) {
                Text(msg).font(.caption).foregroundStyle(.red)
                formatMenu
            }
        case nil:
            formatMenu
        }
    }

    private var formatMenu: some View {
        let options = uniqueOptions
        return Group {
            if options.count == 1, let only = options.first {
                Button { Task { await model.download(entry, only) } } label: {
                    Label("Get \(only.formatLabel)", systemImage: "arrow.down.circle")
                }
            } else {
                Menu {
                    ForEach(options, id: \.self) { l in
                        Button(l.formatLabel) { Task { await model.download(entry, l) } }
                    }
                } label: { Label("Get", systemImage: "arrow.down.circle") }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }

    private var uniqueOptions: [OPDSLink] {
        var seen = Set<String>()
        return entry.acquisitions.filter { seen.insert($0.formatLabel).inserted }
    }
}

/// Asks for the user name and password of a catalog that requires signing in.
struct OPDSSignInSheet: View {
    let url: URL
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("User Name", text: $user)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                } footer: {
                    Text("Saved in your Keychain and sent only to \(url.host() ?? "this server").")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Sign In")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign In") {
                        OPDSCredentials.save(.init(user: user, password: password), for: url)
                        dismiss()
                        onSave()
                    }
                    .disabled(user.isEmpty || password.isEmpty)
                }
            }
            .onAppear { user = OPDSCredentials.login(for: url)?.user ?? "" }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 220)
        #endif
    }
}
