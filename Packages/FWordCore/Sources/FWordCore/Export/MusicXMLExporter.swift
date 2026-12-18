import Foundation

/// MusicXML 4.0 (partwise) export with two staves: standard notation (treble 8vb clef, as
/// guitar is written) and TAB with string/fret, tuning and capo. Uses the same layout data as
/// the on-screen score, so durations, ties, triplets and accidentals match what the user sees.
public enum MusicXMLExporter {
    public static func export(_ c: Composition) -> String {
        let layout = NotationLayout(composition: c, availableWidth: 1_000_000)
        let measures = layout.systems.flatMap(\.measures)
        let byID = Dictionary(uniqueKeysWithValues: c.notes.map { ($0.id, $0) })
        let sorted = c.sortedNotes()
        var nextTechnique: [UUID: Technique] = [:]
        for i in sorted.indices.dropLast() where sorted[i + 1].technique.isLegatoFromPrevious {
            nextTechnique[sorted[i].id] = sorted[i + 1].technique
        }

        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
        <score-partwise version="4.0">
          <work><work-title>\(esc(c.title))</work-title></work>
          <identification>
            <encoding><software>F WORD</software><encoding-date>\(isoDate(c.createdAt))</encoding-date></encoding>
          </identification>
          <part-list>
            <score-part id="P1">
              <part-name>\(esc(c.guitarType.displayName))</part-name>
              <score-instrument id="P1-I1"><instrument-name>\(esc(c.guitarType.displayName))</instrument-name></score-instrument>
              <midi-instrument id="P1-I1"><midi-channel>1</midi-channel><midi-program>\(Int(c.guitarType.generalMIDIProgram) + 1)</midi-program></midi-instrument>
            </score-part>
          </part-list>
          <part id="P1">

        """
        let mt = c.timeSignature.measureTicks
        for m in measures {
            x += "    <measure number=\"\(m.index + 1)\">\n"
            if m.index == 0 {
                x += attributes(c)
                x += """
                      <direction placement="above">
                        <direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>\(c.tempo)</per-minute></metronome></direction-type>
                        <staff>1</staff><sound tempo="\(c.tempo)"/>
                      </direction>

                """
            }
            if let label = m.sectionLabel {
                x += "      <direction placement=\"above\"><direction-type><rehearsal>\(esc(label))</rehearsal></direction-type><staff>1</staff></direction>\n"
            }
            let measureChords = c.chords.filter { $0.start >= m.startTick && $0.start < m.endTick }
            for staff in 1...2 {
                if staff == 2 { x += "      <backup><duration>\(mt)</duration></backup>\n" }
                var openTriplet = false
                for (k, it) in m.items.enumerated() {
                    if staff == 1 {
                        // Chord symbols go just before the note or rest they start under.
                        let last = k == m.items.count - 1
                        for ch in measureChords where ch.start >= it.start && (ch.start < it.start + it.duration || last) {
                            x += harmony(ch.symbol, offset: ch.start - it.start)
                        }
                    }
                    x += note(it, staff: staff, note: it.noteID.flatMap { byID[$0] }, c: c, items: m.items, k: k,
                              nextTechnique: it.noteID.flatMap { nextTechnique[$0] }, openTriplet: &openTriplet)
                }
            }
            if m.index == measures.count - 1 {
                x += "      <barline location=\"right\"><bar-style>light-heavy</bar-style></barline>\n"
            }
            x += "    </measure>\n"
        }
        x += "  </part>\n</score-partwise>\n"
        return x
    }

    /// MusicXML kind values for the chord types the app writes (anything else is "other" with
    /// the symbol as its display text).
    static let harmonyKinds: [String: String] = [
        "": "major", "m": "minor", "aug": "augmented", "dim": "diminished", "7": "dominant", "maj7": "major-seventh",
        "m7": "minor-seventh", "dim7": "diminished-seventh", "7#5": "augmented-seventh", "m7b5": "half-diminished",
        "m(maj7)": "major-minor", "6": "major-sixth", "m6": "minor-sixth", "9": "dominant-ninth", "maj9": "major-ninth",
        "m9": "minor-ninth", "11": "dominant-11th", "m11": "minor-11th", "13": "dominant-13th", "maj13": "major-13th",
        "m13": "minor-13th", "sus2": "suspended-second", "sus4": "suspended-fourth", "5": "power",
    ]

    static func harmony(_ symbol: String, offset: Int) -> String {
        guard let info = ChordInfo(symbol: symbol) else { return "" }
        func step(_ name: String, tag: String) -> String {
            let letter = String(name.prefix(1))
            let alter = name.dropFirst().reduce(0) { $0 + ($1 == "#" ? 1 : $1 == "b" ? -1 : 0) }
            return "<\(tag)-step>\(letter)</\(tag)-step>" + (alter != 0 ? "<\(tag)-alter>\(alter)</\(tag)-alter>" : "")
        }
        var h = "      <harmony print-frame=\"no\">\n"
        h += "        <root>\(step(info.rootName, tag: "root"))</root>\n"
        h += "        <kind text=\"\(esc(info.suffix))\">\(harmonyKinds[info.suffix] ?? "other")</kind>\n"
        if let b = info.bassName { h += "        <bass>\(step(b, tag: "bass"))</bass>\n" }
        if offset != 0 { h += "        <offset>\(offset)</offset>\n" }
        h += "        <staff>1</staff>\n      </harmony>\n"
        return h
    }

    static func attributes(_ c: Composition) -> String {
        var tuning = ""
        for (line, midi) in c.tuning.openStrings.enumerated() {
            let sp = PitchSpeller.spell(midi: midi, fifths: 0)
            tuning += "          <staff-tuning line=\"\(line + 1)\"><tuning-step>\(sp.stepLetter)</tuning-step>"
            if sp.alter != 0 { tuning += "<tuning-alter>\(sp.alter)</tuning-alter>" }
            tuning += "<tuning-octave>\(sp.octave)</tuning-octave></staff-tuning>\n"
        }
        let capo = c.capo > 0 ? "          <capo>\(c.capo)</capo>\n" : ""
        return """
              <attributes>
                <divisions>\(Ticks.perQuarter)</divisions>
                <key><fifths>\(c.key.fifths)</fifths><mode>\(c.key.mode.rawValue)</mode></key>
                <time><beats>\(c.timeSignature.beats)</beats><beat-type>\(c.timeSignature.beatUnit)</beat-type></time>
                <staves>2</staves>
                <clef number="1"><sign>G</sign><line>2</line><clef-octave-change>-1</clef-octave-change></clef>
                <clef number="2"><sign>TAB</sign><line>5</line></clef>
                <staff-details number="2">
                  <staff-lines>6</staff-lines>
        \(tuning)\(capo)        </staff-details>
              </attributes>

        """
    }

    static func typeName(_ v: NoteValue) -> String {
        switch v {
        case .whole: "whole"
        case .half: "half"
        case .quarter: "quarter"
        case .eighth: "eighth"
        case .sixteenth: "16th"
        case .thirtySecond: "32nd"
        }
    }

    static func note(_ it: LayoutItem, staff: Int, note n: NoteEvent?, c: Composition, items: [LayoutItem], k: Int,
                     nextTechnique: Technique?, openTriplet: inout Bool) -> String {
        let voice = staff == 1 ? 1 : 5
        var s = "      <note>\n"
        if let n {
            let sp = PitchSpeller.spell(midi: n.pitch, fifths: c.key.fifths)
            s += "        <pitch><step>\(sp.stepLetter)</step>"
            if sp.alter != 0 { s += "<alter>\(sp.alter)</alter>" }
            s += "<octave>\(sp.octave)</octave></pitch>\n"
        } else {
            let whole = items.count == 1 && it.value == .whole
            s += whole ? "        <rest measure=\"yes\"/>\n" : "        <rest/>\n"
        }
        s += "        <duration>\(it.duration)</duration>\n"
        if n != nil {
            if it.isTieContinuation { s += "        <tie type=\"stop\"/>\n" }
            if it.tiedToNext { s += "        <tie type=\"start\"/>\n" }
        }
        s += "        <voice>\(voice)</voice>\n"
        if !(n == nil && items.count == 1 && it.value == .whole) {
            s += "        <type>\(typeName(it.value))</type>\n"
            for _ in 0..<it.dots { s += "        <dot/>\n" }
        }
        if staff == 1, n != nil, let acc = it.accidental {
            let name: String = switch acc {
            case .sharp: "sharp"
            case .flat: "flat"
            case .natural: "natural"
            case .doubleSharp: "double-sharp"
            case .doubleFlat: "flat-flat"
            }
            s += "        <accidental>\(name)</accidental>\n"
        }
        if it.isTriplet { s += "        <time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification>\n" }
        if staff == 1 && n != nil && it.value.hasStem { s += "        <stem>\(it.stemUp ? "up" : "down")</stem>\n" }
        s += "        <staff>\(staff)</staff>\n"
        if let g = it.beamGroup, it.value.flagCount > 0 {
            let groupItems = items.filter { $0.beamGroup == g }
            let pos = groupItems.firstIndex { $0.id == it.id } ?? 0
            let kind = pos == 0 ? "begin" : (pos == groupItems.count - 1 ? "end" : "continue")
            for level in 1...it.value.flagCount { s += "        <beam number=\"\(level)\">\(kind)</beam>\n" }
        }

        var notations = ""
        if n != nil {
            if it.isTieContinuation { notations += "<tied type=\"stop\"/>" }
            if it.tiedToNext { notations += "<tied type=\"start\"/>" }
        }
        if it.isTriplet, let g = it.tripletGroup {
            let group = items.filter { $0.tripletGroup == g }
            if group.first?.id == it.id { notations += "<tuplet type=\"start\" bracket=\"yes\"/>"; openTriplet = true }
            if group.last?.id == it.id && openTriplet { notations += "<tuplet type=\"stop\"/>"; openTriplet = false }
        }
        if let n {
            var technical = ""
            if staff == 2, let pos = n.position { technical += "<string>\(pos.string)</string><fret>\(pos.fret)</fret>" }
            let first = !it.isTieContinuation
            let last = !it.tiedToNext
            if first {
                switch n.technique {
                case .hammerOn: technical += "<hammer-on type=\"stop\"/>"
                case .pullOff: technical += "<pull-off type=\"stop\"/>"
                case .bend: technical += "<bend><bend-alter>\(formatNumber(n.bendSemitones ?? 2))</bend-alter></bend>"
                case .palmMute: technical += "<other-technical>P.M.</other-technical>"
                default: break
                }
                if n.technique == .slide { notations += "<slide type=\"stop\" line-type=\"solid\"/>" }
            }
            if last, let nt = nextTechnique {
                switch nt {
                case .hammerOn: technical += "<hammer-on type=\"start\">H</hammer-on>"
                case .pullOff: technical += "<pull-off type=\"start\">P</pull-off>"
                case .slide: notations += "<slide type=\"start\" line-type=\"solid\"/>"
                default: break
                }
            }
            if !technical.isEmpty { notations += "<technical>\(technical)</technical>" }
            if n.technique == .vibrato && first { notations += "<ornaments><wavy-line type=\"start\"/><wavy-line type=\"stop\"/></ornaments>" }
        }
        if !notations.isEmpty { s += "        <notations>\(notations)</notations>\n" }
        s += "      </note>\n"
        return s
    }

    static func formatNumber(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func isoDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
