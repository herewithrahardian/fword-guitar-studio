import Foundation

/// Reads partwise MusicXML (the format MuseScore, Guitar Pro, TuxGuitar, Sibelius, Finale and
/// Dorico export) into the importer's intermediate events. Pitches are converted to sounding
/// pitch with `<transpose>`; string and fret numbers come from `<technical>` on TAB staves.
enum MusicXMLReader {
    static func read(_ data: Data, format: SheetFormat) throws -> ParsedSheet {
        let root = try XMLTree.parse(data)
        if root.name == "score-timewise" {
            throw SheetImportError.unsupported("Timewise MusicXML is not supported. Export partwise MusicXML (the usual choice) and try again.")
        }
        guard root.name == "score-partwise" else { throw SheetImportError.unrecognizedFormat }

        var sheet = ParsedSheet(format: format, parts: [])
        sheet.title = root.child("work")?.value("work-title").nonEmpty
            ?? root.value("movement-title").nonEmpty
            ?? root.all("credit").compactMap { $0.value("credit-words").nonEmpty }.first

        var partInfo: [String: (name: String, program: Int?)] = [:]
        for sp in root.child("part-list")?.all("score-part") ?? [] {
            let id = sp.attributes["id"] ?? ""
            let name = sp.value("part-name").nonEmpty ?? sp.child("score-instrument")?.value("instrument-name").nonEmpty ?? id
            let program = sp.child("midi-instrument")?.int("midi-program").map { $0 - 1 }
            partInfo[id] = (name, program)
        }

        var firstKey: (Int, KeyMode?)?
        var firstTime: TimeSignature?
        for (pi, part) in root.all("part").enumerated() {
            let id = part.attributes["id"] ?? "P\(pi + 1)"
            let info = partInfo[id] ?? ("Part \(pi + 1)", nil)
            var p = SheetPartData(id: id, name: info.name, program: info.program)
            readPart(part, into: &p, sheet: &sheet, isFirstPart: pi == 0)
            if firstKey == nil, let f = p.keyFifths { firstKey = (f, p.keyMode) }
            if firstTime == nil { firstTime = p.time }
            sheet.parts.append(p)
        }
        sheet.keyFifths = firstKey?.0
        sheet.keyMode = firstKey?.1
        sheet.time = firstTime
        return sheet
    }

    // MARK: Part

