import Foundation

/// Reads Standard MIDI Files (format 0, 1 and 2). Each track/channel pair with notes becomes a
/// part; the drum channel (10) is left out. MIDI has no string/fret data, so positions are
/// worked out by the fretboard mapper; pitch bends and controllers are not read.
enum MIDIReader {
    static func read(_ data: Data) throws -> ParsedSheet {
        let b = [UInt8](data)
        var r = Reader(bytes: b)
        guard try r.tag() == "MThd" else { throw SheetImportError.unrecognizedFormat }
        let headerLen = Int(try r.u32())
        guard headerLen >= 6 else { throw SheetImportError.malformed("The MIDI header is damaged.") }
        _ = try r.u16() // format
        let trackCount = Int(try r.u16())
        let division = try r.u16()
        r.pos += headerLen - 6
        guard division & 0x8000 == 0 else {
            throw SheetImportError.unsupported("MIDI files timed in SMPTE frames are not supported; export with beats (PPQ) timing.")
        }
        let ppq = Int(division)
        guard ppq > 0 else { throw SheetImportError.malformed("The MIDI header is damaged.") }

        var sheet = ParsedSheet(format: .midi, parts: [])
        struct Key: Hashable { var track: Int; var channel: Int }
        struct Raw { var pitch: Int; var on: Int; var off: Int; var velocity: Int }
        var notes: [Key: [Raw]] = [:]
        var programs: [Key: Int] = [:]
        var trackNames: [Int: String] = [:]
        var order: [Key] = []
        var tempos: [(Int, Double)] = []
        var times: [(Int, TimeSignature)] = []
        var keys: [(Int, Int, KeyMode)] = []
        var marks: [(Int, String)] = []
        var texts: [Int: [(Int, String)]] = [:]
        var drumsSkipped = 0

        for t in 0..<trackCount {
            guard r.pos + 8 <= b.count else { break }
            let tag = try r.tag()
            let len = Int(try r.u32())
            let end = min(b.count, r.pos + len)
            guard tag == "MTrk" else { r.pos = end; continue }
            var tick = 0
            var status: UInt8 = 0
            var open: [Int: [(on: Int, velocity: Int)]] = [:] // channel*128+pitch
            while r.pos < end {
                tick += try r.varLen()
                guard r.pos < end else { break }
                var byte = b[r.pos]
                if byte & 0x80 != 0 { status = byte; r.pos += 1 } else if status == 0 {
                    throw SheetImportError.malformed("The MIDI track data is damaged.")
                }
                byte = status
                switch byte {
                case 0xFF:
                    let type = try r.u8()
                    let l = try r.varLen()
                    guard r.pos + l <= end else { throw SheetImportError.malformed("The MIDI track data is damaged.") }
                    let payload = Array(b[r.pos..<(r.pos + l)])
                    r.pos += l
                    switch type {
                    case 0x03: trackNames[t] = String(decoding: payload, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    case 0x06: marks.append((tick, String(decoding: payload, as: UTF8.self)))
                    case 0x01: texts[t, default: []].append((tick, String(decoding: payload, as: UTF8.self)))
                    case 0x51 where l == 3:
                        let us = Int(payload[0]) << 16 | Int(payload[1]) << 8 | Int(payload[2])
                        if us > 0 { tempos.append((tick, 60_000_000.0 / Double(us))) }
                    case 0x58 where l >= 2:
                        times.append((tick, TimeSignature(beats: Int(payload[0]), beatUnit: 1 << Int(payload[1]))))
                    case 0x59 where l == 2:
                        keys.append((tick, Int(Int8(bitPattern: payload[0])), payload[1] == 1 ? .minor : .major))
                    case 0x2F: r.pos = end
                    default: break
                    }
                    status = 0
                case 0xF0, 0xF7:
                    r.pos += try r.varLen()
                    status = 0
                default:
                    let kind = byte & 0xF0
                    let ch = Int(byte & 0x0F)
                    let d1 = Int(try r.u8())
                    let needsTwo = kind != 0xC0 && kind != 0xD0
                    let d2 = needsTwo ? Int(try r.u8()) : 0
                    let key = Key(track: t, channel: ch)
                    switch kind {
                    case 0x90 where d2 > 0:
                        if ch == 9 { drumsSkipped += 1; continue }
                        open[ch * 128 + d1, default: []].append((tick, d2))
                        if notes[key] == nil { order.append(key); notes[key] = [] }
                    case 0x80, 0x90:
                        if ch == 9 { continue }
                        if var stack = open[ch * 128 + d1], !stack.isEmpty {
                            let first = stack.removeFirst()
                            open[ch * 128 + d1] = stack
                            if tick > first.on { notes[key, default: []].append(Raw(pitch: d1, on: first.on, off: tick, velocity: first.velocity)) }
                        }
                    case 0xC0:
                        if programs[key] == nil { programs[key] = d1 }
                    default: break
                    }
                }
            }
            // Notes still sounding at the end of the track end there.
            for (k, stack) in open {
                for s in stack where tick > s.on {
                    notes[Key(track: t, channel: k / 128), default: []].append(Raw(pitch: k % 128, on: s.on, off: tick, velocity: s.velocity))
                }
            }
            r.pos = end
        }

        // An F WORD chord track (named "Chords", one text event per chord symbol) becomes the
        // chord track again instead of a part.
        var chordTicks: [(Int, String)] = []
        for (t, name) in trackNames where name == MIDIExporter.chordTrackName {
            let symbols = (texts[t] ?? []).compactMap { e in ChordInfo(symbol: e.1).map { (e.0, $0.symbol) } }
            guard !symbols.isEmpty else { continue }
            chordTicks += symbols
            for k in order where k.track == t { notes[k] = nil }
            order.removeAll { $0.track == t }
        }

        // Ticks: file PPQ → 48 per quarter. Notation-exported files land exactly on the grid;
        // played-in files are quantized to the coarsest grid that keeps them close.
        let all = notes.values.flatMap { $0 }
        func scaled(_ t: Int) -> Double { Double(t) * Double(Ticks.perQuarter) / Double(ppq) }
        var grid = CompositionValidator.gridTicks
        let exact = all.allSatisfy { n in
            let a = scaled(n.on), b = scaled(n.off)
            return a == a.rounded() && b == b.rounded() && Int(a) % 2 == 0 && Int(b) % 2 == 0
        }
        if !exact && !all.isEmpty {
            func error(_ g: Int) -> Double {
                all.reduce(0) { acc, n in
                    let a = scaled(n.on)
                    return acc + abs(a - (a / Double(g)).rounded() * Double(g))
                } / Double(all.count)
            }
            grid = [Ticks.sixteenth, Ticks.eighthTriplet / 2, Ticks.thirtySecond].first { error($0) <= 1.5 } ?? Ticks.thirtySecond
            sheet.quantizedGrid = grid
        }
        func q(_ t: Int) -> Int { Int((scaled(t) / Double(grid)).rounded()) * grid }

        for key in order {
            guard let raw = notes[key], !raw.isEmpty else { continue }
            var p = SheetPartData(id: "T\(key.track + 1)C\(key.channel + 1)",
                                  name: partName(track: trackNames[key.track], channel: key.channel, program: programs[key]),
                                  program: programs[key])
            for n in raw.sorted(by: { ($0.on, -$0.pitch) < ($1.on, -$1.pitch) }) {
                let s = q(n.on)
                let e = max(s + grid, q(n.off))
                p.events.append(SheetEvent(pitch: n.pitch, start: s, duration: e - s, velocity: n.velocity, staff: 1, voice: "1"))
            }
            sheet.parts.append(p)
        }
        if drumsSkipped > 0 && sheet.parts.isEmpty {
            throw SheetImportError.unsupported("This MIDI file only has drums (channel 10).")
        }

        let toTicks: (Int) -> Int = { Int(scaled($0).rounded()) }
        sheet.tempos = tempos.sorted { $0.0 < $1.0 }.map { (toTicks($0.0), $0.1) }
        let sortedTimes = times.sorted { $0.0 < $1.0 }
        if let first = sortedTimes.first, first.1.isValid { sheet.time = first.1 }
        sheet.timeChanges = max(0, Set(sortedTimes.map { "\($0.1.beats)/\($0.1.beatUnit)" }).count - 1)
        let sortedKeys = keys.sorted { $0.0 < $1.0 }
        if let k = sortedKeys.first { sheet.keyFifths = max(-7, min(7, k.1)); sheet.keyMode = k.2 }
        sheet.keyChanges = max(0, Set(sortedKeys.map(\.1)).count - 1)
        sheet.rehearsalMarks = marks.map { (toTicks($0.0), $0.1) }
        sheet.chords = chordTicks.map { (toTicks($0.0) / CompositionValidator.gridTicks * CompositionValidator.gridTicks, $0.1) }
        sheet.title = trackNames[0].flatMap { name in
            // In format 1 files the first track is the conductor track and its name is the song title.
            notes.keys.contains { $0.track == 0 } ? nil : name.replacingOccurrences(of: "F WORD – ", with: "")
        }.nonEmpty
        return sheet
    }

    static let gmGuitarNames = ["Nylon Guitar", "Steel Guitar", "Jazz Guitar", "Clean Guitar", "Muted Guitar",
                                "Overdrive Guitar", "Distortion Guitar", "Guitar Harmonics"]

    private static func partName(track: String?, channel: Int, program: Int?) -> String {
        var parts: [String] = []
        if let t = track, !t.isEmpty { parts.append(t) }
        if let p = program, (24...31).contains(p), !(track ?? "").lowercased().contains("guitar") { parts.append(gmGuitarNames[p - 24]) }
        parts.append("channel \(channel + 1)")
        return parts.joined(separator: " · ")
    }

    private struct Reader {
        let bytes: [UInt8]
        var pos = 0
        mutating func u8() throws -> UInt8 {
            guard pos < bytes.count else { throw SheetImportError.malformed("The MIDI file is truncated.") }
            defer { pos += 1 }
            return bytes[pos]
        }
        mutating func u16() throws -> UInt16 { UInt16(try u8()) << 8 | UInt16(try u8()) }
        mutating func u32() throws -> UInt32 { UInt32(try u16()) << 16 | UInt32(try u16()) }
        mutating func tag() throws -> String { String(decoding: [try u8(), try u8(), try u8(), try u8()], as: UTF8.self) }
        mutating func varLen() throws -> Int {
            var v = 0
            for _ in 0..<4 {
                let c = try u8()
                v = (v << 7) | Int(c & 0x7F)
                if c & 0x80 == 0 { return v }
            }
            throw SheetImportError.malformed("The MIDI file has a damaged length value.")
        }
    }
}
