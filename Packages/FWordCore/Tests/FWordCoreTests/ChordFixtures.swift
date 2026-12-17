@testable import FWordCore
import Foundation

// Hand-written chord cases. The Android tests read the same lines from this file (between the
// BEGIN and END lines), so both apps must agree on every case.
//
//   shape <tuning> <capo> <frets low→high> | <first name> | <other names that must be in the top 3>
//   parse <typed> | <symbol> = <tone names> ; <symbol> = <tone names> …   (every reading, in order)
//   on <typed> | <the "on" name of the first reading>
//   note <typed> | <text that one of the readings' notes contains>
//   voicing <typed> | <tuning> <capo> | <a shape that must be offered for the first reading>
//   first <typed> | <the best shape in standard tuning, offered first>
//   error <typed> | <text the message contains (optional)>
//   digest <hash of ChordParity.text(): change it only when a change to the chord rules is meant>
enum ChordFixtures {
    static let text = """
    // BEGIN-FIXTURE
    shape standard 0 x32010 | C |
    shape standard 0 032010 | C/E |
    shape standard 0 332010 | C/G |
    shape standard 0 x32033 | Cadd9 |
    shape standard 0 x00000 | A9sus4 |
    shape standard 0 x02000 | A7sus2 |
    shape standard 0 x02210 | Am |
    shape standard 0 022000 | Em |
    shape standard 0 020000 | Em7 |
    shape standard 0 022100 | E |
    shape standard 0 320003 | G |
    shape standard 0 x20003 | G/B |
    shape standard 0 2x0003 | G/F# | Gmaj7/F#
    shape standard 0 3x2210 | Am/G | Am7/G
    shape standard 0 200232 | D/F# |
    shape standard 0 xx0232 | D |
    shape standard 0 xx0233 | Dsus4 |
    shape standard 0 xx0230 | Dsus2 |
    shape standard 0 x02200 | Asus2 |
    shape standard 0 x02020 | A7 |
    shape standard 0 x32310 | C7 |
    shape standard 0 x21202 | B7 |
    shape standard 0 320001 | G7 |
    shape standard 0 020100 | E7 |
    shape standard 0 x02010 | Am7 | C6/A
    shape standard 0 xx0212 | D7 |
    shape standard 0 xx0222 | Dmaj7 |
    shape standard 0 x32000 | Cmaj7 |
    shape standard 0 xx3210 | Fmaj7 |
    shape standard 0 xx0231 | Dm |
    shape standard 0 x24432 | Bm |
    shape standard 0 133211 | F |
    shape standard 0 x35543 | Cm |
    shape standard 0 x3211x | Caug |
    shape standard 0 x33011 | Csus4 |
    shape standard 0 022xxx | E5 |
    shape standard 0 076780 | E7#9 |
    shape standard 0 x2323x | Bm7b5 |
    shape standard 0 022032 | Em9 |
    shape standard 0 x3233x | C9 |
    shape standard 0 020102 | E9 |
    shape standard 0 x20202 | Bm7 |
    shape standard 0 320000 | G6 |
    shape standard 0 x21220 | B11 |
    shape standard 0 x01212 | Adim7 |
    shape standard 0 x31213 | Cm6 |
    shape standard 0 xx0201 | Dm6 |
    shape standard 0 xx0211 | Dm7 |
    shape standard 0 x-x-10-12-12-12 | Cmaj7 |
    shape standard 2 x02210 | Bm |
    shape standard 3 x32010 | Eb |
    shape dropD 0 000232 | D |
    shape dropD 0 000xxx | D5 |
    shape dropD 0 555xxx | G5 |
    shape dStandard 0 x32010 | Bb |
    parse Asus9 | A9sus4 = A D E G B ; Asus2 = A B E
    parse B11add9 | B11 = B D# F# A C# E ; Badd9add11 = B D# F# C# E
    parse G on B | G/B = G B D
    parse G/B | G/B = G B D
    parse Gon B | G/B = G B D
    parse g/b | G/B = G B D
    parse C | C = C E G
    parse Cmaj7 | Cmaj7 = C E G B
    parse CM7 | Cmaj7 = C E G B
    parse CΔ7 | Cmaj7 = C E G B
    parse CΔ | Cmaj7 = C E G B
    parse C^7 | Cmaj7 = C E G B
    parse Cma7 | Cmaj7 = C E G B
    parse Cmaj9 | Cmaj9 = C E G B D
    parse Cm | Cm = C Eb G
    parse Cmin | Cm = C Eb G
    parse C- | Cm = C Eb G
    parse Cmi7 | Cm7 = C Eb G Bb
    parse Cm7 | Cm7 = C Eb G Bb
    parse C-7 | Cm7 = C Eb G Bb
    parse F#m7b5 | F#m7b5 = F# A C E
    parse F#ø | F#m7b5 = F# A C E
    parse F#ø7 | F#m7b5 = F# A C E
    parse F#m7(b5) | F#m7b5 = F# A C E
    parse Bdim | Bdim = B D F
    parse B° | Bdim = B D F
    parse Bdim7 | Bdim7 = B D F Ab
    parse B°7 | Bdim7 = B D F Ab
    parse Caug | Caug = C E G#
    parse C+ | Caug = C E G#
    parse C#5 | C#5 = C# G#
    parse Csus | Csus4 = C F G
    parse Csus4 | Csus4 = C F G
    parse Csus2 | Csus2 = C D G
    parse Cadd9 | Cadd9 = C E G D
    parse Cadd2 | Cadd9 = C E G D
    parse C2 | Cadd9 = C E G D
    parse C6/9 | C6/9 = C E G A D
    parse C69 | C6/9 = C E G A D
    parse C6 | C6 = C E G A
    parse Cm6 | Cm6 = C Eb G A
    parse A7sus4 | A7sus4 = A D E G
    parse A7sus | A7sus4 = A D E G
    parse A9sus4 | A9sus4 = A D E G B
    parse A9sus | A9sus4 = A D E G B
    parse E7#9 | E7#9 = E G# B D G
    parse E7(#9) | E7#9 = E G# B D G
    parse G13 | G13 = G B D F A E
    parse Bb | Bb = Bb D F
    parse Bbm7 | Bbm7 = Bb Db F Ab
    parse Ebmaj7 | Ebmaj7 = Eb G Bb D
    parse Db/F | Db/F = Db F Ab
    parse D/F# | D/F# = D F# A
    parse D on F# | D/F# = D F# A
    parse C/D | C/D = C E G
    parse Am/G | Am/G = A C E
    parse Asus9/B | A9sus4/B = A D E G B ; Asus2/B = A B E
    parse Cmmaj7 | Cm(maj7) = C Eb G B
    parse CmM7 | Cm(maj7) = C Eb G B
    parse Cm(maj7) | Cm(maj7) = C Eb G B
    parse C7b9 | C7b9 = C E G Bb Db
    parse C7#11 | C7#11 = C E G Bb F#
    parse Cmaj7#11 | Cmaj7#11 = C E G B F#
    parse C11 | C11 = C E G Bb D F
    parse Cm11 | Cm11 = C Eb G Bb D F
    parse C7#5 | C7#5 = C E G# Bb
    parse C7(omit3) | C7(no3) = C G Bb
    parse C7no5 | C7(no5) = C E Bb
    parse Cmaj7no3 | Cmaj7(no3) = C G B
    parse Caug7 | C7#5 = C E G# Bb
    parse C+7 | C7#5 = C E G# Bb
    parse Csus7 | C7sus4 = C F G Bb
    parse C5 | C5 = C G
    parse Csus2sus4 | Csus4add9 = C F G D
    parse Cadd11 | Cadd11 = C E G F
    parse C7add13 | C7add13 = C E G Bb A
    parse Cmadd9 | Cmadd9 = C Eb G D
    parse C(no3) | C5 = C G
    parse C9b5 | C9b5 = C E Gb Bb D
    parse A♭maj7 | Abmaj7 = Ab C Eb G
    parse F♯m | F#m = F# A C#
    on G on B | G on B
    on G/B | G on B
    on Asus9/B | A9sus4 on B
    on D/F# | D on F#
    note Asus9 | a 9 chord
    note Asus9 | sus2
    note B11add9 | already contains the 9th (C#)
    note B11add9 | Badd9add11
    voicing G/B | standard 0 | x20003
    voicing G on B | standard 0 | x20003
    voicing C | standard 0 | x32010
    voicing G | standard 0 | 320003
    voicing Am | standard 0 | x02210
    voicing Em | standard 0 | 022000
    voicing D | standard 0 | xx0232
    voicing E | standard 0 | 022100
    voicing A | standard 0 | x02220
    voicing F | standard 0 | 133211
    voicing Bm | standard 0 | x24432
    voicing D/F# | standard 0 | 200232
    voicing Asus9 | standard 0 | x00000
    voicing Asus2 | standard 0 | x02200
    voicing Cadd9 | standard 0 | x32033
    voicing B11add9 | standard 0 | x21220
    voicing Dsus4 | standard 0 | xx0233
    voicing E7#9 | standard 0 | 076780
    voicing C | standard 3 | x02220
    voicing D | dropD 0 | 000232
    first C | x32010
    first G | 320003
    first Am | x02210
    first Em | 022000
    first D | xx0232
    first E | 022100
    first A | x02220
    first Dm | xx0231
    first A7 | x02020
    first E7 | 020100
    first D7 | xx0212
    first G7 | 320001
    first B7 | x21202
    first Am7 | x02010
    first Em7 | 020000
    first Dmaj7 | xx0222
    first Cmaj7 | x32000
    first Asus2 | x02200
    first Asus4 | x00230
    first Dsus4 | xx0233
    first Dsus2 | xx0230
    first Cadd9 | x32030
    first F | 133211
    first Bm | x24432
    first F#m | 244222
    first G/B | x20003
    first D/F# | 200232
    first C/E | 032010
    first Asus9 | x00000
    first B11add9 | x21220
    first E7#9 | 020103
    digest 789d5972975807e3
    error H
    error 7
    error Cfoo
    error C/H | bass note
    error C/D7 | Chords over chords
    error Cmaj7/H | bass note
    error C7alt | C7b9#5
    error Cm7x | “x”
    error Cadd8
    // END-FIXTURE
    """

