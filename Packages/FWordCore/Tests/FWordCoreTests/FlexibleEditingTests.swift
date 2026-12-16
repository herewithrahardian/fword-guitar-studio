import XCTest
@testable import FWordCore

final class FlexibleEditingTests: XCTestCase {
    func song(seed: UInt64 = 7, bars: Int = 8) throws -> Composition {
        try LocalMelodyGenerator().generate(GenerationRequest(bars: bars, seed: seed)).composition
    }

    func assertValid(_ c: Composition, file: StaticString = #filePath, line: UInt = #line) {
        let r = CompositionValidator().validate(c)
        XCTAssertTrue(r.isValid, "\(r.errors)", file: file, line: line)
    }

    func testBlankSheetAndTypingFretsIntoTab() throws {
        let blank = Composition.blank(title: "Sketch", bars: 4)
        XCTAssertEqual(blank.source, .manual)
        XCTAssertTrue(blank.notes.isEmpty)
        assertValid(blank)

        var e = CompositionEditor(composition: blank)
        let a = try e.enterFret(tick: 0, string: 1, fret: 3, duration: Ticks.quarter)
        let b = try e.enterFret(tick: 48, string: 2, fret: 5, duration: Ticks.eighth)
        XCTAssertEqual(e.composition.notes.map(\.pitch), [67, 64])
        XCTAssertEqual(e.composition.notes.map(\.position), [FretPosition(string: 1, fret: 3), FretPosition(string: 2, fret: 5)])
        // Typing on a note that is already there changes it and keeps its length.
        let a2 = try e.enterFret(tick: 0, string: 3, fret: 0, duration: Ticks.sixteenth)
        XCTAssertEqual(a2, a)
        XCTAssertEqual(e.composition.notes[0].pitch, 55)
        XCTAssertEqual(e.composition.notes[0].duration, Ticks.quarter)
        // A staff tap writes a pitch; the fingering is chosen next to its neighbours.
        let c = try e.enterPitch(tick: 72, pitch: 62, duration: Ticks.eighth)
        XCTAssertEqual(e.composition.notes.first { $0.id == c }?.position.map { e.composition.tuning.openPitch(string: $0.string) + $0.fret }, 62)
        assertValid(e.composition)
        XCTAssertEqual(Set(e.composition.notes.map(\.id)), [a, b, c])

        XCTAssertThrowsError(try e.enterFret(tick: e.composition.totalTicks, string: 1, fret: 0, duration: 48)) {
            XCTAssertEqual($0 as? EditError, .outOfSong)
        }
        XCTAssertThrowsError(try e.enterFret(tick: 0, string: 1, fret: 40, duration: 48))
        XCTAssertThrowsError(try e.enterFret(tick: 0, string: 7, fret: 1, duration: 48))
        e.undo(); e.undo(); e.undo(); e.undo()
        XCTAssertTrue(e.composition.notes.isEmpty)
    }

    func testWritingInsideASoundingNoteShortensItAndFitsBeforeTheNext() throws {
        var e = CompositionEditor(composition: .blank(bars: 2))
        try e.enterPitch(tick: 0, pitch: 64, duration: Ticks.half)
        try e.enterPitch(tick: 96, pitch: 67, duration: Ticks.quarter)
        try e.enterPitch(tick: 48, pitch: 69, duration: Ticks.whole)
        XCTAssertEqual(e.composition.notes.map(\.start), [0, 48, 96])
        XCTAssertEqual(e.composition.notes.map(\.duration), [48, 48, 48])
        assertValid(e.composition)
    }

    func testTransposeAndScaleStepsOnASelection() throws {
        var e = CompositionEditor(composition: try song())
        let ids = Array(e.composition.sortedNotes().prefix(6).map(\.id))
        let before = e.composition.sortedNotes().prefix(6)
        try e.transpose(noteIDs: ids, semitones: 2)
        let after = e.composition.notes.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
        XCTAssertEqual(after.map(\.pitch), before.map { $0.pitch + 2 })
        // Notes that can stay on their string do.
        let sameString = zip(before, after).filter { $0.0.position?.string == $0.1.position?.string }.count
        XCTAssertGreaterThanOrEqual(sameString, 4)
        assertValid(e.composition)

        var k = CompositionEditor(composition: .blank(key: MusicKey(tonic: 4, mode: .minor)))
        let n = try k.enterPitch(tick: 0, pitch: 64, duration: 48)
        try k.stepInScale(noteIDs: [n], steps: 1)
        XCTAssertEqual(k.composition.notes[0].pitch, 66)
        try k.stepInScale(noteIDs: [n], steps: -2)
        XCTAssertEqual(k.composition.notes[0].pitch, 62)
        XCTAssertThrowsError(try k.transpose(noteIDs: [n], semitones: -40))
    }

