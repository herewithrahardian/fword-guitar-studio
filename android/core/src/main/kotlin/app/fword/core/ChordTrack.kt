// Port of FWordCore Theory/ChordTrack.swift: the song's chord track, chord pads and pad voicing.
package app.fword.core

import kotlinx.serialization.Serializable
import kotlin.math.abs

/**
 * A chord symbol on the song's chord track: what the band plays under the guitar line from
 * `start` for `duration` ticks. The melody stays a single guitar line; chords are shown above
 * the staff, can sound as a soft keyboard pad in playback and are exported to MusicXML and MIDI.
 */
@Serializable
data class ChordEvent(val id: String = newID(), val start: Int, val duration: Int, val symbol: String) {
    val end: Int get() = start + duration
}

/**
 * Chords chosen on the chord pad: each symbol lasts `barsPerChord` bars and the progression
 * repeats to the end of the song.
 */
@Serializable
data class ChordProgression(val symbols: List<String>, val barsPerChord: Int = 1) {
    companion object {
        val lengthRange = 1..16
        val barsPerChordRange = 1..4

        /**
         * The progression a chord track was laid out from, for editing it again: the fewest chords
         * (at most 16, each 1–4 whole bars) that [ChordPad.layout] turns back into exactly these
         * chords. Otherwise one chord per bar when the song has at most 16 bars, each with a chord
         * on its first beat and no chord inside a bar; else null.
         */
        fun reading(chords: List<ChordEvent>, bars: Int, ts: TimeSignature): ChordProgression? {
            val mt = ts.measureTicks
            if (bars <= 0 || chords.isEmpty() || !chords.all { it.start % mt == 0 && it.duration % mt == 0 }) return null
            val perBar = ChordPad.symbolsPerBar(chords, bars, ts)
            if (perBar.size != bars) return null
            val target = chords.map { Triple(it.symbol, it.start, it.duration) }
            for (count in lengthRange) {
                for (span in barsPerChordRange.reversed()) {
                    if (count * span > bars) continue
                    val symbols = (0 until count).map { perBar[it * span] }
                    val laid = ChordPad.layout(symbols, span, bars, ts)
                    if (laid.map { Triple(it.symbol, it.start, it.duration) } == target) return ChordProgression(symbols, span)
                }
            }
            return if (bars in lengthRange) ChordProgression(perBar, 1) else null
        }
    }

    /** The progression moved to another key (each chord keeps its Roman numeral), spelled for the new key. */
    fun transposed(from: MusicKey, to: MusicKey): ChordProgression =
        copy(symbols = symbols.map { ChordInfo.of(it)?.transposed(from, to) ?: it })
}

/** What the app needs to know about a chord symbol: its root, bass and tones (spelled). */
data class ChordInfo(
    /** The symbol as the chord reader writes it (e.g. "Am7", "Cadd9/E"). */
    val symbol: String,
    val root: Int,
    val rootName: String,
    val bass: Int?,
    val bassName: String?,
    /** The symbol without its root and bass, e.g. "m7" for "Am7/G". */
    val suffix: String,
    /** Pitch classes of the chord tones, root first, in the order of `toneNames`. */
    val tones: List<Int>,
    val toneNames: List<String>,
    /** Tones a keyboard player may leave out (usually the 5th of an extended chord). */
    val optional: Set<Int>,
) {
    val pitchClasses: Set<Int> get() = tones.toSet() + listOfNotNull(bass)

    companion object {
        /** Reads a chord symbol; null when it is not one. */
        fun of(symbol: String): ChordInfo? {
            val r = try { Chords.parse(symbol).firstOrNull() } catch (e: Exception) { null } ?: return null
            return from(r)
        }

        fun from(r: ChordReading): ChordInfo {
            var s = r.symbol
            if (s.startsWith(r.rootName)) s = s.drop(r.rootName.length)
            val b = r.bassName
            if (b != null && s.endsWith("/$b")) s = s.dropLast(b.length + 1)
            return ChordInfo(r.symbol, r.root, r.rootName, r.bass, r.bassName, s,
                r.tones.map { mod12(r.root + it.pitchClass) }, r.toneNames, r.optional.map { mod12(r.root + it.pitchClass) }.toSet())
        }
    }

    /** The same chord moved by `semitones`, with root and bass spelled for `key`. */
    fun transposed(semitones: Int, key: MusicKey): String {
        val newRoot = ChordSpelling.rootName(mod12(root + semitones), key)
        val newBass = bass?.let { ChordSpelling.rootName(mod12(it + semitones), key) }
        return newRoot + suffix + (newBass?.let { "/$it" } ?: "")
    }

    /**
     * The same chord in another key: moved by the distance between the tonics (the nearer
     * direction) and spelled with the letter of the same scale degree, so F#dim in A dorian
     * becomes G#dim in B (not Abdim) and Bb in C becomes C in D.
     */
    fun transposed(from: MusicKey, to: MusicKey): String {
        var shift = mod12(to.tonic - from.tonic)
        if (shift > 6) shift -= 12
        val oldTonic = ChordSpelling.letter(ChordSpelling.rootName(from.tonic, from)) ?: return transposed(shift, to)
        fun spell(pc: Int, name: String): String {
            val l = ChordSpelling.letter(name) ?: return ChordSpelling.rootName(mod12(pc + shift), to)
            return ChordSpelling.degreeName(pc + shift, l - oldTonic, to)
        }
        var result = spell(root, rootName) + suffix
        if (bass != null && bassName != null) result += "/" + spell(bass, bassName)
        return result
    }

    /** Reads symbols once and remembers them (chord tracks repeat the same few chords). */
    class Cache {
        private val known = HashMap<String, ChordInfo?>()
        fun info(symbol: String): ChordInfo? = if (known.containsKey(symbol)) known[symbol] else of(symbol).also { known[symbol] = it }
    }
}

