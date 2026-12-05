import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import ScoreFlow

/// Local-only library (CLAUDE.md: "clean local-only library view using SwiftData").
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\ScoreItem.lastOpened, order: .reverse), SortDescriptor(\ScoreItem.title)])
    private var items: [ScoreItem]

    @State private var search = ""
    @State private var tagFilter: String?
    @State private var importing = false
    @State private var importError: String?
    @State private var selection: ScoreItem?
    @State private var editingTags: ScoreItem?

    private var allTags: [String] { Array(Set(items.flatMap(\.tags))).sorted() }

    private var filtered: [ScoreItem] {
        items.filter { item in
            (tagFilter == nil || item.tags.contains(tagFilter!)) &&
            (search.isEmpty || item.title.localizedCaseInsensitiveContains(search)
                || item.composer.localizedCaseInsensitiveContains(search)
                || item.tags.contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if !allTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            TagChip(label: "All", selected: tagFilter == nil) { tagFilter = nil }
                            ForEach(allTags, id: \.self) { tag in
                                TagChip(label: tag, selected: tagFilter == tag) { tagFilter = tagFilter == tag ? nil : tag }
                            }
                        }
                    }
                    .listRowSeparator(.hidden)
                }
                ForEach(filtered) { item in
                    NavigationLink(value: item) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            Text(item.composer.isEmpty ? "Unknown composer" : item.composer)
                                .font(.subheadline).foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                Text("\(item.measureCount) bars").font(.caption).foregroundStyle(.secondary)
                                ForEach(item.tags, id: \.self) { Text($0).font(.caption2).padding(.horizontal, 6).padding(.vertical, 1).background(.quaternary, in: Capsule()) }
                            }
                        }
                    }
                    .contextMenu {
                        Button("Edit Tags…") { editingTags = item }
                        Button("Delete", role: .destructive) { ScoreStore.delete(item, context: context) }
                    }
                }
                .onDelete { idx in for i in idx { ScoreStore.delete(filtered[i], context: context) } }
            }
            .searchable(text: $search, prompt: "Title, composer or tag")
            .navigationTitle("ScoreFlow")
            .toolbar {
                ToolbarItem {
                    Button { importing = true } label: { Label("Import MusicXML", systemImage: "square.and.arrow.down") }
                }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("No scores yet", systemImage: "music.note.list",
                                           description: Text("Import a MusicXML file (File › Export › MusicXML in MuseScore)."))
                }
            }
        } detail: {
            if let item = selection {
                PerformanceView(item: item).id(item.persistentModelID)
            } else {
                ContentUnavailableView("Choose a score", systemImage: "music.note",
                                       description: Text("ScoreFlow listens while you play and turns the page for you."))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.musicXMLTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    do { selection = try ScoreStore.importFile(at: url, into: context) }
                    catch { importError = "\(url.lastPathComponent): \(error.localizedDescription)" }
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(importError ?? "") }
        .sheet(item: $editingTags) { TagEditor(item: $0) }
        .task {
            ScoreStore.seedDemosIfNeeded(context: context)
            #if DEBUG
            if DebugHarness.openDemo { selection = items.first { $0.title.hasPrefix("Ode to Joy") } }
            #endif
        }
    }

    static var musicXMLTypes: [UTType] {
        [UTType(filenameExtension: "musicxml"), UTType(filenameExtension: "mxl"), .xml].compactMap { $0 }
    }
}

private struct TagChip: View {
    let label: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.caption).padding(.horizontal, 10).padding(.vertical, 4)
                .background(selected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct TagEditor: View {
    @Bindable var item: ScoreItem
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Tags") {
                    ForEach(item.tags, id: \.self) { tag in
                        HStack { Text(tag); Spacer(); Button(role: .destructive) { item.tags.removeAll { $0 == tag } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain) }
                    }
                    HStack {
                        TextField("New tag (e.g. Recital, Bach)", text: $text).onSubmit(add)
                        Button("Add", action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("Details") {
                    TextField("Title", text: $item.title)
                    TextField("Composer", text: $item.composer)
                }
            }
            .navigationTitle("Edit Score")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(minWidth: 360, minHeight: 360)
    }

    private func add() {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !item.tags.contains(t) else { return }
        item.tags.append(t)
        text = ""
    }
}