    func testMoveSelectionTogether() throws {
        var e = CompositionEditor(composition: .blank(bars: 2))
        let a = try e.enterPitch(tick: 0, pitch: 64, duration: 24)
        let b = try e.enterPitch(tick: 24, pitch: 67, duration: 24)
        let c = try e.enterPitch(tick: 96, pitch: 69, duration: 48)
        try e.move(noteIDs: [a, b], deltaTicks: 48)
        XCTAssertEqual(e.composition.notes.map(\.start), [48, 72, 96])
        XCTAssertThrowsError(try e.move(noteIDs: [a, b], deltaTicks: 24)) { XCTAssertEqual($0 as? EditError, .noRoom) }
        XCTAssertThrowsError(try e.move(noteIDs: [c], deltaTicks: 400)) { XCTAssertEqual($0 as? EditError, .outOfSong) }
        assertValid(e.composition)
    }

    func testCopyPasteBarsAndGrowingTheSong() throws {
        let original = try song(bars: 4)
        var e = CompositionEditor(composition: original)
        let mt = original.timeSignature.measureTicks
        let clip = e.copyBars(0...0)
        XCTAssertEqual(clip.length, mt)
        try e.paste(clip, at: 2 * mt)
        let bar0 = e.composition.sortedNotes().filter { $0.start < mt }
        let bar2 = e.composition.sortedNotes().filter { $0.start >= 2 * mt && $0.start < 3 * mt }
        XCTAssertEqual(bar2.map(\.pitch), bar0.map(\.pitch))
        XCTAssertEqual(bar2.map { $0.start - 2 * mt }, bar0.map(\.start))
        XCTAssertEqual(e.composition.barCount, 4)
        assertValid(e.composition)
        // Pasting two bars into the last bar adds a bar.
        try e.paste(e.copyBars(0...1), at: 3 * mt)
        XCTAssertEqual(e.composition.barCount, 5)
        assertValid(e.composition)

        // Notes copied from a selection repeat straight after themselves.
        let firstTwo = Array(e.composition.sortedNotes().prefix(2))
        var d = CompositionEditor(composition: .blank(bars: 2))
        let x = try d.enterPitch(tick: 0, pitch: 64, duration: 24)
        let y = try d.enterPitch(tick: 24, pitch: 67, duration: 24)
        let copies = try d.duplicate(noteIDs: [x, y])
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(d.composition.notes.map(\.start), [0, 24, 48, 72])
        XCTAssertEqual(d.composition.notes.map(\.pitch), [64, 67, 64, 67])
        XCTAssertEqual(firstTwo.count, 2)
    }

    func testDuplicateInsertAndDeleteBarsKeepSectionsConsistent() throws {
        var c = try song(bars: 8)
        c.sections = [SongSection(kind: .intro, startBar: 0, barCount: 2), SongSection(kind: .verse, startBar: 2, barCount: 4),
                      SongSection(kind: .chorus, startBar: 6, barCount: 2)]
        let mt = c.timeSignature.measureTicks
        var e = CompositionEditor(composition: c)

        try e.duplicateBars(1...2)
        XCTAssertEqual(e.composition.barCount, 10)
        let src = c.sortedNotes().filter { $0.start >= mt && $0.start < 3 * mt }
        let dup = e.composition.sortedNotes().filter { $0.start >= 3 * mt && $0.start < 5 * mt }
        XCTAssertEqual(dup.map(\.pitch), src.map(\.pitch))
        let later = c.sortedNotes().filter { $0.start >= 3 * mt }
        let moved = e.composition.sortedNotes().filter { $0.start >= 5 * mt }
        XCTAssertEqual(moved.map(\.pitch), later.map(\.pitch))
        XCTAssertEqual(moved.map { $0.start - 2 * mt }, later.map(\.start))
        XCTAssertEqual(e.composition.sections.map(\.startBar), [0, 2, 8])
        XCTAssertEqual(e.composition.sections.map(\.barCount), [2, 6, 2])
        assertValid(e.composition)
        e.undo() // duplicating bars is one undo step
        XCTAssertEqual(e.composition, c)

        try e.insertBars(at: 8, count: 1)
        XCTAssertEqual(e.composition.barCount, 9)
        XCTAssertEqual(e.composition.sections.map(\.startBar), [0, 2, 6])
        XCTAssertEqual(e.composition.sections.map(\.barCount), [2, 4, 2])
        try e.deleteBars(1...2)
        XCTAssertEqual(e.composition.barCount, 7)
        XCTAssertEqual(e.composition.sections.map(\.startBar), [0, 1, 4])
        XCTAssertEqual(e.composition.sections.map(\.barCount), [1, 3, 2])
        XCTAssertFalse(e.composition.notes.contains { $0.start >= e.composition.totalTicks })
        assertValid(e.composition)
        XCTAssertThrowsError(try e.deleteBars(0...6))
    }

