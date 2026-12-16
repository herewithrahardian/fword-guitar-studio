import FWordCore
import SwiftData
import SwiftUI

/// My Library: every saved song, stored on device with SwiftData (works offline).
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \SongRecord.updatedAt, order: .reverse) private var songs: [SongRecord]

    @State private var search = ""
    @State private var renaming: SongRecord?
    @State private var newTitle = ""
    @State private var deleting: SongRecord?
    @State private var errorMessage: String?
    @State private var importingSheet = false

    private var filtered: [SongRecord] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return songs }
        return songs.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.genre.localizedCaseInsensitiveContains(q)
                || $0.keyName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if songs.isEmpty {
                    ContentUnavailableView {
                        Label("No saved melodies", systemImage: "music.note.list")
                    } description: {
                        Text("Generate a melody, import sheet music (MusicXML or MIDI) or write one yourself, then tap Save in the Studio. Saved songs stay on this iPhone and work offline.")
                    } actions: {
                        Button("Generate a melody") { model.selectedTab = .generate }
                            .buttonStyle(PrimaryButtonStyle())
                            .frame(maxWidth: 260)
                        Button { importingSheet = true } label: { Label("Import sheet", systemImage: "doc.badge.plus") }
                            .buttonStyle(.bordered).tint(Theme.accent)
                    }
                } else {
                    list
                }
            }
            .background(Theme.background)
            .navigationTitle("My Library")
            .searchable(text: $search, prompt: "Title, genre or key")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { importingSheet = true } label: {
                            Label("Import Sheet (MusicXML / MIDI)…", systemImage: "doc.badge.plus")
                        }
                        Button { model.openBlankSheet() } label: { Label("New Blank Sheet", systemImage: "square.and.pencil") }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add song")
                }
            }
            .sheetImporter(isPresented: $importingSheet)
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") { if let r = renaming { rename(r) } }
            }
            .confirmationDialog("Delete this song?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { song in
                Button("Delete “\(song.title)”", role: .destructive) { delete(song) }
            } message: { _ in
                Text("It is removed from this device. This cannot be undone.")
            }
            .alert("Library", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var list: some View {
        List {
            if filtered.isEmpty {
                Text("No song matches “\(search)”.").foregroundStyle(Theme.textSecondary)
                    .listRowBackground(Theme.background)
            }
            ForEach(filtered) { song in
                Button { model.open(record: song) } label: { SongRow(song: song) }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.background)
                    .listRowSeparatorTint(Theme.stroke)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { deleting = song } label: { Label("Delete", systemImage: "trash") }
                        Button { duplicate(song) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            .tint(Theme.mutedBlue)
                    }
                    .swipeActions(edge: .leading) {
                        Button { play(song) } label: { Label("Play", systemImage: "play.fill") }
                            .tint(Theme.accent)
                    }
                    .contextMenu {
                        Button { model.open(record: song) } label: { Label("Open in Studio", systemImage: "pencil") }
                        Button { play(song) } label: { Label("Play", systemImage: "play.fill") }
                        Button { newTitle = song.title; renaming = song } label: { Label("Rename", systemImage: "character.cursor.ibeam") }
                        Button { duplicate(song) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                        Divider()
                        Button(role: .destructive) { deleting = song } label: { Label("Delete", systemImage: "trash") }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// Opens the song in the Studio and starts playback.
    private func play(_ song: SongRecord) {
        model.open(record: song)
        if model.session?.recordID == song.id { model.playback.play() }
    }

    private func rename(_ song: SongRecord) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !title.isEmpty else { return }
        do {
            var c = try song.composition()
            c.title = title
            try song.update(from: c)
            try context.save()
            // Keep an open Studio session in step with the library.
            if let session = model.session, session.recordID == song.id {
                let hadChanges = session.hasUnsavedChanges
                session.edit { try $0.setTitle(title) }
                if !hadChanges { session.markSaved(recordID: song.id) }
            }
        } catch {
            errorMessage = "Rename failed: \(error.localizedDescription)"
        }
    }

    private func duplicate(_ song: SongRecord) {
        do {
            let copy = try song.composition().duplicated()
            context.insert(try SongRecord(composition: copy))
            try context.save()
        } catch {
            errorMessage = "Duplicate failed: \(error.localizedDescription)"
        }
    }

    private func delete(_ song: SongRecord) {
        if let session = model.session, session.recordID == song.id {
            // The open song stays in the Studio, but is now unsaved.
            session.detachFromLibrary()
        }
        context.delete(song)
        do { try context.save() } catch { errorMessage = "Delete failed: \(error.localizedDescription)" }
        deleting = nil
    }
}
