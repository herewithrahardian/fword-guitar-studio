import FWordCore
import SwiftUI

/// Chord finder: tap a shape on the fretboard to get its name, or type a chord name
/// (Asus9, B11add9, G on B …) to get its notes and shapes. All of it runs on the phone.
struct ChordFinderView: View {
    @Environment(AppModel.self) private var model

    enum Mode: String, CaseIterable, Identifiable {
        case frets = "Frets", name = "Name"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .frets
    /// frets[0] is the 6th (lowest) string; nil = muted. Starts on an open C chord.
    @State private var frets: [Int?] = [nil, 3, 2, 0, 1, 0]
    @State private var tuning: Tuning = .standard
    @State private var capo = 0
    @State private var sound: GuitarVoice = .acoustic
    @State private var typed = "Asus9"
    @State private var selectedVoicing: String?

    private static let examples = ["Asus9", "B11add9", "G on B", "Cmaj7", "F#m7b5", "D/F#", "E7#9"]
    private static let maxFret = 15

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("chordMode")

                guitarSettings
                if mode == .frets { fretsMode } else { nameMode }
                Text("Chord names, notes and shapes are worked out on this phone from music theory. Nothing is sent anywhere.")
                    .font(.caption2).foregroundStyle(Theme.textSecondary)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Chord Finder")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    // MARK: Tuning, capo, sound