    struct Line {
        let kind: String
        let fields: [String]
    }

    /// The case lines: the word before the first space, then the fields split at " | ".
    static var lines: [Line] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
            .map { line in
                let kind = String(line.prefix { $0 != " " })
                let rest = String(line.dropFirst(kind.count + 1))
                return Line(kind: kind, fields: rest.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) })
            }
    }
}

/// A long, fixed walk through the chord engine (readings, shapes and names). Both apps hash this
/// text and must get the hash written in the fixture's "digest" line.
enum ChordParity {
    static let suffixes = ["", "m", "5", "7", "m7", "maj7", "sus4", "sus2", "add9", "6", "dim", "aug", "m6", "madd9", "9", "7sus4",
                           "m7b5", "dim7", "m9", "maj9", "add11", "sus4add9", "m(maj7)", "6/9", "9sus4", "7sus2", "madd11", "7b9", "7#9",
                           "7#5", "7b5", "11", "m11", "13", "maj7#11", "7#11", "maj13", "m13", "sus9", "11add9", "/E", "m/G", "7/Bb"]
    static let roots = ["C", "C#", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    static func text() throws -> String {
        var out: [String] = []
        for root in roots {
            for suffix in suffixes {
                for r in try Chords.parse(root + suffix) {
                    let shapes = Chords.voicings(for: r).prefix(4)
                    let names = shapes.first.map { Chords.name(frets: $0.frets, limit: 3).map(\.symbol).joined(separator: ",") } ?? ""
                    out.append("\(root + suffix)|\(r.symbol)|\(r.onName ?? "")|\(r.toneNames.joined(separator: " "))|\(r.quality)|\(shapes.map { "\($0.shape):\($0.score)" }.joined(separator: " "))|\(names)")
                }
            }
        }
        return out.joined(separator: "\n")
    }

    /// 64-bit FNV-1a of the UTF-8 text, as 16 hex digits.
    static func digest(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in text.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(format: "%016llx", h)
    }
}