    func testKeyMeterAndGuitarChanges() throws {
        let original = try song()
        var e = CompositionEditor(composition: original)
        try e.setKey(MusicKey(tonic: 7, mode: .minor), scale: .minor, transposeNotes: true)
        XCTAssertEqual(e.composition.sortedNotes().map(\.pitch), original.sortedNotes().map { $0.pitch + 3 })
        assertValid(e.composition)
        e.undo()
        try e.setKey(MusicKey(tonic: 9, mode: .minor), scale: .dorian, transposeNotes: false)
        XCTAssertEqual(e.composition.sortedNotes().map(\.pitch), original.sortedNotes().map(\.pitch))
        XCTAssertEqual(e.composition.scale, .dorian)

        try e.setTimeSignature(.threeFour)
        XCTAssertEqual(e.composition.barCount, 11) // 8 bars of 4/4 = 10⅔ bars of 3/4
        XCTAssertEqual(e.composition.sortedNotes().map(\.start), original.sortedNotes().map(\.start))
        assertValid(e.composition)

        var g = CompositionEditor(composition: try song(seed: 31))
        try g.setTechniqueOnFirstFrettedNote(.bend, amount: 2)
        try g.setGuitarType(.classicalNylon)
        XCTAssertTrue(g.composition.notes.allSatisfy { ($0.bendSemitones ?? 0) <= 1 })
        XCTAssertTrue(g.composition.notes.allSatisfy { ($0.position?.fret ?? 0) + g.composition.capo <= 19 })
        assertValid(g.composition)
    }

    func testOverwritingDuration() throws {
        var e = CompositionEditor(composition: .blank(bars: 1))
        let a = try e.enterPitch(tick: 0, pitch: 64, duration: 24)
        try e.enterPitch(tick: 24, pitch: 65, duration: 24)
        try e.enterPitch(tick: 48, pitch: 67, duration: 48)
        XCTAssertThrowsError(try e.setDuration(noteID: a, ticks: 72))
        try e.setDuration(noteID: a, ticks: 72, overwrite: true)
        XCTAssertEqual(e.composition.notes.map(\.start), [0, 72])
        XCTAssertEqual(e.composition.notes.map(\.duration), [72, 24])
        assertValid(e.composition)
    }

    func testDragGroupIsOneUndoStep() throws {
        let original = try song()
        var e = CompositionEditor(composition: original)
        guard let last = e.composition.sortedNotes().last else { return XCTFail() }
        let room = e.composition.totalTicks - last.end
        e.beginGroup()
        for _ in 0..<min(3, room / 2) { try e.move(noteID: last.id, deltaTicks: 2) }
        try e.transposeNote(noteID: last.id, semitones: 1)
        e.endGroup()
        e.undo()
        XCTAssertEqual(e.composition, original)
        XCTAssertFalse(e.canUndo)
    }

    func testEditedSongSurvivesMusicXMLRoundTrip() throws {
        var e = CompositionEditor(composition: try song(bars: 4))
        try e.duplicateBars(0...1)
        try e.transpose(noteIDs: e.composition.noteIDs(inBars: 2...3), semitones: -2)
        try e.setTimeSignature(.sixEight)
        let back = try SheetImporter.importSheet(Data(MusicXMLExporter.export(e.composition).utf8)).composition
        XCTAssertEqual(back.sortedNotes().map(\.pitch), e.composition.sortedNotes().map(\.pitch))
        XCTAssertEqual(back.sortedNotes().map(\.start), e.composition.sortedNotes().map(\.start))
        XCTAssertEqual(back.sortedNotes().map(\.position), e.composition.sortedNotes().map(\.position))
        XCTAssertEqual(back.timeSignature, .sixEight)
    }
}

extension CompositionEditor {
    /// Test helper: puts a technique on the first note fretted above the open string.
    mutating func setTechniqueOnFirstFrettedNote(_ t: Technique, amount: Double) throws {
        guard let n = composition.sortedNotes().first(where: { ($0.position?.fret ?? 0) > 0 }) else { return }
        try setTechnique(noteID: n.id, technique: t, bendSemitones: amount)
    }
}

final class EditorGeometryTests: XCTestCase {
    func testStaffStepsGiveSoundingPitchesInTheKey() {
        XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: 0, fifths: 0), 52)   // bottom line: written E4, sounds E3
        XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: 1, fifths: 0), 53)   // F
        XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: 1, fifths: 1), 54)   // F# in G major
        XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: 4, fifths: -1), 58)  // Bb (middle line) in F major
        XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: -2, fifths: 0), 48)  // C below the staff
        XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: -7, fifths: 0), 40)  // low E, three ledger lines below
        // Every pitch the layout draws maps back to itself.
        for p in 40...88 {
            let written = PitchSpeller.spell(midi: p + 12, fifths: 0)
            if written.alter == 0 { XCTAssertEqual(PitchSpeller.soundingPitch(staffStep: written.diatonicIndex - 30, fifths: 0), p) }
        }
    }

    func testTickForXInvertsTheLayout() throws {
        let c = try LocalMelodyGenerator().generate(GenerationRequest(bars: 8, seed: 3)).composition
        let layout = NotationLayout(composition: c, availableWidth: 360)
        for system in layout.systems {
            for item in system.measures.flatMap(\.items) where item.start % Ticks.sixteenth == 0 {
                XCTAssertEqual(system.tick(forX: item.x, grid: Ticks.sixteenth), item.start)
            }
            XCTAssertEqual(system.tick(forX: -50), system.startTick)
            XCTAssertLessThan(system.tick(forX: 10_000), system.endTick)
        }
    }
}