    private var guitarSettings: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(Tuning.presets) { t in
                    Button(t.name) { tuning = t }
                }
            } label: {
                Label(tuning.name, systemImage: "tuningfork").font(.footnote.weight(.semibold)).lineLimit(1)
            }
            .accessibilityIdentifier("chordTuning")
            Spacer(minLength: 0)
            Stepper(value: $capo, in: 0...9) {
                Text(capo == 0 ? "No capo" : "Capo \(capo)").font(.footnote.weight(.semibold)).foregroundStyle(.white)
            }
            .fixedSize()
            .accessibilityIdentifier("chordCapo")
        }
        .surfaceCard()
    }

    // MARK: Frets → name

    private var names: [ChordName] { Chords.name(frets: frets, tuning: tuning, capo: capo, limit: 5) }

    private var fretsMode: some View {
        VStack(alignment: .leading, spacing: 14) {
            resultCard
            fretboard
            HStack(spacing: 10) {
                Button {
                    strum(frets)
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle(enabled: frets.contains { $0 != nil }))
                .disabled(frets.allSatisfy { $0 == nil })
                .accessibilityIdentifier("playChord")
                Button {
                    frets = Array(repeating: nil, count: 6)
                } label: {
                    Label("Clear", systemImage: "xmark")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityIdentifier("clearChord")
            }
            soundPicker
            Text("Tap a fret to put a finger there, tap it again to play the string open. Tap the left column to mute or open a string.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Shape \(Chords.shapeString(frets))")
                    .font(.caption.monospaced().weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("chordShape")
                Spacer()
                if capo > 0 { Text("Capo \(capo)").font(.caption.weight(.semibold)).foregroundStyle(Theme.warning) }
            }
            if let best = names.first {
                Text(best.symbol)
                    .font(Theme.display(40)).foregroundStyle(.white)
                    .accessibilityIdentifier("chordSymbol")
                if let on = best.onName {
                    Text("Said as “\(on)”").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("chordOnName")
                }
                Text(best.description).font(.footnote).foregroundStyle(Theme.textSecondary)
                toneChips(labels: best.tones.map(\.label), names: best.toneNames)
                if !best.aliases.isEmpty {
                    Text("Also written: \(best.aliases.joined(separator: ", "))").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if capo > 0, let shapeName = Chords.name(frets: frets, tuning: tuning, capo: 0, limit: 1).first {
                    Text("Sounds as \(best.symbol); the shape is \(shapeName.symbol) without the capo.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if names.count > 1 {
                    Text("Other names for these notes: \(names.dropFirst().map(\.symbol).joined(separator: ", "))")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("chordOtherNames")
                }
            } else {
                Text(frets.compactMap { $0 }.isEmpty ? "No strings" : "—")
                    .font(Theme.display(40)).foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("chordSymbol")
                let notes = Set(Chords.pitches(frets: frets, tuning: tuning, capo: capo).map { $0 % 12 }).sorted()
                    .map { PitchSpeller.name(pitchClass: $0, preferFlats: false) }
                Text(notes.count < 2 ? "Play at least two different notes to name a chord." :
                        "\(notes.joined(separator: " ")) is not a chord with a usual name.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    private func toneChips(labels: [String], names: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(zip(labels, names).enumerated()), id: \.offset) { _, pair in
                    VStack(spacing: 1) {
                        Text(pair.1).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        Text(pair.0).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    /// Strings from the 1st (top, like TAB) to the 6th; a mute/open column, then frets 1 … 15.
    private var fretboard: some View {
        let labels = tuning.stringLabelsHighToLow
        return ScrollView(.horizontal, showsIndicators: false) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("").frame(width: 58)
                    ForEach(1...Self.maxFret, id: \.self) { f in
                        Text("\(f)").font(.caption2.monospacedDigit()).foregroundStyle([3, 5, 7, 9, 12, 15].contains(f) ? Theme.accent : Theme.textSecondary)
                            .frame(width: 44)
                    }
                }
                .padding(.bottom, 4)
                ForEach(0..<6, id: \.self) { row in
                    let index = 5 - row
                    let guitarString = row + 1
                    HStack(spacing: 0) {
                        Button {
                            frets[index] = frets[index] == nil ? 0 : nil
                        } label: {
                            HStack(spacing: 4) {
                                Text(labels[row]).font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary).frame(width: 22)
                                Text(frets[index] == nil ? "×" : frets[index] == 0 ? "○" : "")
                                    .font(.headline).foregroundStyle(frets[index] == nil ? Theme.warning : .white)
                                    .frame(width: 26)
                            }
                            .frame(width: 58, height: 40)
                            .background(Theme.surfaceHigh)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("nut_\(guitarString)")
                        .accessibilityLabel("String \(guitarString) \(frets[index] == nil ? "muted" : frets[index] == 0 ? "open" : "fret \(frets[index]!)")")
                        ForEach(1...Self.maxFret, id: \.self) { f in
                            Button {
                                frets[index] = frets[index] == f ? 0 : f
                            } label: {
                                ZStack {
                                    Rectangle().fill(Theme.surface)
                                    Rectangle().fill(Color.white.opacity(0.35)).frame(height: CGFloat(guitarString) * 0.5 + 0.5)
                                    HStack { Spacer(); Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1) }
                                    if frets[index] == f {
                                        Circle().fill(Theme.accent).frame(width: 28, height: 28)
                                            .overlay(Text("\(f)").font(.caption2.weight(.bold)).foregroundStyle(.white))
                                    }
                                }
                                .frame(width: 44, height: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("fret_\(guitarString)_\(f)")
                            .accessibilityLabel("String \(guitarString) fret \(f)")
                            .accessibilityAddTraits(frets[index] == f ? .isSelected : [])
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var soundPicker: some View {
        HStack {
            Text("Sound").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            Spacer()
            Picker("Sound", selection: $sound) {
                ForEach(GuitarVoice.allCases) { Text($0.displayName).tag($0) }
            }
            .accessibilityIdentifier("chordSound")
        }
        .surfaceCard()
    }

    // MARK: Name → notes and shapes

    private var parsed: Result<[ChordReading], ChordParseError> {
        do { return .success(try Chords.parse(typed)) } catch let e as ChordParseError { return .failure(e) } catch {
            return .failure(ChordParseError(message: error.localizedDescription))
        }
    }

    private var nameMode: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Chord name, e.g. Asus9, B11add9, G on B", text: $typed)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.title3.weight(.semibold))
                .padding(12)
                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("chordNameField")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.examples, id: \.self) { e in
                        Button(e) { typed = e }
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Theme.accentSoft, in: Capsule())
                            .foregroundStyle(.white)
                            .accessibilityIdentifier("example_\(e)")
                    }
                }
            }
            switch parsed {
            case .failure(let e):
                Text(e.message).font(.footnote).foregroundStyle(Theme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading).surfaceCard()
                    .accessibilityIdentifier("chordError")
            case .success(let readings):
                if readings.count > 1 {
                    Text("“\(typed)” can be read \(readings.count) ways:").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                }
                ForEach(Array(readings.enumerated()), id: \.element.id) { i, r in
                    readingCard(r, index: i)
                }
            }
            soundPicker
        }
    }

    private func readingCard(_ r: ChordReading, index: Int) -> some View {
        let shapes = Chords.voicings(for: r, tuning: tuning, capo: capo)
        return VStack(alignment: .leading, spacing: 8) {
            Text(r.symbol).font(Theme.display(34)).foregroundStyle(.white)
                .accessibilityIdentifier("readingSymbol_\(index)")
            if let on = r.onName {
                Text("Said as “\(on)”").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            Text("\(r.rootName) \(r.quality)\(r.bassName.map { ", \($0) in the bass" } ?? "")")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
            toneChips(labels: toneLabels(r), names: toneNames(r))
                .accessibilityIdentifier("readingTones_\(index)")
            if !r.optional.isEmpty {
                Text("Shapes may leave out: \(r.optional.sorted().map(\.label).joined(separator: ", "))")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            ForEach(r.notes, id: \.self) { note in
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.warning)
            }
            if shapes.isEmpty {
                Text("No playable shape within frets 0–15 on this tuning.").font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                Text("Tap a shape to hear it").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(shapes.enumerated()), id: \.element.id) { j, v in
                            let key = "\(index)|\(v.shape)"
                            Button {
                                selectedVoicing = key
                                strum(v.frets)
                            } label: {
                                VStack(spacing: 4) {
                                    ChordDiagram(frets: v.frets).frame(width: 86, height: 104)
                                    Text(v.shape).font(.caption2.monospaced()).foregroundStyle(Theme.textSecondary)
                                }
                                .padding(6)
                                .background(selectedVoicing == key ? Theme.accentSoft : Theme.surfaceHigh,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("voicing_\(index)_\(j)")
                            .accessibilityLabel("Shape \(v.shape)")
                        }
                    }
                }
                if let key = selectedVoicing, key.hasPrefix("\(index)|"), let v = shapes.first(where: { "\(index)|\($0.shape)" == key }) {
                    Button {
                        frets = v.frets
                        mode = .frets
                    } label: {
                        Label("Open \(v.shape) on the fretboard", systemImage: "hand.point.up.left")
                            .font(.footnote.weight(.semibold))
                    }
                    .accessibilityIdentifier("openOnFretboard_\(index)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    /// Chord tones, plus a slash bass that is not one of them (C/D shows D as "bass").
    private func toneLabels(_ r: ChordReading) -> [String] {
        var labels = r.tones.map(\.label)
        if let b = r.bass, !r.pitchClasses.contains(b) { labels.append("bass") }
        return labels
    }

    private func toneNames(_ r: ChordReading) -> [String] {
        var names = r.toneNames
        if let b = r.bass, !r.pitchClasses.contains(b) { names.append(r.bassName ?? "") }
        return names
    }

    private func strum(_ shape: [Int?]) {
        model.playback.strum(frets: shape, tuning: tuning, capo: capo, voice: sound)
    }
}

/// A chord box: strings vertical (6th on the left), frets down, × and ○ above the nut.
struct ChordDiagram: View {
    let frets: [Int?]

    var body: some View {
        Canvas { ctx, size in
            let fretted = frets.compactMap { $0 }.filter { $0 > 0 }
            let top = (fretted.max() ?? 0) <= 5 ? 1 : (fretted.min() ?? 1)
            let rows = 5
            let left: CGFloat = 16, right: CGFloat = 6, header: CGFloat = 16, bottom: CGFloat = 4
            let w = (size.width - left - right) / 5
            let h = (size.height - header - bottom) / CGFloat(rows)
            let line = GraphicsContext.Shading.color(.white.opacity(0.55))
            for s in 0..<6 {
                var p = Path()
                p.move(to: CGPoint(x: left + CGFloat(s) * w, y: header))
                p.addLine(to: CGPoint(x: left + CGFloat(s) * w, y: header + CGFloat(rows) * h))
                ctx.stroke(p, with: line, lineWidth: 1)
            }
            for r in 0...rows {
                var p = Path()
                p.move(to: CGPoint(x: left, y: header + CGFloat(r) * h))
                p.addLine(to: CGPoint(x: left + 5 * w, y: header + CGFloat(r) * h))
                ctx.stroke(p, with: line, lineWidth: r == 0 && top == 1 ? 3 : 1)
            }
            if top > 1 {
                ctx.draw(Text("\(top)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.7)),
                         at: CGPoint(x: left - 9, y: header + h / 2))
            }
            for (s, f) in frets.enumerated() {
                let x = left + CGFloat(s) * w
                switch f {
                case nil:
                    ctx.draw(Text("×").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.72, blue: 0.3)), at: CGPoint(x: x, y: header / 2))
                case .some(0):
                    ctx.draw(Text("○").font(.system(size: 10, weight: .bold)).foregroundStyle(.white), at: CGPoint(x: x, y: header / 2))
                case .some(let fret):
                    let row = CGFloat(fret - top) + 0.5
                    let d = min(w, h) * 0.72
                    ctx.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: header + row * h - d / 2, width: d, height: d)),
                             with: .color(Color(red: 0.62, green: 0.38, blue: 1.0)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
