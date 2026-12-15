import XCTest
@testable import FWordCore

final class EditorTests: XCTestCase {
    func makeEditor(seed: UInt64 = 7) throws -> CompositionEditor {
        let c = try LocalMelodyGenerator().generate(GenerationRequest(seed: seed)).composition
        return CompositionEditor(composition: c)
    }

    func testTabEditChangesScorePitch() throws {
        var e = try makeEditor()
        let id = e.composition.notes[0].id
        try e.setPosition(noteID: id, string: 2, fret: 8) // B3 + 8 = G4 (67)
        let n = e.composition.notes.first { $0.id == id }!
        XCTAssertEqual(n.pitch, 67)
        XCTAssertEqual(n.position, FretPosition(string: 2, fret: 8))
        // The notation layout (score) shows the new pitch: written G5 = sounding G4 + octave.
        let layout = NotationLayout(composition: e.composition, availableWidth: 400)
        let item = layout.locate(noteID: id)!.item
        XCTAssertEqual(item.string, 2); XCTAssertEqual(item.fret, 8)
        XCTAssertEqual(item.staffStep, PitchSpeller.spell(midi: 79, fifths: e.composition.key.fifths).diatonicIndex - 30)
    }

    func testScoreEditChangesTab() throws {
        var e = try makeEditor()
        let id = e.composition.notes[1].id
        try e.setPitch(noteID: id, pitch: 72)
        let n = e.composition.notes.first { $0.id == id }!
        XCTAssertEqual(n.pitch, 72)
        let pos = try XCTUnwrap(n.position)
        XCTAssertEqual(FretboardMapper(composition: e.composition).pitch(of: pos), 72)
        XCTAssertTrue(CompositionValidator().validate(e.composition).isValid)
    }

    func testUndoRedo() throws {
        var e = try makeEditor()
        let original = e.composition
        let id = e.composition.notes[0].id
        try e.transposeNote(noteID: id, semitones: 2)
        try e.delete(noteID: e.composition.notes[2].id)
        XCTAssertNotEqual(e.composition, original)
        e.undo(); e.undo()
        XCTAssertEqual(e.composition, original)
        XCTAssertFalse(e.canUndo)
        e.redo()
        XCTAssertEqual(e.composition.notes.first { $0.id == id }!.pitch, original.notes[0].pitch + 2)
        // A new edit clears redo.
        try e.setTempo(150)
        XCTAssertFalse(e.canRedo)
    }

    func testMonophonyIsEnforced() throws {
        var e = try makeEditor()
        let first = e.composition.notes[0]
        XCTAssertThrowsError(try e.insert(pitch: 60, start: first.start, duration: 12))
        XCTAssertThrowsError(try e.setDuration(noteID: first.id, ticks: e.composition.totalTicks))
        XCTAssertThrowsError(try e.move(noteID: first.id, deltaTicks: -10_000))
    }

    func testInsertDeleteAndMove() throws {
        var e = try makeEditor()
        // Clear the last bar and add a note there.
        let mt = e.composition.timeSignature.measureTicks
        let lastBarStart = (e.composition.barCount - 1) * mt
        for n in e.composition.notes where n.end > lastBarStart { try e.delete(noteID: n.id) }
        let id = try e.insert(pitch: 64, start: lastBarStart, duration: 24)
        XCTAssertNotNil(e.composition.notes.first { $0.id == id }?.position)
        try e.move(noteID: id, deltaTicks: 24)
        XCTAssertEqual(e.composition.notes.first { $0.id == id }?.start, lastBarStart + 24)
        let added = try e.insertAfter(noteID: id, duration: 48)
        XCTAssertEqual(e.composition.notes.first { $0.id == added }?.start, lastBarStart + 48)
        XCTAssertTrue(CompositionValidator().validate(e.composition).isValid)
    }

    func testTechniqueRules() throws {
        var e = try makeEditor()
        let id = e.composition.notes[0].id
        try e.setPosition(noteID: id, string: 1, fret: 0)
        XCTAssertThrowsError(try e.setTechnique(noteID: id, technique: .bend, bendSemitones: 2))
        XCTAssertThrowsError(try e.setTechnique(noteID: id, technique: .vibrato))
        XCTAssertThrowsError(try e.setTechnique(noteID: id, technique: .hammerOn))
        try e.setPosition(noteID: id, string: 1, fret: 7)
        try e.setTechnique(noteID: id, technique: .bend, bendSemitones: 1)
        XCTAssertEqual(e.composition.notes.first { $0.id == id }?.technique, .bend)
        XCTAssertThrowsError(try e.setTechnique(noteID: id, technique: .bend, bendSemitones: 5))
        try e.setTechnique(noteID: id, technique: .palmMute)
        XCTAssertNil(e.composition.notes.first { $0.id == id }?.bendSemitones)
    }

    func testRetuneRemapsAllNotes() throws {
        var e = try makeEditor()
        _ = try e.setTuning(.dStandard, capo: 2)
        XCTAssertTrue(CompositionValidator().validate(e.composition).isValid)
        XCTAssertEqual(e.composition.tuning, .dStandard)
    }

    func testInvalidFretRejected() throws {
        var e = try makeEditor()
        XCTAssertThrowsError(try e.setPosition(noteID: e.composition.notes[0].id, string: 7, fret: 1))
        XCTAssertThrowsError(try e.setPosition(noteID: e.composition.notes[0].id, string: 1, fret: 30))
        XCTAssertThrowsError(try e.setPitch(noteID: e.composition.notes[0].id, pitch: 20))
    }
}
