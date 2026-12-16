import FWordCore
import SwiftUI

/// Song properties for editing a sheet by hand: title, tempo, key, meter, guitar and length.
/// Changes are applied together as one undo step.
struct SongSettingsSheet: View {
    let session: StudioSession
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var tempo = 100
    @State private var tonic = 0
    @State private var mode = KeyMode.major
    @State private var scale = ScaleType.major
    @State private var transposeNotes = false
    @State private var timeSignature = TimeSignature.fourFour
    @State private var tuningID = Tuning.standard.id
    @State private var capo = 0
    @State private var guitarType = GuitarType.cleanElectric
    @State private var bars = 8
    @State private var loaded = false

    private var original: Composition { session.composition }

    private var tunings: [Tuning] {
        Tuning.presets.contains(where: { $0.id == original.tuning.id }) ? Tuning.presets : Tuning.presets + [original.tuning]
    }

    private var meters: [TimeSignature] {
        TimeSignature.presets.contains(original.timeSignature) ? TimeSignature.presets : TimeSignature.presets + [original.timeSignature]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Song") {
                    TextField("Title", text: $title)
                    Stepper("Tempo: \(tempo) BPM", value: $tempo, in: GenerationRequest.tempoRange)
                    Stepper("Length: \(bars) bars", value: $bars, in: minBars...Composition.barLimit.upperBound)
                }
                Section {
                    Picker("Key", selection: $tonic) {
                        ForEach(0..<12, id: \.self) { pc in
                            Text(MusicKey(tonic: pc, mode: mode).tonicName).tag(pc)
                        }
                    }
                    Picker("Mode", selection: $mode) {
                        ForEach(KeyMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Scale", selection: $scale) {
                        ForEach(ScaleType.allCases) { Text($0.displayName).tag($0) }
                    }
                    Toggle("Transpose the notes to the new key", isOn: $transposeNotes)
                } header: {
                    Text("Key")
                } footer: {
                    Text("Off: only the key signature changes. On: every note moves by the distance between the two keys.")
                }
                Section("Meter") {
                    Picker("Time signature", selection: $timeSignature) {
                        ForEach(meters, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                Section {
                    Picker("Guitar", selection: $guitarType) {
                        ForEach(GuitarType.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Tuning", selection: $tuningID) {
                        ForEach(tunings) { Text($0.name).tag($0.id) }
                    }
                    Picker("Capo", selection: $capo) {
                        Text("None").tag(0)
                        ForEach(1...12, id: \.self) { Text("Fret \($0)").tag($0) }
                    }
                } header: {
                    Text("Guitar")
                } footer: {
                    Text("Changing tuning or capo keeps the pitches and works out new frets.")
                }
            }
            .navigationTitle("Song Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply() }.bold() }
            }
            .onAppear(perform: load)
        }
    }

    /// The song cannot be shortened past its last note.
    private var minBars: Int {
        let end = original.notes.map(\.end).max() ?? 0
        return max(1, Int((Double(end) / Double(timeSignature.measureTicks)).rounded(.up)))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let c = original
        title = c.title
        tempo = c.tempo
        tonic = c.key.tonic
        mode = c.key.mode
        scale = c.scale
        timeSignature = c.timeSignature
        tuningID = c.tuning.id
        capo = c.capo
        guitarType = c.guitarType
        bars = c.barCount
    }

    private func apply() {
        let c = original
        let tuning = tunings.first { $0.id == tuningID } ?? c.tuning
        let key = MusicKey(tonic: tonic, mode: mode)
        var notes: [String] = []
        let ok = session.edit { e in
            e.beginGroup()
            defer { e.endGroup() }
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, name != c.title { try e.setTitle(name) }
            if tempo != c.tempo { try e.setTempo(tempo) }
            if key != c.key || scale != c.scale { notes += try e.setKey(key, scale: scale, transposeNotes: transposeNotes) }
            if timeSignature != c.timeSignature { try e.setTimeSignature(timeSignature) }
            if tuning != c.tuning || capo != c.capo { notes += try e.setTuning(tuning, capo: capo) }
            if guitarType != c.guitarType { notes += try e.setGuitarType(guitarType) }
            let current = e.composition.barCount
            if bars > current {
                try e.insertBars(at: current, count: bars - current)
            } else if bars < current {
                try e.deleteBars(bars...(current - 1))
            }
        }
        if ok {
            if !notes.isEmpty { session.warnings = Array(Set(session.warnings + notes)).sorted() }
            dismiss()
        }
    }
}