object ChordSpelling {
    private val flatNames = listOf("C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B")

    /**
     * Spells a chord root for a key: notes of the key as the key signature writes them, the
     * raised seventh of a minor key with a sharp (E major's G# in A minor) and other chromatic
     * roots with flats (Bb, Eb, Ab in C major: the chords borrowed from the parallel minor).
     */
    fun rootName(pitchClass: Int, key: MusicKey): String {
        val pc = mod12(pitchClass)
        val natural = Scale(key.tonic, if (key.mode == KeyMode.MAJOR) ScaleType.MAJOR else ScaleType.MINOR)
        if (pc in natural.pitchClasses) return name(PitchSpeller.spell(60 + pc, key.fifths))
        if (key.mode == KeyMode.MINOR && pc == mod12(key.tonic + 11)) {
            val seventh = PitchSpeller.spell(60 + key.tonic + 10, key.fifths)
            return name(seventh.copy(alter = seventh.alter + 1))
        }
        return flatNames[pc]
    }

    /**
     * Spells the root of a chord on a scale degree (0 = tonic) with that degree's letter, so a
     * mode's own notes keep their names (F#, not Gb, as the 6th of A dorian). Falls back to
     * [rootName] if that would need more than two accidentals.
     */
    fun degreeName(pc: Int, degree: Int, key: MusicKey): String {
        val tonicLetter = letter(rootName(key.tonic, key)) ?: return rootName(pc, key)
        val l = Math.floorMod(tonicLetter + degree, 7)
        val natural = intArrayOf(0, 2, 4, 5, 7, 9, 11)[l]
        val alter = ChordScale.delta(natural, mod12(pc))
        if (abs(alter) > 2) return rootName(pc, key)
        return "CDEFGAB"[l].toString() + (if (alter > 0) "#".repeat(alter) else "b".repeat(-alter))
    }

    internal fun name(s: PitchSpeller.Spelled): String = s.stepLetter + (if (s.alter > 0) "#".repeat(s.alter) else "b".repeat(-s.alter))

    /** The letter (0 = C ... 6 = B) of a spelled note name such as "Eb". */
    internal fun letter(name: String): Int? = name.firstOrNull()?.uppercaseChar()?.let { "CDEFGAB".indexOf(it) }?.takeIf { it >= 0 }
}

/**
 * The scale a melody uses over a chord: the key's scale with each chord tone that is not in
 * it taking the place of the scale note with the same letter (over Eb in C major, E becomes Eb).
 */
class ChordScale(chord: ChordInfo, key: MusicKey, scale: ScaleType) {
    /** Scale note pitch class -> the chord's version of it. */
    val alterations: Map<Int, Int>
    val chordTones: Set<Int> = chord.pitchClasses
    val pitchClasses: Set<Int>

    init {
        val base = Scale(key.tonic, scale).pitchClasses
        val alter = HashMap<Int, Int>()
        for ((pc, name) in chord.tones.zip(chord.toneNames)) {
            if (pc in base) continue
            val l = ChordSpelling.letter(name) ?: continue
            val same = base.filter { s -> s !in chord.pitchClasses && PitchSpeller.spell(60 + s, key.fifths).step == l }
            val s = same.minByOrNull { abs(delta(it, pc)) }
            if (s != null && abs(delta(s, pc)) <= 2) alter[s] = pc
        }
        alterations = alter
        pitchClasses = (base - alter.keys) + alter.values + chord.pitchClasses
    }

