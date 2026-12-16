import XCTest
@testable import FWordCore

final class SheetImportTests: XCTestCase {
    // MARK: Helpers

    func generated(seed: UInt64, _ configure: (inout GenerationRequest) -> Void = { _ in }) throws -> Composition {
        var req = GenerationRequest(genre: .blues, style: .bluesLicks, bars: 8, difficulty: .advanced, seed: seed)
        configure(&req)
        return try LocalMelodyGenerator().generate(req).composition
    }

    func assertSameMelody(_ a: Composition, _ b: Composition, durations: Bool = true, positions: Bool = true,
                          techniques: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let x = a.sortedNotes(), y = b.sortedNotes()
        XCTAssertEqual(x.count, y.count, "note count", file: file, line: line)
        for (n, m) in zip(x, y) {
            XCTAssertEqual(n.pitch, m.pitch, "pitch at \(n.start)", file: file, line: line)
            XCTAssertEqual(n.start, m.start, "start", file: file, line: line)
            if durations { XCTAssertEqual(n.duration, m.duration, "duration at \(n.start)", file: file, line: line) }
            if positions { XCTAssertEqual(n.position, m.position, "position at \(n.start)", file: file, line: line) }
            if techniques {
                XCTAssertEqual(n.technique, m.technique, "technique at \(n.start)", file: file, line: line)
                XCTAssertEqual(n.bendSemitones, m.bendSemitones, "bend at \(n.start)", file: file, line: line)
            }
        }
    }

    // MARK: MusicXML round trips through our own exporter

    func testMusicXMLRoundTripKeepsNotesFingeringsAndTechniques() throws {
        for seed in [UInt64(3), 11, 42, 77] {
            let original = try generated(seed: seed)
            let xml = MusicXMLExporter.export(original)
            let result = try SheetImporter.importSheet(Data(xml.utf8), fileName: "song.musicxml")
            let c = result.composition
            assertSameMelody(original, c)
            XCTAssertEqual(c.tempo, original.tempo)
            XCTAssertEqual(c.key, original.key)
            XCTAssertEqual(c.timeSignature, original.timeSignature)
            XCTAssertEqual(c.barCount, original.barCount)
            XCTAssertEqual(c.tuning.openStrings, original.tuning.openStrings)
            XCTAssertEqual(c.capo, original.capo)
            XCTAssertEqual(c.sections.map(\.kind), original.sections.map(\.kind))
            XCTAssertEqual(c.sections.map(\.startBar), original.sections.map(\.startBar))
            XCTAssertEqual(c.title, original.title)
            XCTAssertEqual(c.source, .imported(format: .musicXML))
            XCTAssertTrue(CompositionValidator().validate(c).isValid)
            XCTAssertFalse(result.warnings.contains { $0.contains("left out") }, "\(result.warnings)")
        }
    }

    func testRoundTripWithCapoDropDCompoundMeterAndTechniques() throws {
        let original = try generated(seed: 5) {
            $0.tuning = .dropD
            $0.capo = 3
            $0.timeSignature = .sixEight
            $0.key = MusicKey(tonic: 2, mode: .minor)
            $0.influence = .psychedelicBlues
        }
        XCTAssertTrue(original.notes.contains { $0.technique != .normal })
        let c = try SheetImporter.importSheet(Data(MusicXMLExporter.export(original).utf8)).composition
        assertSameMelody(original, c)
        XCTAssertEqual(c.tuning.id, Tuning.dropD.id)
        XCTAssertEqual(c.capo, 3)
        XCTAssertEqual(c.timeSignature, .sixEight)
        XCTAssertEqual(c.key, original.key)
    }

