import Foundation
import FWordCore

// For several requests: the exact Request JSON the app sends, and a valid Song produced by the
// local generator in contract form. The backend tests check that its validator accepts them.
let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let cases: [(String, GenerationRequest)] = [
    ("rock-eminor-4-4", GenerationRequest(genre: .rock, mood: .emotional, style: .emotionalLead, key: MusicKey(tonic: 4, mode: .minor),
                                          scale: .minorPentatonic, tempo: 96, timeSignature: .fourFour, bars: 8, difficulty: .intermediate,
                                          guitarType: .overdriveElectric, tuning: .standard, capo: 0, seed: 1)),
    ("folk-g-6-8-capo", GenerationRequest(genre: .folk, mood: .peaceful, style: .mainMelody, key: MusicKey(tonic: 7, mode: .major),
                                          scale: .major, tempo: 120, timeSignature: TimeSignature(beats: 6, beatUnit: 8), bars: 16,
                                          difficulty: .beginner, guitarType: .acousticSteel, tuning: .standard, capo: 2, seed: 2)),
    ("blues-a-dropd-solo", GenerationRequest(genre: .blues, mood: .melancholic, style: .guitarSolo, key: MusicKey(tonic: 9, mode: .minor),
                                             scale: .blues, tempo: 140, timeSignature: .fourFour, bars: 12, difficulty: .professional,
                                             guitarType: .distortionElectric, tuning: .dropD, capo: 0, seed: 3)),
    ("jazz-bb-3-4-eb", GenerationRequest(genre: .jazz, mood: .romantic, style: .melodicRiff, key: MusicKey(tonic: 10, mode: .major),
                                         scale: .mixolydian, tempo: 180, timeSignature: TimeSignature(beats: 3, beatUnit: 4), bars: 32,
                                         difficulty: .advanced, guitarType: .cleanElectric, tuning: .eFlatStandard, capo: 0, seed: 4)),
    ("pop-c-chords", GenerationRequest(genre: .pop, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 0, mode: .major),
                                       scale: .major, tempo: 100, timeSignature: .fourFour, bars: 8, difficulty: .intermediate,
                                       guitarType: .cleanElectric, tuning: .standard, capo: 0,
                                       chordProgression: ChordProgression(symbols: ["C", "G", "Am7", "Fmaj7"], barsPerChord: 1), seed: 5)),
]

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
for (name, request) in cases {
    let result = try LocalMelodyGenerator().generate(request)
    let fixture: [String: Any] = [
        "request": try JSONSerialization.jsonObject(with: encoder.encode(AIContract.Request(request))),
        "song": try JSONSerialization.jsonObject(with: encoder.encode(AIContract.song(from: result.composition))),
    ]
    let data = try JSONSerialization.data(withJSONObject: fixture, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: outDir.appendingPathComponent("\(name).json"))
    print("wrote \(name).json (\(result.composition.notes.count) notes)")
}