    /** The pitch moved onto the chord's version of its scale note (unchanged otherwise). */
    fun fit(pitch: Int): Int {
        val to = alterations[mod12(pitch)] ?: return pitch
        return pitch + delta(mod12(pitch), to)
    }

    companion object {
        /** Signed distance from one pitch class to another, -6..5. */
        fun delta(from: Int, to: Int): Int {
            var d = mod12(to - from)
            if (d > 5) d -= 12
            return d
        }
    }
}

/**
 * Chords for the chord pad: the chords of the key (with Roman numerals) plus common borrowed
 * ones, progression presets, and laying a progression over the bars of a song.
 */
object ChordPad {
    data class PadChord(val roman: String, val symbol: String) { val id: String get() = "$roman|$symbol" }
    data class Preset(val name: String, val romans: List<String>)

    private val majorSemis = intArrayOf(0, 2, 4, 5, 7, 9, 11)
    private val numerals = listOf("I", "II", "III", "IV", "V", "VI", "VII")

    /** Semitones above the tonic of each degree (for pentatonic and blues: the major or natural minor scale). */
    private fun degreeSemis(key: MusicKey, scale: ScaleType): List<Int> =
        if (scale.intervals.size == 7) scale.intervals else if (key.mode == KeyMode.MAJOR) ScaleType.MAJOR.intervals else ScaleType.MINOR.intervals

    /** The seven chords of the key, built in thirds on each degree. In natural minor the fifth degree is major (V). */
    fun diatonic(key: MusicKey, scale: ScaleType, sevenths: Boolean = false): List<PadChord> {
        val d = degreeSemis(key, scale)
        val raised = key.mode == KeyMode.MINOR && scale == ScaleType.MINOR
        return (0 until 7).map { deg ->
            val tones = listOf(d[deg], d[(deg + 2) % 7], d[(deg + 4) % 7], d[(deg + 6) % 7]).map { mod12(it - d[deg]) }.toMutableList()
            if (raised && deg == 4) { tones[1] = 4; tones[3] = 10 }
            val quality = qualitySuffix(tones[1], tones[2], if (sevenths) tones[3] else null)
            PadChord(roman(d[deg], deg, quality), ChordSpelling.degreeName(key.tonic + d[deg], deg, key) + quality)
        }
    }

    /** Common chords from outside the key that sound natural in it. */
    fun borrowed(key: MusicKey, scale: ScaleType): List<PadChord> {
        val romans = when {
            scale == ScaleType.BLUES -> listOf("I7", "IV7", "V7", "i7", "iv7")
            key.mode == KeyMode.MAJOR -> listOf("V7", "II7", "III7", "bVII", "iv", "bVI")
            else -> listOf("V7", "v", "IV", "bII", "i7", "iv7")
        }
        return romans.mapNotNull { r -> resolve(r, key)?.let { PadChord(r, it) } }
    }

    fun presets(mode: KeyMode): List<Preset> = when (mode) {
        KeyMode.MAJOR -> listOf(
            Preset("Pop I–V–vi–IV", listOf("I", "V", "vi", "IV")),
            Preset("Ballad I–vi–IV–V", listOf("I", "vi", "IV", "V")),
            Preset("Sad pop vi–IV–I–V", listOf("vi", "IV", "I", "V")),
            Preset("Jazz ii–V–I", listOf("ii7", "V7", "Imaj7", "Imaj7")),
            Preset("Neo-soul IVmaj7–iii7–vi7", listOf("IVmaj7", "iii7", "vi7", "Imaj7")),
            Preset("Rock I–bVII–IV", listOf("I", "bVII", "IV", "I")),
            Preset("12-bar blues", listOf("I7", "IV7", "I7", "I7", "IV7", "IV7", "I7", "I7", "V7", "IV7", "I7", "V7")),
        )
        KeyMode.MINOR -> listOf(
            Preset("Epic i–bVI–bIII–bVII", listOf("i", "bVI", "bIII", "bVII")),
            Preset("Minor i–iv–V–i", listOf("i", "iv", "V", "i")),
            Preset("Andalusian i–bVII–bVI–V", listOf("i", "bVII", "bVI", "V")),
            Preset("Dark i–bVI–iv–V", listOf("i", "bVI", "iv", "V")),
            Preset("Minor ii–V i", listOf("iiø7", "V7", "i7", "i7")),
            Preset("Minor blues", listOf("i7", "iv7", "i7", "i7", "iv7", "iv7", "i7", "i7", "bVI7", "V7", "i7", "V7")),
        )
    }