    private static func readPart(_ part: XNode, into p: inout SheetPartData, sheet: inout ParsedSheet, isFirstPart: Bool) {
        var divisions = 1
        var measureStartTicks = 0
        var chromatic = 0
        var octaveChange = 0
        var staffTuning: [Int: [Int: Int]] = [:]
        var staffCapo: [Int: Int] = [:]
        var time = TimeSignature.fourFour
        var sawTime = false
        var sawKey = false
        var tempoSeen = false

        for (mi, measure) in part.all("measure").enumerated() {
            var cursor = 0          // in divisions, from the start of the measure
            var maxCursor = 0
            var lastOnset = 0
            var local: [SheetEvent] = []        // starts in divisions·48 (exact), converted below
            var localDivisions: [Int] = []
            var localMarks: [(Int, Int, String)] = []
            var localTempos: [(Int, Int, Double)] = []
            var localChords: [(Int, Int, String)] = []

            for el in measure.children {
                switch el.name {
                case "attributes":
                    if let d = el.int("divisions"), d > 0 { divisions = d }
                    if let key = el.child("key"), let fifths = key.int("fifths") {
                        if !sawKey {
                            p.keyFifths = max(-7, min(7, fifths))
                            p.keyMode = key.value("mode").flatMap { KeyMode(rawValue: $0.lowercased()) }
                            sawKey = true
                        } else if fifths != p.keyFifths, isFirstPart {
                            sheet.keyChanges += 1
                        }
                    }
                    if let t = el.child("time") {
                        if let ts = parseTime(t) {
                            if !sawTime { time = ts; p.time = ts; sawTime = true }
                            else if ts != p.time {
                                if isFirstPart { sheet.timeChanges += 1 }
                                time = ts
                            }
                        } else if !sawTime {
                            p.warnings.append("The time signature could not be read; 4/4 is used.")
                            sawTime = true
                        }
                    }
                    for clef in el.all("clef") where clef.value("sign")?.uppercased() == "TAB" {
                        p.tabStaves.insert(Int(clef.attributes["number"] ?? "1") ?? 1)
                    }
                    for sd in el.all("staff-details") {
                        let staff = Int(sd.attributes["number"] ?? "1") ?? 1
                        var lines: [Int: Int] = [:]
                        for st in sd.all("staff-tuning") {
                            guard let line = Int(st.attributes["line"] ?? ""), let step = st.value("tuning-step"),
                                  let oct = st.int("tuning-octave"), let pc = stepPC(step) else { continue }
                            lines[line] = (oct + 1) * 12 + pc + Int((st.double("tuning-alter") ?? 0).rounded())
                        }
                        if !lines.isEmpty { staffTuning[staff] = lines }
                        if let capo = sd.int("capo") { staffCapo[staff] = capo }
                    }
                    if let tr = el.child("transpose") {
                        chromatic = tr.int("chromatic") ?? 0
                        octaveChange = tr.int("octave-change") ?? 0
                    }
                case "note":
                    if el.has("grace") { p.skippedGrace += 1; continue }
                    let dur = max(0, el.int("duration") ?? 0)
                    let isChord = el.has("chord")
                    let onset = isChord ? lastOnset : cursor
                    if !isChord {
                        lastOnset = cursor
                        cursor += dur
                        maxCursor = max(maxCursor, cursor)
                    }
                    if el.has("rest") || el.has("cue") || dur == 0 { continue }
                    if el.has("unpitched") { p.skippedUnpitched += 1; continue }
                    guard let pe = el.child("pitch"), let step = pe.value("step"), let pc = stepPC(step),
                          let oct = pe.int("octave") else { continue }
                    let alter = Int((pe.double("alter") ?? 0).rounded())
                    let written = (oct + 1) * 12 + pc + alter
                    var ev = SheetEvent(pitch: written + chromatic + 12 * octaveChange, start: onset * Ticks.perQuarter,
                                        duration: dur * Ticks.perQuarter)
                    ev.staff = el.int("staff") ?? 1
                    ev.voice = el.value("voice") ?? "1"
                    if let dyn = el.attributes["dynamics"].flatMap(Double.init) {
                        ev.velocity = max(1, min(127, Int((90 * dyn / 100).rounded())))
                    }
                    for t in el.all("tie") {
                        if t.attributes["type"] == "start" { ev.tieStart = true }
                        if t.attributes["type"] == "stop" { ev.tieStop = true }
                    }
                    readNotations(el, into: &ev)
                    local.append(ev)
                    localDivisions.append(divisions)
                case "backup":
                    cursor = max(0, cursor - max(0, el.int("duration") ?? 0))
                case "forward":
                    cursor += max(0, el.int("duration") ?? 0)
                    maxCursor = max(maxCursor, cursor)
                case "direction":
                    for dt in el.all("direction-type") {
                        for r in dt.all("rehearsal") where !r.trimmedText.isEmpty { localMarks.append((cursor, divisions, r.trimmedText)) }
                        if let m = dt.child("metronome"), let bpm = metronomeBPM(m) { localTempos.append((cursor, divisions, bpm)) }
                    }
                    if let s = el.child("sound"), let t = s.attributes["tempo"].flatMap(Double.init), t > 0 {
                        localTempos.append((cursor, divisions, t))
                    }
                case "harmony":
                    if let symbol = harmonySymbol(el, chromatic: chromatic) {
                        localChords.append((max(0, cursor + (el.int("offset") ?? 0)), divisions, symbol))
                    } else {
                        p.unreadableChords += 1
                    }
                case "sound":
                    if let t = el.attributes["tempo"].flatMap(Double.init), t > 0 { localTempos.append((cursor, divisions, t)) }
                case "barline":
                    if el.child("repeat")?.attributes["direction"] == "backward" || el.has("ending") { sheet.hasRepeats = true }
                default:
                    break
                }
            }

            // Measure length in ticks. A short first measure is a pickup: it is placed at the end
            // of bar 1 so the bar lines that follow stay where the file has them.
            let nominal = time.measureTicks
            let actualTicks = Int((Double(maxCursor) * Double(Ticks.perQuarter) / Double(divisions)).rounded())
            var shift = 0
            var length = max(actualTicks, nominal)
            if mi == 0, actualTicks > 0, actualTicks < nominal {
                shift = nominal - actualTicks
                length = nominal
            } else if measure.attributes["implicit"] == "yes", actualTicks > 0, mi > 0 {
                length = actualTicks
            }

            func ticks(_ exactTimes48: Int, _ div: Int) -> (Int, Bool) {
                // exactTimes48 = divisions-units × 48; ticks = that / divisions, on the 2-tick grid.
                let exact = exactTimes48 % div == 0 && (exactTimes48 / div) % CompositionValidator.gridTicks == 0
                let t = Double(exactTimes48) / Double(div)
                let g = Double(CompositionValidator.gridTicks)
                return (Int((t / g).rounded()) * CompositionValidator.gridTicks, exact)
            }
            for (k, var ev) in local.enumerated() {
                let div = localDivisions[k]
                let (s, e1) = ticks(ev.start, div)
                let (d, e2) = ticks(ev.duration, div)
                if !e1 || !e2 { p.offGrid += 1 }
                ev.start = measureStartTicks + shift + s
                ev.duration = max(CompositionValidator.gridTicks, d)
                p.events.append(ev)
            }
            for (c, div, label) in localMarks {
                p.marks.append((measureStartTicks + shift + c * Ticks.perQuarter / div, label))
            }
            for (c, div, symbol) in localChords {
                let t = measureStartTicks + shift + c * Ticks.perQuarter / div
                p.chords.append((t / CompositionValidator.gridTicks * CompositionValidator.gridTicks, symbol))
            }
            if isFirstPart || !tempoSeen {
                for (c, div, bpm) in localTempos {
                    sheet.tempos.append((measureStartTicks + shift + c * Ticks.perQuarter / div, bpm))
                }
            }
            tempoSeen = !sheet.tempos.isEmpty
            measureStartTicks += length
        }

        // Tuning and capo from the TAB staff (or any staff that has staff tuning).
        let tuningStaff = p.tabStaves.sorted().first(where: { staffTuning[$0] != nil }) ?? staffTuning.keys.sorted().first
        if let s = tuningStaff, let lines = staffTuning[s] {
            p.tuning = lines.keys.sorted().compactMap { lines[$0] }
        }
        if let s = tuningStaff ?? p.tabStaves.sorted().first { p.capo = staffCapo[s] }
        else { p.capo = staffCapo.values.first }
        for i in p.events.indices where p.tabStaves.contains(p.events[i].staff) { p.events[i].fromTabStaff = true }
    }

