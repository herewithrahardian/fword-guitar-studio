import Foundation

/// Standard MIDI File (format 1) export: a conductor track (tempo, meter, key) and one guitar track.
/// Bends and slides are written as pitch-bend events (bend range set to 4 semitones via RPN 0),
/// vibrato as modulation (CC1). When the song has chords, a third track "Chords" holds them as a
/// soft pad (General MIDI program 90, warm pad) with each chord symbol as a text event.
public enum MIDIExporter {
    public static let ticksPerQuarter: UInt16 = 480
    /// Name of the chord track; the MIDI reader turns a track with this name back into chords.
    public static let chordTrackName = "Chords"
    static let bendRange = 4.0

    public static func export(_ c: Composition) -> Data {
        let scale = Int(ticksPerQuarter) / Ticks.perQuarter
        var conductor = TrackWriter()
        conductor.meta(0, type: 0x03, Array("F WORD – \(c.title)".utf8))
        let usPerQuarter = 60_000_000 / max(1, c.tempo)
        conductor.meta(0, type: 0x51, [UInt8((usPerQuarter >> 16) & 0xFF), UInt8((usPerQuarter >> 8) & 0xFF), UInt8(usPerQuarter & 0xFF)])
        let denomPower = UInt8(log2(Double(c.timeSignature.beatUnit)))
        conductor.meta(0, type: 0x58, [UInt8(c.timeSignature.beats), denomPower, 24, 8])
        conductor.meta(0, type: 0x59, [UInt8(bitPattern: Int8(max(-7, min(7, c.key.fifths)))), c.key.mode == .minor ? 1 : 0])
        for s in c.sections {
            conductor.meta(s.startBar * c.timeSignature.measureTicks * scale, type: 0x06, Array(s.kind.displayName.utf8))
        }
        conductor.meta(c.totalTicks * scale, type: 0x2F, [])

        var track = TrackWriter()
        let ch: UInt8 = 0
        track.meta(0, type: 0x03, Array(c.guitarType.displayName.utf8))
        track.event(0, [0xC0 | ch, c.guitarType.generalMIDIProgram])
        // RPN 0 (pitch bend sensitivity) = 4 semitones.
        track.event(0, [0xB0 | ch, 101, 0]); track.event(0, [0xB0 | ch, 100, 0])
        track.event(0, [0xB0 | ch, 6, UInt8(bendRange)]); track.event(0, [0xB0 | ch, 38, 0])
        track.event(0, [0xB0 | ch, 101, 127]); track.event(0, [0xB0 | ch, 100, 127])

        var events: [(Int, Int, [UInt8])] = [] // tick, order, bytes
        let notes = c.sortedNotes()
        for (i, n) in notes.enumerated() {
            let on = n.start * scale
            let off = n.end * scale
            if n.technique == .slide, i > 0 {
                // Start from the previous pitch and glide to the target.
                let diff = Double(notes[i - 1].pitch - n.pitch)
                let steps = 6
                let glide = max(1, min(n.duration * scale / 2, 120))
                for k in 0...steps {
                    let bend = diff * (1 - Double(k) / Double(steps))
                    events.append((on + glide * k / steps, 0, pitchBend(ch, semitones: bend)))
                }
            } else if n.technique == .bend, let amount = n.bendSemitones {
                let steps = 8
                let rise = max(1, min(n.duration * scale / 3, 240))
                for k in 0...steps {
                    events.append((on + rise * k / steps, 1, pitchBend(ch, semitones: amount * Double(k) / Double(steps))))
                }
            } else {
                events.append((on, 0, pitchBend(ch, semitones: 0)))
            }
            if n.technique == .vibrato {
                events.append((on + min(n.duration * scale / 4, 240), 1, [0xB0 | ch, 1, 70]))
                events.append((off, 0, [0xB0 | ch, 1, 0]))
            }
            let velocity = UInt8(max(1, min(127, n.technique == .palmMute ? n.velocity - 10 : n.velocity)))
            let length = n.technique == .palmMute ? max(scale, (off - on) * 2 / 3) : (off - on)
            events.append((on, 2, [0x90 | ch, UInt8(n.pitch), velocity]))
            events.append((on + length, -1, [0x80 | ch, UInt8(n.pitch), 0]))
        }
        events.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        for e in events { track.event(e.0, e.2) }
        track.event((notes.last?.end ?? 0) * scale, pitchBend(ch, semitones: 0))
        track.meta(max(c.totalTicks * scale, track.lastTick), type: 0x2F, [])

        var tracks = [conductor, track]
        if !c.chords.isEmpty {
            var pad = TrackWriter()
            let pch: UInt8 = 1
            pad.meta(0, type: 0x03, Array(chordTrackName.utf8))
            pad.event(0, [0xC0 | pch, 89])
            var cache = ChordInfo.Cache()
            var previous: [Int]?
            var padEvents: [(Int, Int, [UInt8])] = []
            var texts: [(Int, String)] = []
            for ch in c.chords.sorted(by: { $0.start < $1.start }) {
                guard let info = cache.info(ch.symbol) else { continue }
                let voicing = PadVoicer.voice(info, previous: previous)
                previous = voicing
                texts.append((ch.start * scale, info.symbol))
                for p in voicing {
                    padEvents.append((ch.start * scale, 1, [0x90 | pch, UInt8(p), 62]))
                    padEvents.append((ch.end * scale, 0, [0x80 | pch, UInt8(p), 0]))
                }
            }
            var all: [(tick: Int, order: Int, text: String?, bytes: [UInt8])] = texts.map { ($0.0, 2, $0.1, []) }
            all += padEvents.map { ($0.0, $0.1, nil, $0.2) }
            all.sort { $0.tick != $1.tick ? $0.tick < $1.tick : $0.order < $1.order }
            for e in all {
                if let t = e.text { pad.meta(e.tick, type: 0x01, Array(t.utf8)) } else { pad.event(e.tick, e.bytes) }
            }
            pad.meta(max(c.totalTicks * scale, pad.lastTick), type: 0x2F, [])
            tracks.append(pad)
        }

        var data = Data()
        data.append(contentsOf: Array("MThd".utf8))
        data.append(contentsOf: be32(6))
        data.append(contentsOf: be16(1))
        data.append(contentsOf: be16(UInt16(tracks.count)))
        data.append(contentsOf: be16(ticksPerQuarter))
        for t in tracks {
            data.append(contentsOf: Array("MTrk".utf8))
            data.append(contentsOf: be32(UInt32(t.bytes.count)))
            data.append(contentsOf: t.bytes)
        }
        return data
    }