    /**
     * The symbol for a Roman numeral in a key, e.g. "bVII" in C major -> "Bb", "ii7" -> "Dm7".
     * Upper case is major, lower case minor; ° diminished, ø7 half-diminished, + augmented;
     * "7" after upper case is a dominant 7th, after lower case a minor 7th; "maj7" a major 7th.
     */
    fun resolve(roman: String, key: MusicKey): String? {
        var s = roman
        var accidental = 0
        while (s.isNotEmpty() && (s[0] == 'b' || s[0] == '#')) { accidental += if (s[0] == 'b') -1 else 1; s = s.drop(1) }
        val letters = s.takeWhile { it in "IViv" }
        if (letters.isEmpty()) return null
        val degree = numerals.indexOf(letters.uppercase()).takeIf { it >= 0 } ?: return null
        val isMinor = letters[0].isLowerCase()
        val suffix = when (val rest = s.drop(letters.length)) {
            "" -> if (isMinor) "m" else ""
            "°", "o" -> "dim"
            "°7", "o7" -> "dim7"
            "ø7", "ø" -> "m7b5"
            "+" -> "aug"
            "7" -> if (isMinor) "m7" else "7"
            "maj7" -> if (isMinor) "m(maj7)" else "maj7"
            else -> (if (isMinor) "m" else "") + rest
        }
        val pc = mod12(key.tonic + majorSemis[degree] + accidental)
        val symbol = ChordSpelling.degreeName(pc, degree, key) + suffix
        return if (ChordInfo.of(symbol) == null) null else symbol
    }

    /**
     * The Roman numeral of any chord symbol in a key, e.g. "Am" in C major -> "vi", "Bb" -> "bVII".
     * The degree comes from the letter the symbol is spelled with; the slash bass is left out.
     */
    fun romanOf(symbol: String, key: MusicKey): String? {
        val info = ChordInfo.of(symbol) ?: return null
        val rootLetter = ChordSpelling.letter(info.rootName) ?: return null
        val tonicLetter = ChordSpelling.letter(ChordSpelling.rootName(key.tonic, key)) ?: return null
        val degree = Math.floorMod(rootLetter - tonicLetter, 7)
        val semis = mod12(info.root - key.tonic)
        val known = listOf("", "m", "dim", "aug", "maj7", "7", "m7", "m(maj7)", "m7b5", "dim7")
        if (info.suffix in known) return roman(semis, degree, info.suffix)
        val minor = info.suffix.startsWith("m") && !info.suffix.startsWith("maj")
        return roman(semis, degree, if (minor) "m" else "") + (if (minor) info.suffix.drop(1) else info.suffix)
    }

    /** The symbol of each bar of a chord track (the chord sounding at the start of the bar). */
    fun symbolsPerBar(chords: List<ChordEvent>, bars: Int, ts: TimeSignature): List<String> {
        val mt = ts.measureTicks
        return (0 until maxOf(0, bars)).mapNotNull { bar -> chords.lastOrNull { it.start <= bar * mt && bar * mt < it.end }?.symbol }
    }

    internal fun qualitySuffix(third: Int, fifth: Int, seventh: Int?): String = when {
        third == 4 && fifth == 7 && seventh == null -> ""
        third == 3 && fifth == 7 && seventh == null -> "m"
        third == 3 && fifth == 6 && seventh == null -> "dim"
        third == 4 && fifth == 8 && seventh == null -> "aug"
        third == 4 && fifth == 7 && seventh == 11 -> "maj7"
        third == 4 && fifth == 7 && seventh == 10 -> "7"
        third == 3 && fifth == 7 && seventh == 10 -> "m7"
        third == 3 && fifth == 7 && seventh == 11 -> "m(maj7)"
        third == 3 && fifth == 6 && seventh == 10 -> "m7b5"
        third == 3 && fifth == 6 && seventh == 9 -> "dim7"
        third == 4 && fifth == 8 && seventh == 11 -> "maj7#5"
        third == 4 && fifth == 8 && seventh == 10 -> "7#5"
        else -> if (third == 3) "m" else ""
    }

    private fun roman(semis: Int, degree: Int, quality: String): String {
        val diff = ChordScale.delta(majorSemis[degree], semis)
        val acc = if (diff < 0) "b".repeat(-diff) else "#".repeat(diff)
        val minor = (quality.startsWith("m") && !quality.startsWith("maj")) || quality.startsWith("dim")
        val numeral = if (minor) numerals[degree].lowercase() else numerals[degree]
        val tail = when (quality) {
            "dim" -> "°"
            "aug" -> "+"
            "m", "" -> ""
            "m7" -> "7"
            "m7b5" -> "ø7"
            "dim7" -> "°7"
            "m(maj7)" -> "maj7"
            else -> quality
        }
        return acc + numeral + tail
    }