    private static func readNotations(_ note: XNode, into ev: inout SheetEvent) {
        for n in note.all("notations") {
            for t in n.all("tied") {
                if t.attributes["type"] == "start" { ev.tieStart = true }
                if t.attributes["type"] == "stop" { ev.tieStop = true }
            }
            for s in n.all("slide") + n.all("glissando") {
                if s.attributes["type"] == "stop" { ev.technique = ev.technique ?? .slide }
                if s.attributes["type"] == "start" { ev.legatoToNext = .slide }
            }
            for o in n.all("ornaments") where o.has("wavy-line") || o.has("vibrato") {
                ev.technique = ev.technique ?? .vibrato
            }
            for tech in n.all("technical") {
                if let s = tech.int("string"), let f = tech.int("fret") { ev.position = FretPosition(string: s, fret: f) }
                for h in tech.all("hammer-on") {
                    if h.attributes["type"] == "stop" { ev.technique = .hammerOn }
                    if h.attributes["type"] == "start" { ev.legatoToNext = .hammerOn }
                }
                for h in tech.all("pull-off") {
                    if h.attributes["type"] == "stop" { ev.technique = .pullOff }
                    if h.attributes["type"] == "start" { ev.legatoToNext = .pullOff }
                }
                if let b = tech.child("bend") {
                    let alter = b.double("bend-alter") ?? 0
                    if alter > 0 && !b.has("release") && !b.has("pre-bend") { ev.technique = .bend; ev.bend = alter }
                }
                for o in tech.all("other-technical") {
                    let t = o.trimmedText.lowercased()
                    if t.contains("p.m") || t.contains("palm") { ev.technique = ev.technique ?? .palmMute }
                }
            }
        }
    }

