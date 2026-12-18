import Foundation

/// Opens sheet-music files (MusicXML, compressed MusicXML and MIDI) as an editable melody.
///
/// The app is a single-line guitar melody editor, so a part is reduced to one line: chords keep
/// their top note, lower voices that sound under the melody are left out, ties are joined and
/// grace notes skipped. String and fret numbers from a TAB staff are kept when they match the
/// notes; everything else is fingered by `FretboardMapper`. Every such change is listed in the
/// result's warnings so the user knows what differs from the file.
public enum SheetImporter {
    /// Recognises the format from the file's bytes (the extension is only used for messages).
    public static func detectFormat(_ data: Data, fileName: String? = nil) -> SheetFormat? {
        if data.count >= 4 && data.prefix(4).elementsEqual(Array("MThd".utf8)) { return .midi }
        if ZipReader.isZip(data) { return .compressedMusicXML }
        let head = String(decoding: data.prefix(64 * 1024), as: UTF8.self)
        if head.contains("<score-partwise") || head.contains("<score-timewise") { return .musicXML }
        return nil
    }

    /// Lists the parts of a file so the user can choose which one to open.
    public static func inspect(_ data: Data, fileName: String? = nil) throws -> SheetDocument {
        let sheet = try parse(data, fileName: fileName)
        let parts = sheet.parts.map {
            SheetPart(id: $0.id, name: $0.name, noteCount: $0.events.count, hasTab: $0.hasTab, isGuitar: $0.isGuitar)
        }
        guard parts.contains(where: { $0.noteCount > 0 }) else { throw SheetImportError.noNotes }
        return SheetDocument(format: sheet.format, title: sheet.title, parts: parts, recommendedPartID: recommendedPart(sheet))
    }

    /// Reads a file and builds a composition from one part (the recommended one when `partID` is nil).
    public static func importSheet(_ data: Data, fileName: String? = nil, partID: String? = nil) throws -> SheetImportResult {
        let sheet = try parse(data, fileName: fileName)
        let id = partID ?? recommendedPart(sheet)
        guard let part = sheet.parts.first(where: { $0.id == id }) else {
            throw partID == nil ? SheetImportError.noNotes : SheetImportError.partNotFound
        }
        return try build(sheet, part: part, fileName: fileName)
    }

    // MARK: Parsing

    static func parse(_ data: Data, fileName: String?) throws -> ParsedSheet {
        guard let format = detectFormat(data, fileName: fileName) else {
            if let why = unsupportedReason(fileName: fileName) { throw SheetImportError.unsupported(why) }
            throw SheetImportError.unrecognizedFormat
        }
        switch format {
        case .midi:
            return try MIDIReader.read(data)
        case .musicXML:
            return try MusicXMLReader.read(data, format: .musicXML)
        case .compressedMusicXML:
            let zip = try ZipReader(data)
            var path: String?
            if zip.entries.contains(where: { $0.name == "META-INF/container.xml" }),
               let container = try? XMLTree.parse(zip.read("META-INF/container.xml")) {
                path = container.descendants("rootfile").first?.attributes["full-path"]
            }
            if path == nil {
                path = zip.entries.first { e in
                    !e.name.hasPrefix("META-INF/") && (e.name.hasSuffix(".musicxml") || e.name.hasSuffix(".xml"))
                }?.name
            }
            guard let p = path else {
                if zip.entries.contains(where: { $0.name.hasSuffix(".gpif") }) {
                    throw SheetImportError.unsupported(guitarProMessage)
                }
                throw SheetImportError.malformed("The archive has no MusicXML score inside.")
            }
            return try MusicXMLReader.read(try zip.read(p), format: .compressedMusicXML)
        }
    }

    static let guitarProMessage = "Guitar Pro files can't be read yet. In Guitar Pro, TuxGuitar or MuseScore, export the song as MusicXML and import that file."

    static func unsupportedReason(fileName: String?) -> String? {
        guard let ext = fileName?.split(separator: ".").last?.lowercased() else { return nil }
        switch ext {
        case "gp", "gp3", "gp4", "gp5", "gpx", "gp7", "gp8":
            return guitarProMessage
        case "mscz", "mscx":
            return "MuseScore files can't be read directly. In MuseScore use File ▸ Export ▸ MusicXML and import that file."
        case "pdf", "png", "jpg", "jpeg", "heic", "tif", "tiff":
            return "Reading PDFs or photos of sheet music (optical music recognition) isn't supported. Import MusicXML or MIDI instead."
        default:
            return nil
        }
    }