    /** Lays a progression over a song: each symbol lasts `barsPerChord` bars and repeats to the end; repeated neighbours merge. */
    fun layout(symbols: List<String>, barsPerChord: Int, bars: Int, ts: TimeSignature): List<ChordEvent> {
        if (symbols.isEmpty() || bars <= 0) return emptyList()
        val span = maxOf(1, barsPerChord)
        return mergeBars((0 until bars).map { symbols[(it / span) % symbols.size] }, ts)
    }

    internal fun mergeBars(perBar: List<String>, ts: TimeSignature): List<ChordEvent> {
        val mt = ts.measureTicks
        val events = mutableListOf<ChordEvent>()
        for ((bar, s) in perBar.withIndex()) {
            val last = events.lastOrNull()
            if (last != null && last.symbol == s && last.end == bar * mt) events[events.size - 1] = last.copy(duration = last.duration + mt)
            else events += ChordEvent(start = bar * mt, duration = mt, symbol = s)
        }
        return events
    }
}

/**
 * A keyboard-style voicing for the chord pad: the bass (root or slash bass) low, the other
 * tones close together above it, each chord moving as little as possible from the last one.
 */
object PadVoicer {
    val bassRange = 36..47
    val upperRange = 50..67

    fun voice(chord: ChordInfo, previous: List<Int>?): List<Int> {
        val bassPC = chord.bass ?: chord.root
        val bass = bassRange.firstOrNull { mod12(it) == bassPC } ?: (36 + bassPC)
        val upper = chord.tones.filter { it != bassPC || chord.tones.size <= 3 }.toMutableList()
        val fifth = mod12(chord.root + 7)
        while (upper.size > 4) {
            val optionalDrop = upper.firstOrNull { it in chord.optional && it != chord.root }
            if (optionalDrop != null) { upper.removeAll { it == optionalDrop }; continue }
            if (fifth in upper) { upper.removeAll { it == fifth }; continue }
            val drop = if (upper.size > 1) (upper.firstOrNull { it == chord.root } ?: upper.dropLast(1).lastOrNull()) else null
            if (drop != null) upper.removeAll { it == drop } else break
        }
        if (upper.isEmpty()) upper += chord.root
        val previousUpper = previous?.drop(1)
        var best = emptyList<Int>()
        var bestCost = Int.MAX_VALUE
        for (lowest in upperRange.first..(upperRange.first + 11)) {
            if (mod12(lowest) !in upper) continue
            val notes = mutableListOf<Int>()
            var p = lowest
            repeat(upper.size) {
                while (mod12(p) !in upper || notes.any { mod12(it) == mod12(p) }) p++
                notes += p
                p++
            }
            if (notes.last() > upperRange.last + 2) continue
            val cost = if (!previousUpper.isNullOrEmpty()) distance(notes, previousUpper) + distance(previousUpper, notes)
            else abs(notes.sum() / notes.size - 59) * 2
            if (cost < bestCost) { bestCost = cost; best = notes }
        }
        return listOf(bass) + best
    }

    /** Sum over `a` of the distance to the nearest note of `b`. */
    internal fun distance(a: List<Int>, b: List<Int>): Int = a.sumOf { n -> b.minOfOrNull { abs(it - n) } ?: 0 }
}

/** The chord sounding at a tick, if any. */
fun Composition.chordAt(tick: Int): ChordEvent? = chords.lastOrNull { it.start <= tick && tick < it.end }

/**
 * Chords in start order, trimmed to the song and to each other (no overlaps); a chord that
 * directly follows the same chord is merged into it.
 */
fun tidyChords(chords: List<ChordEvent>, totalTicks: Int): List<ChordEvent> {
    val sorted = chords.filter { it.start < totalTicks && it.duration > 0 }.sortedBy { it.start }
    val out = mutableListOf<ChordEvent>()
    for (c0 in sorted) {
        var c = c0
        var last = out.lastOrNull()
        if (last != null && last.start == c.start) { out[out.size - 1] = c; continue }
        if (last != null && last.end > c.start) { last = last.copy(duration = c.start - last.start); out[out.size - 1] = last }
        c = c.copy(duration = minOf(c.duration, totalTicks - c.start))
        if (last != null && last.symbol == c.symbol && last.end == c.start) {
            out[out.size - 1] = last.copy(duration = last.duration + c.duration)
            continue
        }
        out += c
    }
    return out
}