    // MARK: Helpers

    /// MusicXML kind values -> the app's chord suffixes.
    static let harmonySuffixes: [String: String] = Dictionary(uniqueKeysWithValues: MusicXMLExporter.harmonyKinds.map { ($1, $0) })
        .merging(["major-ninth": "maj9", "augmented-ninth": "9#5", "dominant-seventh": "7", "major-minor": "m(maj7)",
                  "Neapolitan": "", "Italian": "7", "French": "7b5", "German": "7", "Tristan": "7b5", "pedal": "", "none": ""]) { a, _ in a }

    /// A `<harmony>` element as a chord symbol the chord reader understands, or nil.
    static func harmonySymbol(_ h: XNode, chromatic: Int) -> String? {
        guard let root = h.child("root"), let step = root.value("root-step") else { return nil }
        let kindNode = h.child("kind")
        let kind = kindNode?.trimmedText ?? "major"
        if kind == "none" { return nil }
        func name(_ step: String, _ alter: Double?) -> String? {
            guard let pc = stepPC(step) else { return nil }
            let a = Int((alter ?? 0).rounded())
            if chromatic == 0 {
                return step.uppercased() + (a > 0 ? String(repeating: "#", count: a) : String(repeating: "b", count: -a))
            }
            return PitchSpeller.name(pitchClass: pc + a + chromatic, preferFlats: a < 0)
        }
        guard let rootName = name(step, root.double("root-alter")) else { return nil }
        var bass = ""
        if let b = h.child("bass"), let bs = b.value("bass-step"), let bn = name(bs, b.double("bass-alter")) { bass = "/" + bn }
        var candidates: [String] = []
        if let text = kindNode?.attributes["text"], !text.trimmingCharacters(in: .whitespaces).isEmpty, kindNode?.attributes["use-symbols"] != "yes" {
            candidates.append(rootName + text.trimmingCharacters(in: .whitespaces) + bass)
        }
        var suffix = harmonySuffixes[kind] ?? ""
        for d in h.all("degree") {
            guard let v = d.int("degree-value"), let type = d.value("degree-type") else { continue }
            let alter = Int((d.double("degree-alter") ?? 0).rounded())
            let acc = alter > 0 ? "#" : alter < 0 ? "b" : ""
            switch type {
            case "add": suffix += alter == 0 ? "add\(v)" : "\(acc)\(v)"
            case "alter": suffix += "\(acc)\(v)"
            default: break
            }
        }
        candidates.append(rootName + suffix + bass)
        for c in candidates {
            if let info = ChordInfo(symbol: c) { return info.symbol }
        }
        return nil
    }

    static func stepPC(_ step: String) -> Int? {
        ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][step.uppercased()]
    }

    private static func parseTime(_ t: XNode) -> TimeSignature? {
        if t.has("senza-misura") { return nil }
        guard let b = t.value("beats"), let beats = Int(b), let unit = t.int("beat-type") else { return nil }
        let ts = TimeSignature(beats: beats, beatUnit: unit)
        return ts.isValid ? ts : nil
    }

    /// Converts a metronome mark to quarter notes per minute.
    private static func metronomeBPM(_ m: XNode) -> Double? {
        guard let unit = m.value("beat-unit"), let perMinute = m.double("per-minute"), perMinute > 0 else { return nil }
        let quarters: [String: Double] = ["whole": 4, "half": 2, "quarter": 1, "eighth": 0.5, "16th": 0.25]
        guard var q = quarters[unit] else { return nil }
        if m.has("beat-unit-dot") { q *= 1.5 }
        return perMinute * q
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