    static func recommendedPart(_ sheet: ParsedSheet) -> String? {
        let withNotes = sheet.parts.filter { !$0.events.isEmpty }
        let guitars = withNotes.filter(\.isGuitar)
        let pool = guitars.isEmpty ? withNotes : guitars
        let tabs = pool.filter(\.hasTab)
        return (tabs.isEmpty ? pool : tabs).max { $0.events.count < $1.events.count }?.id
    }

    // MARK: Building the composition

    static func build(_ sheet: ParsedSheet, part: SheetPartData, fileName: String?) throws -> SheetImportResult {
        var warnings = part.warnings
        let grid = CompositionValidator.gridTicks

        // 1. Staves: read pitch and rhythm from the notation staff, string/fret from the TAB staff.
        let tabEvents = part.events.filter(\.fromTabStaff)
        let notationEvents = part.events.filter { !$0.fromTabStaff }
        var events = notationEvents.isEmpty ? tabEvents : notationEvents
        if !notationEvents.isEmpty && !tabEvents.isEmpty {
            let byStart = Dictionary(grouping: tabEvents, by: \.start)
            for i in events.indices {
                guard let cands = byStart[events[i].start],
                      let m = cands.first(where: { $0.pitch == events[i].pitch })
                        ?? cands.first(where: { abs($0.pitch - events[i].pitch) == 12 }) else { continue }
                if events[i].position == nil { events[i].position = m.position }
                if events[i].technique == nil { events[i].technique = m.technique; events[i].bend = m.bend }
                if events[i].legatoToNext == nil { events[i].legatoToNext = m.legatoToNext }
            }
        }
        guard !events.isEmpty else { throw SheetImportError.noNotes }

        // 2. Ties: one note per tied chain.
        events.sort { ($0.start, -$0.pitch) < ($1.start, -$1.pitch) }
        var joined: [SheetEvent] = []
        var openTies: [String: Int] = [:]
        for ev in events {
            let k = "\(ev.staff)#\(ev.pitch)"
            if ev.tieStop, let j = openTies[k], abs(joined[j].end - ev.start) <= grid {
                joined[j].duration = ev.end - joined[j].start
                if !ev.tieStart { openTies[k] = nil }
                continue
            }
            joined.append(ev)
            openTies[k] = ev.tieStart ? joined.count - 1 : nil
        }

        // 3. One line: top note of chords; lower notes under a sounding melody note are left out.
        var mono: [SheetEvent] = []
        var chordNotes = 0, underNotes = 0, shortened = 0
        for ev in joined.sorted(by: { ($0.start, -$0.pitch) < ($1.start, -$1.pitch) }) {
            if let last = mono.last {
                if ev.start == last.start { chordNotes += 1; continue }
                if ev.start < last.end {
                    let remaining = last.end - ev.start
                    if ev.pitch < last.pitch && remaining >= Ticks.sixteenth { underNotes += 1; continue }
                    mono[mono.count - 1].duration = ev.start - last.start
                    shortened += 1
                }
            }
            mono.append(ev)
        }
        mono.removeAll { $0.duration < grid }

        // 4. Tuning and capo.
        var tuning = Tuning.standard
        var positionsUsable = true
        if let t = part.tuning {
            if t.count == 6, Tuning.custom(t).isValid {
                tuning = Tuning.presets.first { $0.openStrings == t } ?? .custom(t)
            } else {
                warnings.append("The file's \(t.count)-string tuning isn't supported; standard tuning is used and fingerings are worked out again.")
                positionsUsable = false
            }
        }
        var capo = part.capo ?? 0
        if !(0...12).contains(capo) {
            warnings.append("Capo \(capo) isn't supported; no capo is used.")
            capo = 0
            positionsUsable = false
        }
        let guitarType = guessGuitarType(part)
        let difficulty = Difficulty.professional
        let maxFret = min(guitarType.fretCount, difficulty.maxFret + 3)

        // 5. Octave: guitar is written an octave above where it sounds. Trust the TAB when the
        // notation disagrees by an octave; without TAB pick the octave that fits the guitar.
        var tabMismatches = 0
        if positionsUsable && mono.contains(where: { $0.position != nil }) {
            func tabPitch(_ p: FretPosition, absolute: Bool = false) -> Int? {
                guard (1...6).contains(p.string) else { return nil }
                return tuning.openPitch(string: p.string) + (absolute ? 0 : capo) + p.fret
            }
            var diffs: [Int: Int] = [:]
            var absoluteMatches = 0
            var withPos = 0
            for ev in mono {
                guard let p = ev.position, let tp = tabPitch(p) else { continue }
                withPos += 1
                diffs[ev.pitch - tp, default: 0] += 1
                if capo > 0, tabPitch(p, absolute: true) == ev.pitch { absoluteMatches += 1 }
            }
            if capo > 0 && absoluteMatches * 2 > withPos {
                for i in mono.indices { if let p = mono[i].position { mono[i].position = FretPosition(string: p.string, fret: p.fret - capo) } }
            } else if let top = diffs.max(by: { $0.value < $1.value }), abs(top.key) == 12, top.value * 2 > withPos {
                let d = top.key
                for i in mono.indices { mono[i].pitch -= d }
                warnings.append("The standard notation was written an octave \(d > 0 ? "above" : "below") the TAB; the TAB octave is used.")
            }
            for i in mono.indices {
                guard let p = mono[i].position else { continue }
                if tabPitch(p) != mono[i].pitch || p.fret < 0 { mono[i].position = nil; tabMismatches += 1 }
            }
        } else {
            for i in mono.indices { mono[i].position = nil }
            if part.tuning == nil, let low = mono.map(\.pitch).min(), (38...39).contains(low) {
                tuning = .dropD
                warnings.append("The part goes down to \(PitchSpeller.name(midi: low)), so Drop D tuning is used.")
            }
            let mapper = FretboardMapper(tuning: tuning, capo: capo, maxFret: maxFret, difficulty: difficulty)
            let pitches = mono.map(\.pitch)
            let fit = { (o: Int) in pitches.filter { mapper.isPlayable($0 + o) }.count }
            let best = [0, -12, 12].max { fit($0) < fit($1) } ?? 0
            if best != 0 && fit(best) > fit(0) {
                for i in mono.indices { mono[i].pitch += best }
                warnings.append("The notes were written an octave \(best < 0 ? "above" : "below") the guitar's range; they are moved an octave \(best < 0 ? "down" : "up").")
            }
        }

        // 6. Notes with techniques.
        var notes: [NoteEvent] = []
        for (i, ev) in mono.enumerated() {
            var t = ev.technique
            if t == nil, i > 0, let l = mono[i - 1].legatoToNext { t = l }
            if (t == .hammerOn || t == .pullOff || t == .slide) && i == 0 { t = nil }
            if t == .hammerOn || t == .pullOff {
                let prev = mono[i - 1].pitch
                t = ev.pitch > prev ? .hammerOn : ev.pitch < prev ? .pullOff : nil
            }
            var bend: Double?
            if t == .bend {
                let raw = ((ev.bend ?? 1) * 2).rounded() / 2
                bend = min(max(raw, 0.5), guitarType.maxBend)
            }
            notes.append(NoteEvent(pitch: ev.pitch, start: ev.start, duration: ev.duration, velocity: ev.velocity,
                                   technique: t ?? .normal, bendSemitones: bend, position: positionsUsable ? ev.position : nil))
        }

        // 7. Meter, tempo, bars.
        let time = part.time ?? sheet.time ?? .fourFour
        if sheet.timeChanges > 0 { warnings.append("The time signature changes during the song; everything is shown in \(time.displayName).") }
        var tempo = 120
        let tempos = sheet.tempos.sorted { $0.tick < $1.tick }
        if let first = tempos.first {
            tempo = Int(first.bpm.rounded())
            if Set(tempos.map { Int($0.bpm.rounded()) }).count > 1 {
                warnings.append("Tempo changes aren't supported; \(tempo) BPM is used throughout.")
            }
        } else {
            warnings.append("The file has no tempo; 120 BPM is used.")
        }
        if !GenerationRequest.tempoRange.contains(tempo) {
            let clamped = min(max(tempo, GenerationRequest.tempoRange.lowerBound), GenerationRequest.tempoRange.upperBound)
            warnings.append("Tempo \(tempo) BPM is outside 40–220; \(clamped) BPM is used.")
            tempo = clamped
        }
        let mt = time.measureTicks
        var barCount = max(1, Int((Double(notes.map(\.end).max() ?? mt) / Double(mt)).rounded(.up)))
        if barCount > Composition.barLimit.upperBound {
            barCount = Composition.barLimit.upperBound
            let limit = barCount * mt
            let before = notes.count
            notes.removeAll { $0.start >= limit }
            if let last = notes.indices.last, notes[last].end > limit { notes[last].duration = limit - notes[last].start }
            warnings.append("Only the first \(barCount) bars are imported (\(before - notes.count) later notes left out).")
        }

        // 8. Key.
        let key: MusicKey
        if let f = part.keyFifths ?? sheet.keyFifths {
            let majorTonic = ((f * 7) % 12 + 12) % 12
            let minorTonic = (majorTonic + 9) % 12
            var mode = part.keyMode ?? sheet.keyMode
            if mode == nil {
                let est = KeyEstimator.estimate(notes)
                mode = est.tonic == minorTonic && est.mode == .minor ? .minor : .major
            }
            key = MusicKey(tonic: mode == .minor ? minorTonic : majorTonic, mode: mode ?? .major)
        } else {
            key = KeyEstimator.estimate(notes)
        }
        if sheet.keyChanges > 0 { warnings.append("The key changes during the song; the first key (\(key.displayName)) is used for the key signature.") }

        // 9. Sections from rehearsal marks.
        var sections: [SongSection] = []
        // Marks are usually written in the top part only, so other parts borrow them.
        let written = !part.marks.isEmpty ? part.marks
            : (sheet.parts.first { !$0.marks.isEmpty }?.marks ?? sheet.rehearsalMarks)
        let marks = written.compactMap { m -> (bar: Int, kind: SectionKind)? in
            guard let kind = sectionKind(m.label) else { return nil }
            return (min(barCount - 1, max(0, m.tick / mt)), kind)
        }.sorted { $0.bar < $1.bar }
        for (i, m) in marks.enumerated() {
            if let last = sections.last, last.startBar == m.bar { continue }
            let end = i + 1 < marks.count ? marks[i + 1].bar : barCount
            if end > m.bar { sections.append(SongSection(kind: m.kind, startBar: m.bar, barCount: end - m.bar)) }
        }

        // 10. Chords: from this part, else from the first part that has them.
        let chordSource = !part.chords.isEmpty ? part : (sheet.parts.first { !$0.chords.isEmpty } ?? part)
        let total = barCount * mt
        let rawChords = chordSource.chords.isEmpty ? sheet.chords : chordSource.chords
        let starts = rawChords.filter { $0.tick < total }.sorted { $0.tick < $1.tick }
        var chordEvents: [ChordEvent] = []
        for (i, ch) in starts.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1].tick : total
            if let last = chordEvents.last, last.symbol == ch.symbol, last.end == ch.tick {
                chordEvents[chordEvents.count - 1].duration = end - last.start
            } else if end > ch.tick {
                chordEvents.append(ChordEvent(start: ch.tick, duration: end - ch.tick, symbol: ch.symbol))
            }
        }
        chordEvents = Composition.tidy(chordEvents, totalTicks: total)
        if chordSource.unreadableChords > 0 {
            warnings.append("\(chordSource.unreadableChords == 1 ? "1 chord symbol" : "\(chordSource.unreadableChords) chord symbols") couldn't be read and \(chordSource.unreadableChords == 1 ? "was" : "were") left out.")
        }

        // 11. Fingering.
        let mapper = FretboardMapper(tuning: tuning, capo: capo, maxFret: maxFret, difficulty: difficulty)
        let secondsPerTick = 60.0 / Double(tempo) / Double(Ticks.perQuarter)
        let mapped = mapper.map(notes, secondsPerTick: secondsPerTick, keepingValidPositions: true)
        notes = mapped.notes
        guard !notes.isEmpty else { throw SheetImportError.noNotes }

        // Plain-language summary of everything that differs from the file.
        func plural(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        if chordNotes > 0 { warnings.append("\(plural(chordNotes, "chord note was", "chord notes were")) left out; only the top note of each chord is kept.") }
        if underNotes > 0 { warnings.append("\(plural(underNotes, "note", "notes")) of a lower voice under the melody \(underNotes == 1 ? "was" : "were") left out.") }
        if shortened > 0 { warnings.append("\(plural(shortened, "note was", "notes were")) shortened so notes don't overlap.") }
        if part.skippedGrace > 0 { warnings.append("\(plural(part.skippedGrace, "grace note was", "grace notes were")) left out.") }
        if part.skippedUnpitched > 0 { warnings.append("\(plural(part.skippedUnpitched, "percussion note was", "percussion notes were")) left out.") }
        if part.offGrid > 0 { warnings.append("\(plural(part.offGrid, "note was", "notes were")) moved to the nearest 1/32 note or triplet.") }
        if let g = sheet.quantizedGrid {
            let name = g == Ticks.sixteenth ? "1/16 notes" : g == Ticks.eighthTriplet / 2 ? "1/16 triplets" : "1/32 notes"
            warnings.append("The MIDI timing was played in, not written; it is rounded to \(name).")
        }
        if sheet.format == .midi { warnings.append("MIDI has no TAB; strings and frets are worked out by the app.") }
        if tabMismatches > 0 { warnings.append("\(plural(tabMismatches, "TAB fingering", "TAB fingerings")) didn't match \(tabMismatches == 1 ? "its note" : "their notes") and \(tabMismatches == 1 ? "was" : "were") worked out again.") }
        if sheet.hasRepeats { warnings.append("Repeat signs and endings aren't expanded; the music is imported as written, once through.") }
        let count = { (k: MappingWarning.Kind) in mapped.warnings.filter { $0.kind == k }.count }
        if count(.transposedOctave) > 0 { warnings.append("\(plural(count(.transposedOctave), "note was", "notes were")) outside the guitar's range and moved by an octave.") }
        if count(.outOfRange) > 0 { warnings.append("\(plural(count(.outOfRange), "note", "notes")) couldn't be played on this guitar and \(count(.outOfRange) == 1 ? "was" : "were") left out.") }
        if count(.techniqueRemoved) > 0 { warnings.append("\(plural(count(.techniqueRemoved), "technique", "techniques")) couldn't be played where the note lies and \(count(.techniqueRemoved) == 1 ? "was" : "were") removed.") }

        let fileBase = fileName.map { ($0 as NSString).deletingPathExtension }
        let title = String((sheet.title ?? fileBase ?? "Imported Sheet").prefix(80))
        let composition = Composition(
            title: title, genre: .pop, mood: .emotional, style: .mainMelody, key: key,
            scale: key.mode == .minor ? .minor : .major, tempo: tempo, timeSignature: time, barCount: barCount,
            difficulty: difficulty, guitarType: guitarType, tuning: tuning, capo: capo, sections: sections,
            notes: notes, chords: chordEvents, source: .imported(format: sheet.format),
            sourceDetail: [fileName, sheet.parts.count > 1 ? "part: \(part.name)" : nil].compactMap { $0 }.joined(separator: " · ").nonEmptyString)
        let report = CompositionValidator().validate(composition)
        if !report.isValid {
            throw SheetImportError.malformed("The file could not be turned into a playable melody: \(report.errors.first?.message ?? "unknown problem").")
        }
        return SheetImportResult(composition: composition, format: sheet.format, partName: part.name, warnings: warnings)
    }

    static func guessGuitarType(_ part: SheetPartData) -> GuitarType {
        if let p = part.program {
            switch p {
            case 24: return .classicalNylon
            case 25: return .acousticSteel
            case 29: return .overdriveElectric
            case 30, 31: return .distortionElectric
            case 26, 27, 28: return .cleanElectric
            default: break
            }
        }
        let n = part.name.lowercased()
        if n.contains("nylon") || n.contains("classical") || n.contains("klasik") { return .classicalNylon }
        if n.contains("acoustic") || n.contains("akustik") || n.contains("steel") { return .acousticSteel }
        if n.contains("overdrive") || n.contains("crunch") { return .overdriveElectric }
        if n.contains("distortion") || n.contains("dist.") || n.contains("lead") { return .distortionElectric }
        return .cleanElectric
    }

    static func sectionKind(_ label: String) -> SectionKind? {
        let l = label.lowercased()
        if l.contains("pre-chorus") || l.contains("prechorus") || l.contains("pre chorus") { return .preChorus }
        if l.contains("intro") { return .intro }
        if l.contains("verse") || l.contains("bait") { return .verse }
        if l.contains("chorus") || l.contains("reff") || l.contains("refrain") { return .chorus }
        if l.contains("bridge") { return .bridge }
        if l.contains("solo") { return .guitarSolo }
        if l.contains("outro") || l.contains("coda") || l.contains("ending") { return .outro }
        return nil
    }
}

extension String {
    var nonEmptyString: String? { isEmpty ? nil : self }
}