    static func pitchBend(_ ch: UInt8, semitones: Double) -> [UInt8] {
        let v = Int((8192 + semitones / bendRange * 8191).rounded())
        let clamped = max(0, min(16383, v))
        return [0xE0 | ch, UInt8(clamped & 0x7F), UInt8((clamped >> 7) & 0x7F)]
    }

    struct TrackWriter {
        var bytes: [UInt8] = []
        var lastTick = 0
        mutating func delta(_ tick: Int) {
            let d = max(0, tick - lastTick)
            lastTick = max(lastTick, tick)
            bytes += vlq(d)
        }
        mutating func event(_ tick: Int, _ b: [UInt8]) { delta(tick); bytes += b }
        mutating func meta(_ tick: Int, type: UInt8, _ payload: [UInt8]) {
            delta(tick)
            bytes += [0xFF, type] + vlq(payload.count) + payload
        }
    }

    static func vlq(_ value: Int) -> [UInt8] {
        var v = max(0, value)
        var out: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            out.insert(UInt8((v & 0x7F) | 0x80), at: 0)
            v >>= 7
        }
        return out
    }

    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    static func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
}

/// Minimal Standard MIDI File reader, used by tests to verify exports.
public struct MIDIFileSummary: Sendable {
    public var format: Int
    public var trackCount: Int
    public var division: Int
    public var noteOns: [(tick: Int, pitch: Int, velocity: Int)]
    public var tempoMicroseconds: Int?
    public var programs: [Int]

    public init(data: Data) throws {
        let b = [UInt8](data)
        struct Bad: Error {}
        func u32(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        guard b.count >= 14, String(bytes: b[0..<4], encoding: .ascii) == "MThd" else { throw Bad() }
        format = u16(8); trackCount = u16(10); division = u16(12)
        noteOns = []; programs = []; tempoMicroseconds = nil
        var p = 14
        for _ in 0..<trackCount {
            guard p + 8 <= b.count, String(bytes: b[p..<(p + 4)], encoding: .ascii) == "MTrk" else { throw Bad() }
            let len = u32(p + 4)
            var i = p + 8
            let end = i + len
            guard end <= b.count else { throw Bad() }
            var tick = 0
            var running: UInt8 = 0
            func readVLQ() -> Int {
                var v = 0
                while i < end { let c = b[i]; i += 1; v = (v << 7) | Int(c & 0x7F); if c & 0x80 == 0 { break } }
                return v
            }
            while i < end {
                tick += readVLQ()
                var status = b[i]
                if status & 0x80 != 0 { i += 1; running = status } else { status = running }
                switch status {
                case 0xFF:
                    let type = b[i]; i += 1
                    let l = readVLQ()
                    if type == 0x51 && l == 3 { tempoMicroseconds = Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2]) }
                    i += l
                case 0xF0, 0xF7:
                    i += readVLQ()
                default:
                    let kind = status & 0xF0
                    if kind == 0xC0 || kind == 0xD0 {
                        if kind == 0xC0 { programs.append(Int(b[i])) }
                        i += 1
                    } else {
                        let d1 = Int(b[i]), d2 = Int(b[i + 1]); i += 2
                        if kind == 0x90 && d2 > 0 { noteOns.append((tick, d1, d2)) }
                    }
                }
            }
            p = end
        }
    }
}
