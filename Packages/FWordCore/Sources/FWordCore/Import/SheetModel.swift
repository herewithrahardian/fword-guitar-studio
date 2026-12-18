import Foundation

/// Sheet-music file formats that can be read. Guitar Pro files, PDF and photos (optical music
/// recognition) are not supported; MuseScore, Guitar Pro and TuxGuitar can all export MusicXML.
public enum SheetFormat: String, Codable, Sendable, CaseIterable {
    case musicXML, compressedMusicXML, midi

    public var displayName: String {
        switch self {
        case .musicXML: "MusicXML"
        case .compressedMusicXML: "MusicXML (.mxl)"
        case .midi: "MIDI"
        }
    }

    /// File name extensions the importer accepts.
    public static let fileExtensions = ["musicxml", "xml", "mxl", "mid", "midi"]
}

/// One instrument part (MusicXML) or track/channel (MIDI) of a sheet file.
public struct SheetPart: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Pitched notes in the part, before reduction to a single melody line.
    public var noteCount: Int
    /// The part has a TAB staff with string and fret numbers.
    public var hasTab: Bool
    /// The part looks like a guitar (name, General MIDI program or TAB).
    public var isGuitar: Bool
}

/// What a file contains, shown before importing so the user can pick a part.
public struct SheetDocument: Sendable {
    public var format: SheetFormat
    public var title: String?
    public var parts: [SheetPart]
    public var recommendedPartID: String?
}

public struct SheetImportResult: Sendable {
    public var composition: Composition
    public var format: SheetFormat
    public var partName: String
    /// Everything that was changed or left out while reading, in plain language.
    public var warnings: [String]
}

public enum SheetImportError: Error, Equatable, Sendable, LocalizedError {
    case unrecognizedFormat
    case unsupported(String)
    case malformed(String)
    case partNotFound
    case noNotes

    public var errorDescription: String? {
        switch self {
        case .unrecognizedFormat:
            "This file is not MusicXML (.musicxml, .xml, .mxl) or MIDI (.mid)."
        case .unsupported(let why): why
        case .malformed(let why): why
        case .partNotFound: "That part is not in the file."
        case .noNotes: "The selected part has no notes that can be played on guitar."
        }
    }
}

// MARK: - Intermediate representation shared by the MusicXML and MIDI readers

/// One pitched note as read from a file, in ticks (48 per quarter) from the start of the song.
struct SheetEvent {
    var pitch: Int
    var start: Int
    var duration: Int
    var velocity: Int = 90
    var staff: Int = 1
    var voice: String = "1"
    var fromTabStaff = false
    var position: FretPosition?
    /// Technique written on this note (hammer-on/pull-off/slide "stop", bend, vibrato, palm mute).
    var technique: Technique?
    var bend: Double?
    /// A legato marker that starts on this note and belongs to the next one ("start" markers).
    var legatoToNext: Technique?
    var tieStart = false
    var tieStop = false
    var end: Int { start + duration }
}

struct SheetPartData {
    var id: String
    var name: String
    var program: Int?
    var events: [SheetEvent] = []
    var tabStaves: Set<Int> = []
    /// Open strings low → high, from the TAB staff details.
    var tuning: [Int]?
    var capo: Int?
    var keyFifths: Int?
    var keyMode: KeyMode?
    var time: TimeSignature?
    /// Rehearsal marks (section names) written in this part.
    var marks: [(tick: Int, label: String)] = []
    /// Chord symbols (MusicXML `<harmony>`, or the chord track of an F WORD MIDI file).
    var chords: [(tick: Int, symbol: String)] = []
    var unreadableChords = 0
    var warnings: [String] = []
    var skippedGrace = 0
    var skippedUnpitched = 0
    var offGrid = 0
    var hasTab: Bool { !tabStaves.isEmpty }
    var isGuitar: Bool {
        if hasTab { return true }
        if let p = program, (24...31).contains(p) { return true }
        let n = name.lowercased()
        return ["guitar", "gtr", "gitar", "guitare", "chitarra"].contains { n.contains($0) }
    }
}

struct ParsedSheet {
    var format: SheetFormat
    var title: String?
    var parts: [SheetPartData]
    /// Tempo in quarter notes per minute and where it applies.
    var tempos: [(tick: Int, bpm: Double)] = []
    var keyFifths: Int?
    var keyMode: KeyMode?
    var time: TimeSignature?
    var rehearsalMarks: [(tick: Int, label: String)] = []
    /// Chords that belong to no part (an F WORD MIDI chord track).
    var chords: [(tick: Int, symbol: String)] = []
    var hasRepeats = false
    var timeChanges = 0
    var keyChanges = 0
    var quantizedGrid: Int?
}