    func testNotationAnOctaveAboveTheTabIsCorrectedFromTheTab() throws {
        let original = try generated(seed: 21)
        // Write every <octave> one higher, as an editor that ignores the 8vb clef would.
        var xml = MusicXMLExporter.export(original)
        let regex = try NSRegularExpression(pattern: "<octave>(\\d)</octave>")
        for m in regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).reversed() {
            let r = Range(m.range(at: 1), in: xml)!
            xml.replaceSubrange(r, with: String(Int(xml[r])! + 1))
        }
        let result = try SheetImporter.importSheet(Data(xml.utf8))
        assertSameMelody(original, result.composition)
        XCTAssertTrue(result.warnings.contains { $0.contains("octave") }, "\(result.warnings)")
    }

    // MARK: Handwritten fixtures

    /// MuseScore-style: two parts, pickup bar, chord, second voice, tie across the bar line,
    /// grace note, triplets, octave transposition, rehearsal marks and a repeat.
    static let museScoreStyle = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 3.1 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
    <score-partwise version="3.1">
      <movement-title>Fixture Song</movement-title>
      <part-list>
        <score-part id="P1"><part-name>Flute</part-name></score-part>
        <score-part id="P2"><part-name>Electric Guitar</part-name>
          <midi-instrument id="P2-I1"><midi-channel>2</midi-channel><midi-program>28</midi-program></midi-instrument></score-part>
      </part-list>
      <part id="P1">
        <measure number="0" implicit="yes">
          <attributes><divisions>2</divisions><key><fifths>1</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
          <note><pitch><step>C</step><octave>5</octave></pitch><duration>2</duration><voice>1</voice><type>quarter</type></note>
        </measure>
        <measure number="1">
          <note><pitch><step>D</step><octave>5</octave></pitch><duration>8</duration><voice>1</voice><type>whole</type></note>
        </measure>
      </part>
      <part id="P2">
        <measure number="0" implicit="yes">
          <attributes>
            <divisions>480</divisions>
            <key><fifths>1</fifths><mode>major</mode></key>
            <time><beats>4</beats><beat-type>4</beat-type></time>
            <clef><sign>G</sign><line>2</line></clef>
            <transpose><diatonic>0</diatonic><chromatic>0</chromatic><octave-change>-1</octave-change></transpose>
          </attributes>
          <direction placement="above">
            <direction-type><metronome><beat-unit>half</beat-unit><per-minute>48</per-minute></metronome></direction-type>
            <sound tempo="96"/>
          </direction>
          <note><pitch><step>D</step><octave>5</octave></pitch><duration>240</duration><voice>1</voice><type>eighth</type></note>
          <note><pitch><step>E</step><octave>5</octave></pitch><duration>240</duration><voice>1</voice><type>eighth</type></note>
        </measure>
        <measure number="1">
          <direction placement="above"><direction-type><rehearsal>Verse</rehearsal></direction-type></direction>
          <note><grace slash="yes"/><pitch><step>F</step><alter>1</alter><octave>5</octave></pitch><voice>1</voice><type>eighth</type></note>
          <note><pitch><step>G</step><octave>5</octave></pitch><duration>480</duration><voice>1</voice><type>quarter</type></note>
          <note><chord/><pitch><step>B</step><octave>4</octave></pitch><duration>480</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>A</step><octave>5</octave></pitch><duration>960</duration><voice>1</voice><type>half</type></note>
          <note><pitch><step>B</step><octave>5</octave></pitch><duration>480</duration><tie type="start"/><voice>1</voice><type>quarter</type>
            <notations><tied type="start"/></notations></note>
          <backup><duration>1920</duration></backup>
          <forward><duration>240</duration></forward>
          <note><pitch><step>G</step><octave>3</octave></pitch><duration>1680</duration><voice>2</voice></note>
        </measure>
        <measure number="2">
          <direction placement="above"><direction-type><rehearsal>Chorus</rehearsal></direction-type></direction>
          <note><pitch><step>B</step><octave>5</octave></pitch><duration>480</duration><tie type="stop"/><voice>1</voice><type>quarter</type>
            <notations><tied type="stop"/></notations></note>
          <note><pitch><step>C</step><octave>6</octave></pitch><duration>320</duration><voice>1</voice><type>eighth</type>
            <time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
          <note><pitch><step>B</step><octave>5</octave></pitch><duration>320</duration><voice>1</voice><type>eighth</type>
            <time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
          <note><pitch><step>A</step><octave>5</octave></pitch><duration>320</duration><voice>1</voice><type>eighth</type>
            <time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
          <note><pitch><step>G</step><octave>5</octave></pitch><duration>480</duration><voice>1</voice><type>quarter</type></note>
          <barline location="right"><bar-style>light-heavy</bar-style><repeat direction="backward"/></barline>
        </measure>
      </part>
    </score-partwise>
    """#

    func testMuseScoreStyleFixture() throws {
        let data = Data(Self.museScoreStyle.utf8)
        XCTAssertEqual(SheetImporter.detectFormat(data), .musicXML)
        let doc = try SheetImporter.inspect(data)
        XCTAssertEqual(doc.parts.map(\.name), ["Flute", "Electric Guitar"])
        XCTAssertEqual(doc.recommendedPartID, "P2")
        XCTAssertTrue(doc.parts[1].isGuitar)
        XCTAssertFalse(doc.parts[0].isGuitar)

        let result = try SheetImporter.importSheet(data, fileName: "fixture.musicxml")
        let c = result.composition
        XCTAssertEqual(c.title, "Fixture Song")
        XCTAssertEqual(c.tempo, 96)
        XCTAssertEqual(c.key, MusicKey(tonic: 7, mode: .major))
        XCTAssertEqual(c.timeSignature, .fourFour)
        XCTAssertEqual(c.barCount, 3)
        XCTAssertEqual(c.guitarType, .cleanElectric)
        // Sounding pitches: written an octave above (transpose octave-change -1).
        let notes = c.sortedNotes()
        XCTAssertEqual(notes.map(\.pitch), [62, 64, 67, 69, 71, 72, 71, 69, 67])
        // Pickup sits at the end of bar 1; tie joined across the bar line; triplets of 32 ticks.
        XCTAssertEqual(notes.map(\.start), [144, 168, 192, 240, 336, 432, 464, 496, 528])
        XCTAssertEqual(notes.map(\.duration), [24, 24, 48, 96, 96, 32, 32, 32, 48])
        XCTAssertEqual(c.sections.map(\.kind), [.verse, .chorus])
        XCTAssertEqual(c.sections.map(\.startBar), [1, 2])
        XCTAssertTrue(CompositionValidator().validate(c).isValid)
        let w = result.warnings.joined(separator: "\n")
        XCTAssertTrue(w.contains("1 chord note was left out"), w)
        XCTAssertTrue(w.contains("lower voice"), w)
        XCTAssertTrue(w.contains("1 grace note was left out"), w)
        XCTAssertTrue(w.contains("Repeat signs"), w)

        let flute = try SheetImporter.importSheet(data, partID: "P1").composition
        XCTAssertEqual(flute.sortedNotes().count, 2)
        XCTAssertThrowsError(try SheetImporter.importSheet(data, partID: "P9")) {
            XCTAssertEqual($0 as? SheetImportError, .partNotFound)
        }
    }

    func testGuitarProStyleTabKeepsFileFingeringsAndTechniques() throws {
        let result = try SheetImporter.importSheet(Data(SheetFixtures.tabOnly.utf8), fileName: "riff.musicxml")
        let c = result.composition
        XCTAssertEqual(c.title, "Tab Fixture")
        XCTAssertEqual(c.tuning.id, Tuning.dropD.id)
        XCTAssertEqual(c.capo, 2)
        XCTAssertEqual(c.tempo, 140)
        XCTAssertEqual(c.timeSignature, .threeFour)
        XCTAssertEqual(c.key, MusicKey(tonic: 2, mode: .minor))
        XCTAssertEqual(c.guitarType, .acousticSteel)
        let n = c.sortedNotes()
        XCTAssertEqual(n.map(\.pitch), [55, 57, 55, 69, 40, 64, 66])
        XCTAssertEqual(n.map { $0.position.map { [$0.string, $0.fret] } ?? [] },
                       [[4, 3], [4, 5], [4, 3], [2, 8], [6, 0], [3, 7], [3, 9]])
        XCTAssertEqual(n.map(\.technique), [.normal, .hammerOn, .pullOff, .bend, .palmMute, .normal, .slide])
        XCTAssertEqual(n[3].bendSemitones, 1)
        XCTAssertTrue(CompositionValidator().validate(c).isValid)
        XCTAssertFalse(result.warnings.contains { $0.contains("worked out again") }, "\(result.warnings)")
    }

    func testCompressedMusicXML() throws {
        let data = Data(base64Encoded: SheetFixtures.mxlDeflatedBase64)!
        XCTAssertEqual(SheetImporter.detectFormat(data), .compressedMusicXML)
        let result = try SheetImporter.importSheet(data, fileName: "riff.mxl")
        XCTAssertEqual(result.format, .compressedMusicXML)
        XCTAssertEqual(result.composition.source, .imported(format: .compressedMusicXML))
        let plain = try SheetImporter.importSheet(Data(SheetFixtures.tabOnly.utf8)).composition
        assertSameMelody(plain, result.composition)
    }

    func testInflateMatchesZlib() throws {
        let text = Array(SheetFixtures.inflateText.utf8)
        for (b64, expected) in [(SheetFixtures.inflateStored600Base64, Array(text.prefix(600))),
                                (SheetFixtures.inflateFixedBase64, text),
                                (SheetFixtures.inflateDynamicBase64, text)] {
            let out = try Inflate.inflate([UInt8](Data(base64Encoded: b64)!), limit: 1 << 20)
            XCTAssertEqual(out, expected)
        }
        // A damaged stream fails cleanly instead of crashing.
        var bad = [UInt8](Data(base64Encoded: SheetFixtures.inflateDynamicBase64)!)
        bad.removeLast(20)
        XCTAssertThrowsError(try Inflate.inflate(bad, limit: 1 << 20))
        XCTAssertThrowsError(try Inflate.inflate([UInt8](Data(base64Encoded: SheetFixtures.inflateFixedBase64)!), limit: 100))
    }

    func testLongSheetsAreAllowedPastTheGeneratorLimit() throws {
        var xml = """
        <?xml version="1.0"?><score-partwise><part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list><part id="P1">
        """
        for bar in 0..<80 {
            xml += "<measure number=\"\(bar + 1)\">"
            if bar == 0 { xml += "<attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>" }
            let pitch = ["E", "G", "A", "B"][bar % 4]
            xml += "<note><pitch><step>\(pitch)</step><octave>4</octave></pitch><duration>4</duration><voice>1</voice><type>whole</type></note></measure>"
        }
        xml += "</part></score-partwise>"
        let result = try SheetImporter.importSheet(Data(xml.utf8))
        XCTAssertEqual(result.composition.barCount, 80)
        XCTAssertTrue(CompositionValidator().validate(result.composition).isValid)
        XCTAssertTrue(result.warnings.contains { $0.contains("no tempo") })
        var tooLong = result.composition
        tooLong.barCount = Composition.barLimit.upperBound + 1
        XCTAssertFalse(CompositionValidator().validate(tooLong).isValid)
    }

    // MARK: MIDI

    func testMIDIRoundTrip() throws {
        for seed in [UInt64(8), 19] {
            let original = try generated(seed: seed) { $0.key = MusicKey(tonic: 9, mode: .minor) }
            let result = try SheetImporter.importSheet(MIDIExporter.export(original), fileName: "song.mid")
            let c = result.composition
            XCTAssertEqual(c.source, .imported(format: .midi))
            // Palm-muted notes are written shorter in MIDI; everything else keeps its length.
            let a = original.sortedNotes(), b = c.sortedNotes()
            XCTAssertEqual(a.map(\.pitch), b.map(\.pitch))
            XCTAssertEqual(a.map(\.start), b.map(\.start))
            for (x, y) in zip(a, b) where x.technique != .palmMute { XCTAssertEqual(x.duration, y.duration) }
            XCTAssertEqual(c.tempo, original.tempo)
            XCTAssertEqual(c.timeSignature, original.timeSignature)
            XCTAssertEqual(c.key, original.key)
            XCTAssertEqual(c.title, original.title)
            XCTAssertEqual(c.sections.map(\.kind), original.sections.map(\.kind))
            XCTAssertEqual(c.guitarType, original.guitarType)
            XCTAssertTrue(CompositionValidator().validate(c).isValid)
            XCTAssertTrue(result.warnings.contains { $0.contains("MIDI has no TAB") })
        }
    }

    /// A minimal format-0 MIDI file with the given (tick, pitch, length) notes on one channel.
    func midi(ppq: Int, channel: UInt8 = 0, program: UInt8? = nil, _ notes: [(Int, UInt8, Int)]) -> Data {
        var events: [(Int, [UInt8])] = []
        if let p = program { events.append((0, [0xC0 | channel, p])) }
        for (t, p, l) in notes {
            events.append((t, [0x90 | channel, p, 100]))
            events.append((t + l, [0x80 | channel, p, 0]))
        }
        events.sort { $0.0 < $1.0 }
        var track: [UInt8] = []
        var last = 0
        func vlq(_ v: Int) -> [UInt8] {
            var out = [UInt8(v & 0x7F)]
            var x = v >> 7
            while x > 0 { out.insert(UInt8(x & 0x7F) | 0x80, at: 0); x >>= 7 }
            return out
        }
        for (t, bytes) in events { track += vlq(t - last) + bytes; last = t }
        track += [0x00, 0xFF, 0x2F, 0x00]
        var d: [UInt8] = Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, UInt8(ppq >> 8), UInt8(ppq & 0xFF)]
        let n = track.count
        d += Array("MTrk".utf8) + [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)] + track
        return Data(d)
    }

    func testPlayedInMIDIIsQuantizedAndChordsReduced() throws {
        // 16th notes at 96 PPQ (24 ticks each) with a few ticks of human timing, plus a chord.
        let jitter = [0, 2, -1, 3, -2, 1, 0, -3]
        var notes: [(Int, UInt8, Int)] = []
        let line: [UInt8] = [64, 67, 69, 71, 72, 71, 69, 67]
        for (i, p) in line.enumerated() { notes.append((max(0, i * 24 + jitter[i]), p, 20)) }
        notes.append((192, 76, 96)); notes.append((192, 60, 96)) // dyad: top note kept
        let result = try SheetImporter.importSheet(midi(ppq: 96, program: 29, notes))
        let c = result.composition
        XCTAssertEqual(c.sortedNotes().map(\.start), [0, 12, 24, 36, 48, 60, 72, 84, 96])
        XCTAssertEqual(c.sortedNotes().map(\.pitch), line.map(Int.init) + [76])
        XCTAssertEqual(c.guitarType, .overdriveElectric)
        XCTAssertTrue(result.warnings.contains { $0.contains("rounded to 1/16 notes") }, "\(result.warnings)")
        XCTAssertTrue(result.warnings.contains { $0.contains("chord note") })
        XCTAssertTrue(result.warnings.contains { $0.contains("120 BPM") })
    }

    func testMIDIBelowStandardTuningUsesDropD() throws {
        let c = try SheetImporter.importSheet(midi(ppq: 480, [(0, 38, 480), (480, 45, 480), (960, 50, 480)])).composition
        XCTAssertEqual(c.tuning.id, Tuning.dropD.id)
        XCTAssertEqual(c.sortedNotes().map(\.pitch), [38, 45, 50])
    }

    // MARK: Errors

    func testUnsupportedAndBrokenFilesExplainThemselves() {
        func message(_ data: Data, _ name: String?) -> String {
            do { _ = try SheetImporter.importSheet(data, fileName: name); return "no error" } catch {
                return (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
        XCTAssertTrue(message(Data([1, 2, 3, 4, 5]), "song.gp5").contains("Guitar Pro"))
        XCTAssertTrue(message(Data("%PDF-1.4".utf8), "score.pdf").contains("optical music recognition"))
        XCTAssertTrue(message(Data([1, 2, 3, 4, 5]), "notes.txt").contains("not MusicXML"))
        XCTAssertTrue(message(Data("<score-timewise version=\"3.0\"></score-timewise>".utf8), "x.xml").contains("Timewise"))
        XCTAssertTrue(message(Data("<score-partwise><part-list>".utf8), "x.xml").contains("well-formed"))
        XCTAssertTrue(message(midi(ppq: 96, channel: 9, [(0, 36, 24), (24, 38, 24)]), "drums.mid").contains("drums"))
        XCTAssertTrue(message(Data("MThd".utf8) + Data([0, 0, 0, 6, 0, 1, 0, 1, 0xE7, 0x28]), "smpte.mid").contains("SMPTE"))
        // Truncated archive.
        let mxl = Data(base64Encoded: SheetFixtures.mxlDeflatedBase64)!
        XCTAssertNotEqual(message(mxl.prefix(mxl.count / 2), "x.mxl"), "no error")
    }
}
