import FWordCore
import SwiftData
import SwiftUI

struct StudioView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var showWarnings = false
    @State private var exporting: ExportFormat?
    @State private var exportedFile: ExportedFile?
    @State private var exportError: String?
    @State private var practicing = false
    @State private var showPlaybackSettings = false
    @State private var showSongSettings = false
    @State private var importingSheet = false
    /// The chord whose symbol was tapped above the staff (opens Change Chord).
    @State private var changingChord: ChordRef?
    @State private var showChords = false

    struct ChordRef: Identifiable { let id: UUID }

    var body: some View {
        NavigationStack {
            Group {
                if let session = model.session {
                    content(session)
                } else {
                    empty
                }
            }
            .background(Theme.background.ignoresSafeArea())
        }
        .sheetImporter(isPresented: $importingSheet)
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Image(systemName: "guitars").font(.system(size: 56)).foregroundStyle(Theme.accent)
            Text("No melody open").font(.title3.weight(.bold))
            Text("Generate a new melody, open sheet music, or write one yourself.").font(.footnote).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("Generate a melody") { model.selectedTab = .generate }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 260)
            HStack(spacing: 12) {
                Button { importingSheet = true } label: { Label("Import sheet", systemImage: "doc.badge.plus") }
                Button { model.openBlankSheet() } label: { Label("New blank sheet", systemImage: "square.and.pencil") }
            }
            .buttonStyle(.bordered)
            .tint(Theme.accent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Studio")
    }

    @ViewBuilder
    private func content(_ session: StudioSession) -> some View {
        let c = session.composition
        let onEditTap: ((ScoreTap) -> Void)? = session.editMode ? { tap in editTap(tap, in: session) } : nil
        VStack(spacing: 0) {
            infoBar(session)
            ScoreView(composition: c, revision: session.revision, zoom: CGFloat(model.settings.scoreZoom),
                      highlight: highlight(session), autoScroll: model.settings.autoScroll && !session.editMode,
                      editGrid: editGrid(session.inputDuration), onEditTap: onEditTap,
                      onChordTap: { id in changingChord = ChordRef(id: id) }) { item in
                select(item, in: session)
            }
            if let err = session.lastError {
                Text(err)
                    .font(.footnote).foregroundStyle(Theme.warning)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warning.opacity(0.1))
                    .onTapGesture { session.lastError = nil }
            }
            if session.editMode {
                EditInputPanel(session: session)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if session.selection != nil {
                NoteEditorPanel(session: session)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            TransportBar(showSettings: $showPlaybackSettings)
        }
        .animation(.spring(duration: 0.3), value: session.selection)
        .animation(.spring(duration: 0.3), value: session.editMode)
        .navigationTitle(c.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(session) }
        .onChange(of: session.revision) { _, _ in model.compositionDidChange() }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") { session.edit { try $0.setTitle(newTitle) } }
        }
        .sheet(isPresented: $showWarnings) { WarningsSheet(session: session) }
        .sheet(isPresented: $showSongSettings) { SongSettingsSheet(session: session) }
        .sheet(item: $changingChord) { ref in ChordChangeSheet(session: session, chordID: ref.id) }
        .sheet(isPresented: $showChords) { ChordTrackSheet(session: session) }
        .sheet(isPresented: $showPlaybackSettings) { PlaybackSettingsSheet().presentationDetents([.medium, .large]) }
        .sheet(item: $exportedFile) { file in ShareSheet(url: file.url) }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(exportError ?? "") }
        .fullScreenCover(isPresented: $practicing) { PracticeView(session: session) }
    }

    private func infoBar(_ session: StudioSession) -> some View {
        let c = session.composition
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                SourceBadge(source: GenerationSourceDisplay(c.source))
                chip("\(c.key.displayName)")
                chip(c.scale.displayName)
                chip("\(c.tempo) BPM")
                chip(c.timeSignature.displayName)
                chip(c.tuning.name + (c.capo > 0 ? " · Capo \(c.capo)" : ""))
                if !session.warnings.isEmpty || session.localReason != nil || c.sourceDetail != nil {
                    Button { showWarnings = true } label: {
                        Label("\(max(1, session.warnings.count + (session.localReason == nil ? 0 : 1)))", systemImage: "info.circle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.warning.opacity(0.15), in: Capsule())
                            .foregroundStyle(Theme.warning)
                    }
                    .accessibilityLabel("Generation notes")
                }
                if session.hasUnsavedChanges {
                    chip("Unsaved").foregroundStyle(Theme.warning)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.surfaceHigh, in: Capsule())
            .foregroundStyle(Theme.textSecondary)
    }

    @ToolbarContentBuilder
    private func toolbar(_ session: StudioSession) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!session.editor.canUndo).accessibilityLabel("Undo")
            Button { session.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!session.editor.canRedo).accessibilityLabel("Redo")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { session.setEditMode(!session.editMode) } label: {
                Image(systemName: session.editMode ? "pencil.circle.fill" : "pencil.circle")
                    .foregroundStyle(session.editMode ? Theme.accent : Color.primary)
            }
            .accessibilityLabel("Edit mode")
            .accessibilityValue(session.editMode ? "On" : "Off")
            Button { practicing = true } label: { Image(systemName: "figure.mind.and.body") }
                .accessibilityLabel("Practice mode")
            Menu {
                Button { model.save(in: context) } label: { Label(session.recordID == nil ? "Save to Library" : "Save", systemImage: "square.and.arrow.down") }
                Button { newTitle = session.composition.title; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                Button { showSongSettings = true } label: { Label("Song Settings", systemImage: "slider.horizontal.3") }
                Button { showChords = true } label: { Label("Chords…", systemImage: "pianokeys") }
                Button { importingSheet = true } label: { Label("Import Sheet…", systemImage: "doc.badge.plus") }
                Button { model.openBlankSheet() } label: { Label("New Blank Sheet", systemImage: "square.and.pencil") }
                Menu {
                    ForEach(ExportFormat.allCases) { f in
                        Button { export(f, session) } label: { Label(f.title, systemImage: f.systemImage) }
                    }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                Menu {
                    Button("Zoom In") { model.settings.setScoreZoom(model.settings.scoreZoom + 0.1) }
                    Button("Zoom Out") { model.settings.setScoreZoom(model.settings.scoreZoom - 0.1) }
                } label: { Label("Score Size", systemImage: "textformat.size") }
            } label: {
                if exporting != nil { ProgressView() } else { Image(systemName: "ellipsis.circle") }
            }
            .accessibilityLabel("Song menu")
        }
    }

    private func highlight(_ session: StudioSession) -> ScoreHighlight {
        var h = ScoreHighlight()
        h.playingNoteID = model.playback.currentNoteID
        h.playheadTick = model.playback.state == .stopped ? nil : model.playback.currentTick
        switch session.selection {
        case .note(let id): h.selectedNoteID = id
        case .rest(_, _, let itemID): h.selectedItemID = itemID
        case nil: break
        }
        h.selectedChordID = changingChord?.id
        if session.editMode {
            h.cursorTick = session.cursor?.tick
            h.cursorString = session.cursor?.string
            h.selectedNoteIDs = session.selectedIDs
        }
        return h
    }

    /// Taps that miss a note snap to the length being written (triplets to their own grid).
    private func editGrid(_ duration: Int) -> Int {
        [Ticks.sixteenth, Ticks.eighthTriplet, 8, Ticks.thirtySecond].first { duration % $0 == 0 } ?? CompositionValidator.gridTicks
    }

    /// Edit mode: a TAB tap moves the cursor (string and time); a staff tap writes the tapped
    /// line or space at that time, or changes the pitch of the note there. In select mode
    /// taps pick notes instead.
    private func editTap(_ tap: ScoreTap, in session: StudioSession) {
        let c = session.composition
        let noteThere = c.notes.first { $0.start == tap.tick }
        if session.selectMode {
            if let n = noteThere { session.toggleSelected(n.id) }
            session.cursor = EditCursor(tick: tap.tick, string: session.cursor?.string ?? 3)
            return
        }
        switch tap.region {
        case .tab(let string):
            session.cursor = EditCursor(tick: tap.tick, string: string)
            if let n = noteThere { model.playback.audition(n, in: c) }
        case .rhythm:
            session.cursor = EditCursor(tick: tap.tick, string: session.cursor?.string ?? 3)
        case .staff(let step):
            let pitch = PitchSpeller.soundingPitch(staffStep: step, fifths: c.key.fifths)
            if let n = noteThere, n.pitch == pitch {
                session.cursor = EditCursor(tick: tap.tick, string: n.position?.string ?? session.cursor?.string ?? 3)
                model.playback.audition(n, in: c)
                return
            }
            var id: UUID?
            guard session.edit({ id = try $0.enterPitch(tick: tap.tick, pitch: pitch, duration: session.inputDuration) }),
                  let note = session.composition.notes.first(where: { $0.id == id }) else { return }
            session.cursor = EditCursor(tick: note.start, string: note.position?.string ?? session.cursor?.string ?? 3)
            model.playback.audition(note, in: session.composition)
        }
    }

    private func select(_ item: LayoutItem?, in session: StudioSession) {
        guard let item else { session.selection = nil; return }
        if let id = item.noteID {
            session.selection = .note(id)
            if let note = session.composition.notes.first(where: { $0.id == id }) {
                model.playback.audition(note, in: session.composition)
            }
        } else {
            session.selection = .rest(start: item.start, duration: item.duration, itemID: item.id)
        }
    }

    private func export(_ format: ExportFormat, _ session: StudioSession) {
        exporting = format
        let c = session.composition
        let voice = model.playback.voice
        Task {
            do {
                let url = try await ExportService.export(c, format: format, voice: voice)
                exportedFile = ExportedFile(url: url)
            } catch {
                exportError = error.localizedDescription
            }
            exporting = nil
        }
    }
}

struct WarningsSheet: View {
    let session: StudioSession
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if let detail = session.composition.sourceDetail {
                    Section("Source") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.composition.source.label).font(.headline)
                            Text(detail).font(.footnote).foregroundStyle(Theme.textSecondary)
                            if session.composition.source.isTranscription {
                                Text("Automatic transcriptions are a starting point: check the notes by ear and fix them in the editor.")
                                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
                if let reason = session.localReason {
                    Section("Generator") {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Made with the Local Generator").font(.headline)
                                Text("This melody was composed on the iPhone by F WORD's rule-based generator, not by the cloud AI.").font(.footnote)
                                Text(reason).font(.footnote).foregroundStyle(Theme.textSecondary)
                            }
                        } icon: { Image(systemName: "cpu").foregroundStyle(Theme.warning) }
                    }
                }
                if !session.warnings.isEmpty {
                    Section(session.composition.source.isTranscription ? "Transcription notes" : "Adjustments for playability") {
                        ForEach(session.warnings, id: \.self) { Text($0).font(.footnote) }
                    }
                }
            }
            .navigationTitle("Generation notes")
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium])
    }
}
