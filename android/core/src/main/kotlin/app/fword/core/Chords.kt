// Port of FWordCore Theory/Chords.swift: names a chord from the notes of a guitar shape, reads typed
// chord symbols (Asus9, B11add9, G on B, Cmaj7, F#m7b5 …) and finds playable shapes for them.
// Everything is rule-based music theory; nothing here is a lookup of famous songs.
package app.fword.core

/** One chord tone: a degree (1 … 13) and an alteration in semitones (−2 … +1). */
data class ChordInterval(val degree: Int, val alter: Int = 0) : Comparable<ChordInterval> {
    val semitones: Int get() = (naturalSemitones[degree] ?: 0) + alter
    val pitchClass: Int get() = mod12(semitones)
    /** "1", "b3", "#5", "bb7", "9", "#11" … */
    val label: String
        get() = (when (alter) { -2 -> "bb"; -1 -> "b"; 1 -> "#"; 2 -> "##"; else -> "" }) + degree

    override fun compareTo(other: ChordInterval): Int =
        if (semitones != other.semitones) semitones.compareTo(other.semitones) else degree.compareTo(other.degree)

    companion object {
        internal val naturalSemitones = mapOf(1 to 0, 2 to 2, 3 to 4, 4 to 5, 5 to 7, 6 to 9, 7 to 11, 9 to 14, 11 to 17, 13 to 21)

        /** Parses "b3", "#11", "5" … */
        internal fun parse(s: String): ChordInterval {
            var alter = 0
            var rest = s
            while (rest.isNotEmpty() && (rest[0] == 'b' || rest[0] == '#')) {
                alter += if (rest[0] == 'b') -1 else 1
                rest = rest.drop(1)
            }
            return ChordInterval(rest.toIntOrNull() ?: 1, alter)
        }
    }
}

/** A chord type: tones from the root, the tones a player may leave out, and a simplicity rank. */
internal class ChordFormula(val suffix: String, val quality: String, tones: String, optional: String = "", val rank: Int, val aliases: List<String> = emptyList()) {
    val tones: List<ChordInterval> = tones.split(" ").filter { it.isNotEmpty() }.map(ChordInterval::parse)
    val optional: Set<ChordInterval> = optional.split(" ").filter { it.isNotEmpty() }.map(ChordInterval::parse).toSet()
    val pitchClasses: Set<Int> get() = tones.map { it.pitchClass }.toSet()
    val hasSeventh: Boolean get() = tones.any { it.degree == 7 }
    val hasSixth: Boolean get() = tones.any { it.degree == 6 || it.degree == 13 }
    fun has(degree: Int) = tones.any { it.degree == degree }
}

/** A name for a set of sounding notes. */
data class ChordName(
    val root: Int,
    val rootName: String,
    /** The chord type as written after the root, e.g. "m7b5" ("" = major triad). */
    val suffix: String,
    /** The bass note when it is not the root (a slash chord); null otherwise. */
    val bass: Int?,
    val bassName: String?,
    /** "G/B", "Am7", "A9sus4" … */
    val symbol: String,
    /** The same slash chord said the other way: "G on B" (null when the root is in the bass). */
    val onName: String?,
    /** Other common ways to write the same chord, e.g. ["A9sus", "Asus9"]. */
    val aliases: List<String>,
    /** Words for the chord type: "major", "minor seventh" … */
    val quality: String,
    /** Chord tones that sound in the shape, low to high in the chord (1, 3, 5 …). */
    val tones: List<ChordInterval>,
    /** Spelled names of [tones], e.g. ["G", "B", "D"]. */
    val toneNames: List<String>,
    /** Tones of the full chord that the shape leaves out (usually the 5th). */
    val omitted: List<ChordInterval>,
    /** Higher is a more natural name for this shape. */
    val score: Int,
) {
    /** "G major, B in the bass", "A ninth suspended fourth" … */
    val description: String
        get() {
            var text = "$rootName ${quality.ifEmpty { suffix }}"
            if (bassName != null) text += ", $bassName in the bass"
            if (omitted.isNotEmpty()) text += " (no ${omitted.joinToString(", ") { it.label }})"
            return text
        }
}

/** A chord read from a typed symbol. */
data class ChordReading(
    /** What was typed, tidied (e.g. "Asus9"). */
    val typed: String,
    /** The usual way to write it (e.g. "A9sus4", "G/B"). */
    val symbol: String,
    val onName: String?,
    val root: Int,
    val rootName: String,
    val bass: Int?,
    val bassName: String?,
    val tones: List<ChordInterval>,
    val toneNames: List<String>,
    /** Tones that a guitar shape may leave out. */
    val optional: Set<ChordInterval>,
    /** Explanations: how an unusual or ambiguous symbol was read. */
    val notes: List<String>,
    val quality: String,
) {
    val pitchClasses: Set<Int> get() = tones.map { mod12(it.pitchClass + root) }.toSet()
}

class ChordParseException(message: String) : Exception(message)

/** A playable shape. `frets[0]` is the 6th (lowest) string … `frets[5]` the 1st; null = muted. Frets count from the capo. */
data class ChordVoicing(val frets: List<Int?>, val score: Int = 0) {
    /** "x20003", or "x-10-12-12-11-x" when a fret is 10 or higher. */
    val shape: String get() = Chords.shapeString(frets)
    /** The lowest fretted fret (for a chord box), 0 when every note is open or muted. */
    val lowestFret: Int get() = frets.filterNotNull().filter { it > 0 }.minOrNull() ?: 0
    val highestFret: Int get() = frets.filterNotNull().maxOrNull() ?: 0
}

object Chords {
    // Chord types

    internal val formulas: List<ChordFormula> = listOf(
        ChordFormula("", "major", "1 3 5", optional = "5", rank = 0, aliases = listOf("maj", "major", "M")),
        ChordFormula("m", "minor", "1 b3 5", optional = "5", rank = 1, aliases = listOf("min", "mi", "-", "minor")),
        ChordFormula("5", "power chord", "1 5", rank = 2, aliases = listOf("no3")),
        ChordFormula("7", "dominant seventh", "1 3 5 b7", optional = "5", rank = 3, aliases = listOf("dom7", "dom")),
        ChordFormula("m7", "minor seventh", "1 b3 5 b7", optional = "5", rank = 3, aliases = listOf("min7", "mi7", "-7")),
        ChordFormula("maj7", "major seventh", "1 3 5 7", optional = "5", rank = 4, aliases = listOf("M7", "Δ", "Δ7", "ma7", "j7", "major7")),
        ChordFormula("sus4", "suspended fourth", "1 4 5", rank = 4, aliases = listOf("sus")),
        ChordFormula("sus2", "suspended second", "1 2 5", rank = 4),
        ChordFormula("add9", "added ninth", "1 3 5 9", optional = "5", rank = 5, aliases = listOf("add2", "2")),
        ChordFormula("6", "major sixth", "1 3 5 6", optional = "5", rank = 5, aliases = listOf("maj6", "add6", "M6")),
        ChordFormula("dim", "diminished", "1 b3 b5", rank = 6, aliases = listOf("°", "o", "mb5", "diminished")),
        ChordFormula("aug", "augmented", "1 3 #5", rank = 6, aliases = listOf("+", "augmented", "#5")),
        ChordFormula("m6", "minor sixth", "1 b3 5 6", optional = "5", rank = 6, aliases = listOf("min6", "-6", "madd6")),
        ChordFormula("madd9", "minor added ninth", "1 b3 5 9", optional = "5", rank = 6, aliases = listOf("minadd9", "-add9", "madd2")),
        ChordFormula("9", "dominant ninth", "1 3 5 b7 9", optional = "5", rank = 6),
        ChordFormula("7sus4", "seventh suspended fourth", "1 4 5 b7", optional = "5", rank = 6, aliases = listOf("7sus", "sus47")),
        ChordFormula("m7b5", "half-diminished (minor seventh flat five)", "1 b3 b5 b7", rank = 7, aliases = listOf("ø", "ø7", "min7b5", "-7b5", "halfdim", "half-dim")),
        ChordFormula("dim7", "diminished seventh", "1 b3 b5 bb7", rank = 7, aliases = listOf("°7", "o7")),
        ChordFormula("m9", "minor ninth", "1 b3 5 b7 9", optional = "5", rank = 7, aliases = listOf("min9", "mi9", "-9")),
        ChordFormula("maj9", "major ninth", "1 3 5 7 9", optional = "5", rank = 7, aliases = listOf("M9", "Δ9", "ma9")),
        ChordFormula("add11", "added eleventh", "1 3 5 11", optional = "5", rank = 7, aliases = listOf("add4")),
        ChordFormula("sus4add9", "suspended fourth with added ninth", "1 4 5 9", optional = "5", rank = 7, aliases = listOf("sus2sus4", "sus24", "sus42", "sus4add2")),
        ChordFormula("m(maj7)", "minor-major seventh", "1 b3 5 7", optional = "5", rank = 8, aliases = listOf("mmaj7", "mM7", "minmaj7", "-maj7", "-Δ7", "mΔ7", "m/maj7")),
        ChordFormula("6/9", "six-nine", "1 3 5 6 9", optional = "5", rank = 8, aliases = listOf("69", "6add9", "maj69")),
        ChordFormula("9sus4", "ninth suspended fourth", "1 4 5 b7 9", optional = "5", rank = 8, aliases = listOf("9sus")),
        ChordFormula("7sus2", "seventh suspended second", "1 2 5 b7", optional = "5", rank = 8),
        ChordFormula("madd11", "minor added eleventh", "1 b3 5 11", optional = "5", rank = 8, aliases = listOf("madd4", "minadd11")),
        ChordFormula("(b5)", "major flat five", "1 3 b5", rank = 9, aliases = listOf("b5", "majb5")),
        ChordFormula("m6/9", "minor six-nine", "1 b3 5 6 9", optional = "5", rank = 9, aliases = listOf("m69", "-69", "m6add9")),
        ChordFormula("7b9", "dominant seventh flat nine", "1 3 5 b7 b9", optional = "5", rank = 9),
        ChordFormula("7#9", "dominant seventh sharp nine", "1 3 5 b7 #9", optional = "5", rank = 9),
        ChordFormula("7#5", "augmented seventh", "1 3 #5 b7", rank = 9, aliases = listOf("aug7", "+7", "7aug", "7+", "aug(b7)")),
        ChordFormula("7b5", "dominant seventh flat five", "1 3 b5 b7", rank = 9),
        ChordFormula("11", "dominant eleventh", "1 3 5 b7 9 11", optional = "3 5 9", rank = 10),
        ChordFormula("m11", "minor eleventh", "1 b3 5 b7 9 11", optional = "5 9", rank = 10, aliases = listOf("min11", "-11", "mi11")),
        ChordFormula("13", "dominant thirteenth", "1 3 5 b7 9 13", optional = "5 9", rank = 10),
        ChordFormula("m(maj9)", "minor-major ninth", "1 b3 5 7 9", optional = "5", rank = 10, aliases = listOf("mmaj9", "mM9", "-maj9", "-Δ9")),
        ChordFormula("maj7#5", "augmented major seventh", "1 3 #5 7", rank = 10, aliases = listOf("augmaj7", "+maj7", "maj7aug")),
        ChordFormula("maj7#11", "major seventh sharp eleven", "1 3 5 7 #11", optional = "5", rank = 10, aliases = listOf("Δ#11")),
        ChordFormula("7#11", "dominant seventh sharp eleven", "1 3 5 b7 #11", optional = "5", rank = 10),
        ChordFormula("maj13", "major thirteenth", "1 3 5 7 9 13", optional = "5 9", rank = 11, aliases = listOf("M13", "Δ13", "ma13")),
        ChordFormula("m13", "minor thirteenth", "1 b3 5 b7 9 13", optional = "5 9", rank = 11, aliases = listOf("min13", "-13", "mi13")),
        ChordFormula("13sus4", "thirteenth suspended fourth", "1 4 5 b7 9 13", optional = "5 9", rank = 11, aliases = listOf("13sus")),
        ChordFormula("9#11", "dominant ninth sharp eleven", "1 3 5 b7 9 #11", optional = "5", rank = 11),
        ChordFormula("7b13", "dominant seventh flat thirteen", "1 3 5 b7 b13", optional = "5", rank = 11),
        ChordFormula("9b5", "dominant ninth flat five", "1 3 b5 b7 9", rank = 11),
        ChordFormula("9#5", "augmented ninth", "1 3 #5 b7 9", rank = 11, aliases = listOf("aug9", "+9", "9aug", "9+")),
        ChordFormula("maj11", "major eleventh", "1 3 5 7 9 11", optional = "5 9", rank = 12, aliases = listOf("M11", "Δ11")),
        ChordFormula("maj9#11", "major ninth sharp eleven", "1 3 5 7 9 #11", optional = "5", rank = 12, aliases = listOf("Δ9#11")),
        ChordFormula("13b9", "dominant thirteenth flat nine", "1 3 5 b7 b9 13", optional = "5", rank = 12),
        ChordFormula("7#5#9", "altered seventh (sharp five, sharp nine)", "1 3 #5 b7 #9", rank = 12, aliases = listOf("aug7#9")),
        ChordFormula("7#5b9", "altered seventh (sharp five, flat nine)", "1 3 #5 b7 b9", rank = 12, aliases = listOf("aug7b9")),
        ChordFormula("13#11", "dominant thirteenth sharp eleven", "1 3 5 b7 9 #11 13", optional = "5 9", rank = 13),
    )

    /** Extra ways a chord type is commonly written (shown next to a name). */
    internal val displayAliases: Map<String, List<String>> = mapOf(
        "9sus4" to listOf("9sus", "sus9"),
        "sus2" to listOf("sus9 (some songbooks)"),
        "7sus4" to listOf("7sus"),
        "m7b5" to listOf("ø7"),
        "maj7" to listOf("Δ7"),
        "aug" to listOf("+"),
        "7#5" to listOf("aug7", "+7"),
        "dim7" to listOf("°7"),
        "6/9" to listOf("69"),
        "add9" to listOf("add2"),
        "13sus4" to listOf("13sus"),
    )

    // Naming

    private val nameOrder = compareByDescending<ChordName> { it.score }.thenBy { it.symbol }.thenBy { it.quality }

    /**
     * Names the chord made by these MIDI pitches (any order, duplicates allowed). The lowest pitch is
     * the bass. Results are ordered from the most to the least natural name.
     */
    fun name(pitches: List<Int>, limit: Int = 6): List<ChordName> {
        val lowest = pitches.minOrNull() ?: return emptyList()
        val bassPC = mod12(lowest)
        val pcs = pitches.map(::mod12).toSet()
        if (pcs.size < 2) return emptyList()
        // Is the bass pitch class only in the bass (so it may be a passing bass note)?
        val bassOnlyInBass = pitches.count { mod12(it) == bassPC } == 1
        val results = mutableListOf<ChordName>()
        for (root in pcs.sorted()) {
            results += candidates(root, pcs, bassPC, excludeBass = false)
            if (bassOnlyInBass && root != bassPC && pcs.size >= 3) {
                results += candidates(root, pcs - bassPC, bassPC, excludeBass = true)
            }
        }
        val seen = HashSet<String>()
        return results.sortedWith(nameOrder).filter { seen.add(it.symbol) }.take(limit)
    }

    /** Names a guitar shape. `frets[0]` is the lowest string; null = muted; frets count from the capo. */
    fun name(frets: List<Int?>, tuning: Tuning = Tuning.STANDARD, capo: Int = 0, limit: Int = 6): List<ChordName> =
        name(pitches(frets, tuning, capo), limit)

    /** Sounding MIDI pitches of a shape, lowest string first. */
    fun pitches(frets: List<Int?>, tuning: Tuning = Tuning.STANDARD, capo: Int = 0): List<Int> =
        tuning.openStrings.zip(frets).mapNotNull { (open, fret) -> fret?.let { open + capo + it } }

    private fun candidates(root: Int, pcs: Set<Int>, bassPC: Int, excludeBass: Boolean): List<ChordName> {
        val intervals = pcs.map { mod12(it - root) }.toSet()
        val out = mutableListOf<ChordName>()
        for (f in formulas) {
            // Two notes are a power chord or a third (C5, C(no5), Cm(no5)), never a bigger chord.
            if (pcs.size == 2 && f.suffix !in listOf("5", "", "m")) continue
            val tonePCs = f.pitchClasses
            val required = f.tones.filter { it !in f.optional }.map { it.pitchClass }.toSet()
            if (!intervals.containsAll(required)) continue
            // A foreign bass (excludeBass) must not be a tone of the chord: that is an inversion instead.
            if (excludeBass && mod12(bassPC - root) in tonePCs) continue
            // Notes outside the chord type must be ordinary added tones.
            val adds = mutableListOf<ChordInterval>()
            var ok = true
            for (l in (intervals - tonePCs).sorted()) {
                val add = addedTone(l, f, intervals)
                if (add == null) { ok = false; break }
                adds += add
            }
            if (!ok) continue
            if (pcs.size <= 2 && adds.isNotEmpty()) continue
            val omitted = f.tones.filter { it.pitchClass !in intervals }
            var score = 1000 - 3 * f.rank - 15 * adds.size
            for (o in omitted) score -= if (o.degree == 5) 5 else if (o.degree == 3) 10 else 6
            if (root == bassPC) score += 40
            // A triad over a passing bass (G/F#, Am/G) is the usual name; keep it close to the inversion.
            if (excludeBass) score -= 5

            var suffix = f.suffix + adds.joinToString("") { "add" + it.label }
            if (pcs.size == 2 && ChordInterval(5) in omitted && f.suffix.isEmpty()) suffix = "(no5)"
            if (pcs.size == 2 && ChordInterval(5) in omitted && f.suffix == "m") suffix = "m(no5)"
            val present = (f.tones.filter { it.pitchClass in intervals } + adds).sorted()
            val minor = ChordInterval(3, -1) in f.tones && ChordInterval(3) !in f.tones
            val rootName = preferredName(root, minor)
            val rootLetter = letterIndex(rootName)
            val bass: Int? = if (root == bassPC) null else bassPC
            val bassInterval = (f.tones + adds).firstOrNull { it.pitchClass == mod12(bassPC - root) }
            val bassName = bass?.let { b ->
                bassInterval?.let { spell(rootLetter, root, it) } ?: PitchSpeller.name(b, rootName.contains("b"))
            }
            val toneNames = present.map { spell(rootLetter, root, it) ?: PitchSpeller.name(root + it.semitones, rootName.contains("b")) }
            val slash = bassName?.let { "/$it" } ?: ""
            val symbol = rootName + suffix + slash
            val aliases = (if (adds.isEmpty()) displayAliases[f.suffix] ?: emptyList() else emptyList()).map { rootName + it + slash }
            val quality = if (adds.isEmpty()) f.quality
            else "${f.quality.ifEmpty { "major" }} with ${adds.joinToString(" and ") { "added ${it.label}" }}"
            out += ChordName(root, rootName, suffix, bass, bassName, symbol, bassName?.let { "$rootName$suffix on $it" }, aliases,
                quality, present, toneNames, omitted, score)
        }
        return out
    }

    /** A note outside the chord type that can be named as an added tone. */
    private fun addedTone(semis: Int, f: ChordFormula, intervals: Set<Int>): ChordInterval? = when {
        semis == 2 && !f.hasSeventh && !f.hasSixth && !f.has(9) && !f.has(2) -> ChordInterval(9)
        semis == 5 && !f.has(11) && !f.has(4) && !f.has(2) -> ChordInterval(11)
        semis == 6 && !f.hasSeventh && !f.hasSixth && 7 in intervals && f.has(3) && !f.has(11) -> ChordInterval(11, 1)
        else -> null
    }

    // Reading typed symbols

    /**
     * Reads a typed chord symbol. Most symbols give one reading; an ambiguous one ("Asus9") or one with
     * a redundant part ("B11add9") gives the possible readings, most usual first.
     */
    fun parse(text: String): List<ChordReading> {
        val trimmed = text.trim().replace("♯", "#").replace("♭", "b")
        val first = trimmed.firstOrNull() ?: throw ChordParseException("Type a chord name, for example Asus9, B11add9 or G on B.")
        val rootLetterValue = noteLetter(first)
            ?: throw ChordParseException("A chord starts with a note name A–G, for example Asus9, B11add9 or G on B.")
        var rest = trimmed.drop(1)
        var rootName = rootLetterValue
        if (rest.isNotEmpty() && (rest[0] == '#' || rest[0] == 'b')) {
            rootName += rest[0]
            rest = rest.drop(1)
        }
        val root = PitchSpeller.pitchClass(rootName) ?: throw ChordParseException("“$rootName” is not a note name.")

        // Bass: "/B", "/F#", " on B", "onB".
        var bassName: String? = null
        for (pattern in listOf("/\\s*([A-Ga-g][#b]?)\\s*$", "(?i:on)\\s*([A-Ga-g][#b]?)\\s*$")) {
            val m = Regex(pattern).find(rest) ?: continue
            val name = m.groupValues[1]
            bassName = name.take(1).uppercase() + name.drop(1)
            rest = rest.substring(0, m.range.first)
            break
        }
        val bass = bassName?.let { PitchSpeller.pitchClass(it) }

        val suffix = normalize(rest)
        val readings = mutableListOf<ChordReading>()
        if (suffix.contains("sus9")) {
            // "sus9" is written two ways: a dominant 9 with a 4th (A9sus) or a sus2 with the 2nd up an octave.
            val a = read(suffix.replace("sus9", "9sus4"), root, rootName, bass, bassName, trimmed).reading
            val b = read(suffix.replace("sus9", "sus2"), root, rootName, bass, bassName, trimmed).reading
            readings += a.copy(notes = listOf("“sus9” read as ${a.symbol}: a 9 chord (with its flat 7th) whose 3rd is replaced by the 4th — also written ${rootName}9sus.") + a.notes)
            readings += b.copy(notes = listOf("Some songbooks write “sus9” for a sus2 chord with the 2nd played up an octave as a 9th, and no 7th.") + b.notes)
        } else {
            val firstReading = read(suffix, root, rootName, bass, bassName, trimmed)
            readings += firstReading.reading
            firstReading.addReading?.let { alt ->
                val r = read(alt, root, rootName, bass, bassName, trimmed).reading
                readings += r.copy(notes = listOf("If you meant $rootName with added tones and no 7th, it is ${r.symbol}.") + r.notes)
            }
        }
        return readings
    }

    private class ParsedSuffix(var reading: ChordReading, val addReading: String?)

    private fun read(suffix: String, root: Int, rootName: String, bass: Int?, bassName: String?, typed: String): ParsedSuffix {
        // Longest chord type first, then modifiers; fall back to shorter types if the rest does not read.
        var lastError: ChordParseException? = null
        for ((alias, formula) in formulaAliases) {
            if (!suffix.startsWith(alias)) continue
            try {
                val parsed = applyModifiers(suffix.drop(alias.length), formula, root, rootName)
                parsed.reading = finish(parsed.reading.copy(
                    bass = if (bass == root) null else bass,
                    bassName = if (bass == root) null else bassName,
                    typed = typed,
                ))
                return parsed
            } catch (e: ChordParseException) {
                // Keep the message from the longest chord type: it points at the part that is wrong.
                if (lastError == null) lastError = e
            }
        }
        throw lastError ?: ChordParseException("“$suffix” is not a chord type I know.")
    }

    private fun applyModifiers(rest: String, f: ChordFormula, root: Int, rootName: String): ParsedSuffix {
        val tones = f.tones.toMutableList()
        val optional = f.optional.toMutableSet()
        val notes = mutableListOf<String>()
        var addReading: String? = null
        var s = rest
        fun take(prefix: String): Boolean {
            if (s.startsWith(prefix)) { s = s.drop(prefix.length); return true }
            return false
        }
        fun number(): Int? {
            val digits = s.takeWhile { it.isDigit() }
            val n = digits.toIntOrNull() ?: return null
            s = s.drop(digits.length)
            return n
        }
        while (s.isNotEmpty()) {
            if (take("add")) {
                var alter = 0
                if (take("#")) alter = 1 else if (take("b")) alter = -1
                val n = number()
                if (n == null || n !in listOf(2, 4, 6, 9, 11, 13)) throw ChordParseException("“add” needs 9, 11 or 13 (or 2, 4, 6) after it.")
                val degree = when (n) { 2 -> 9; 4 -> 11; 6 -> 13; else -> n }
                val tone = ChordInterval(degree, alter)
                val existing = tones.firstOrNull { it.pitchClass == tone.pitchClass }
                if (existing != null) {
                    // Asked for explicitly, so a shape should not leave it out.
                    optional.remove(existing)
                    val name = spell(letterIndex(rootName), root, existing) ?: ""
                    notes += "“add$n” adds nothing here: $rootName${f.suffix} already contains the ${ordinal(existing.label)} ($name)."
                    if (f.suffix in listOf("9", "11", "13", "m9", "m11", "m13", "maj9", "maj11", "maj13")) {
                        val minor = f.suffix.startsWith("m") && !f.suffix.startsWith("maj")
                        val ext = f.tones.filter { it.degree >= 9 }.joinToString("") { "add" + it.label }
                        addReading = (if (minor) "m" else "") + ext
                    }
                } else {
                    tones += tone
                }
            } else if (take("sus")) {
                val n = number() ?: 4
                if (n != 2 && n != 4) throw ChordParseException("“sus” is followed by 2 or 4.")
                tones.removeAll { it.degree == 3 }
                tones += ChordInterval(n)
            } else if (take("no")) {
                val n = number()
                if (n == null || (n != 3 && n != 5 && n != 1)) throw ChordParseException("“no” is followed by 3 or 5, e.g. no3.")
                tones.removeAll { it.degree == n }
            } else if (s[0] == '#' || s[0] == 'b') {
                val c = s[0]
                s = s.drop(1)
                val n = number()
                if (n == null || n !in listOf(5, 9, 11, 13)) throw ChordParseException("An alteration is #5, b5, b9, #9, #11 or b13.")
                val alter = if (c == '#') 1 else -1
                val i = tones.indexOfFirst { it.degree == n }
                if (i >= 0) {
                    optional.remove(tones[i])
                    tones[i] = tones[i].copy(alter = alter)
                } else {
                    tones += ChordInterval(n, alter)
                }
            } else if (s.startsWith("/")) {
                throw ChordParseException("After “/” comes one bass note, A–G (for example G/B or D/F#). Chords over chords, like C/D7, are not read.")
            } else if (s.startsWith("alt")) {
                throw ChordParseException("“alt” leaves open which tones are altered. Write them out, for example ${rootName}7b9#5 or ${rootName}7#9b13.")
            } else {
                throw ChordParseException("I can't read “$s” in this chord name.")
            }
        }
        // Keep one tone per pitch class and order them from the root up.
        val seen = HashSet<Int>()
        val ordered = tones.sorted().filter { seen.add(it.pitchClass) }
        val reading = ChordReading("", "", null, root, rootName, null, null, ordered, emptyList(),
            optional.filter { it in ordered }.toSet(), notes, f.quality)
        return ParsedSuffix(reading, addReading)
    }

    /** Fills in spelled names and the usual symbol of a reading. */
    private fun finish(r: ChordReading): ChordReading {
        val letter = letterIndex(r.rootName)
        val toneNames = r.tones.map { spell(letter, r.root, it) ?: PitchSpeller.name(r.root + it.semitones, r.rootName.contains("b")) }
        // The usual name: what the namer calls these tones with this root and bass. The typed root and
        // bass spellings are kept (Db stays Db).
        val rootMidi = 48 + r.root
        val pitches = r.tones.map { rootMidi + it.semitones }.toMutableList()
        r.bass?.let { pitches += 36 + it }
        val named = name(pitches, limit = 24).firstOrNull { it.root == r.root && it.bass == r.bass && it.omitted.isEmpty() }
        val suffix = named?.suffix ?: fallbackSuffix(r)
        val symbol = r.rootName + suffix + (r.bassName?.let { "/$it" } ?: "")
        return r.copy(toneNames = toneNames, quality = named?.quality ?: r.quality, symbol = symbol,
            onName = r.bassName?.let { "${r.rootName}$suffix on $it" })
    }

    /** A readable suffix for tones the namer has no single name for, e.g. "m7b9". */
    private fun fallbackSuffix(r: ChordReading): String {
        val labels = r.tones.map { it.label }
        var s = if ("b3" in labels && "3" !in labels) "m" else ""
        if ("b7" in labels) s += "7" else if ("7" in labels) s += "maj7"
        for (t in r.tones) if (t.degree >= 9 || (t.degree == 5 && t.alter != 0)) s += if (t.alter == 0) "add${t.degree}" else t.label
        if ("3" !in labels && "b3" !in labels) {
            if ("4" in labels) s += "sus4" else if ("2" in labels) s += "sus2" else s += "(no3)"
        }
        if (r.tones.none { it.degree == 5 }) s += "(no5)"
        return s
    }

    private val formulaAliases: List<Pair<String, ChordFormula>> by lazy {
        val list = mutableListOf<Pair<String, ChordFormula>>()
        for (f in formulas) for (a in listOf(f.suffix) + f.aliases) list += normalize(a) to f
        // Longest alias first so "m7b5" wins over "m7" + "b5"; the major triad ("") comes last.
        val seen = HashSet<String>()
        list.filter { seen.add(it.first) }.sortedByDescending { it.first.length }
    }

    /** Brings the many ways of writing a chord type to one spelling (lowercase, no spaces or brackets). */
    internal fun normalize(raw: String): String {
        var s = raw.replace("♯", "#").replace("♭", "b")
            .replace("∆", "Δ").replace("^", "Δ")
            .replace("−", "-").replace("–", "-")
            .replace("ø7", "m7b5").replace("ø", "m7b5")
            .replace("°7", "dim7").replace("°", "dim")
        s = s.filter { it !in " ()[],." }
        // Δ alone is a major seventh; Δ9, Δ13 … keep their number.
        val delta = StringBuilder()
        for ((i, c) in s.withIndex()) {
            if (c == 'Δ') delta.append(if (i + 1 < s.length && s[i + 1].isDigit()) "maj" else "maj7") else delta.append(c)
        }
        s = delta.toString().replace("maj77", "maj7")
        // A capital M not starting a word (M7, M9, mM7, CM) means major.
        val out = StringBuilder()
        for ((i, c) in s.withIndex()) {
            if (c == 'M' && (i + 1 == s.length || !s[i + 1].isLetter() || s[i + 1] == 'b')) out.append("maj") else out.append(c)
        }
        s = out.toString().lowercase()
        s = s.replace("6/9", "69").replace("m/maj", "mmaj")
        for ((a, b) in listOf("major" to "maj", "minor" to "m", "diminished" to "dim", "augmented" to "aug", "half-dim" to "m7b5", "halfdim" to "m7b5",
            "omit" to "no", "dom" to "", "min" to "m", "ma7" to "maj7", "ma9" to "maj9", "ma13" to "maj13")) {
            s = s.replace(a, b)
        }
        // "maj" itself contains "ma": undo "majj7" style doubles from the line above.
        s = s.replace("majj", "maj")
        s = s.replace("mi", "m")
        if (s.startsWith("+")) s = "aug" + s.drop(1)
        if (s.startsWith("-")) s = "m" + s.drop(1)
        if (s == "o" || (s.startsWith("o") && s.getOrNull(1)?.isDigit() == true)) s = "dim" + s.drop(1)
        for ((a, b) in listOf("+5" to "#5", "-5" to "b5", "+9" to "#9", "-9" to "b9", "+11" to "#11", "-13" to "b13", "+" to "aug")) {
            s = s.replace(a, b)
        }
        // "sus" alone means sus4; "sus2sus4" style combinations.
        s = s.replace("sus2sus4", "sus4add9").replace("sus4sus2", "sus4add9")
        val r = s.indexOf("sus")
        if (r >= 0) {
            val after = s.substring(r + 3)
            if (!after.startsWith("2") && !after.startsWith("4") && !after.startsWith("9")) s = s.substring(0, r) + "sus4" + after
        }
        return s
    }

    // Shapes for a chord

    /**
     * Playable shapes for a reading on this tuning, best first. Every shape keeps the right bass note
     * (the root, or the slash bass), sounds only chord tones and has every tone that may not be left out.
     */
    fun voicings(r: ChordReading, tuning: Tuning = Tuning.STANDARD, capo: Int = 0, maxFret: Int = 15, limit: Int = 10): List<ChordVoicing> {
        val chordPCs = r.pitchClasses
        val required = r.tones.filter { it !in r.optional }.map { mod12(r.root + it.pitchClass) }.toSet()
        val bassPC = r.bass ?: r.root
        val allowed = chordPCs + bassPC
        val opens = tuning.openStrings.map { it + capo }
        val minStrings = if (chordPCs.size <= 2) 2 else maxOf(3, minOf(4, required.size))
        val hasFlatNine = r.tones.any { it.pitchClass == 1 }
        val best = HashMap<String, ChordVoicing>()

        for (window in 0..maxOf(0, maxFret - 3)) {
            val lo = maxOf(1, window)
            val hi = window + 3
            val options: List<List<Int?>> = opens.map { open ->
                val o = mutableListOf<Int?>(null)
                if (mod12(open) in allowed) o += 0
                for (f in lo..hi) if (f <= maxFret && mod12(open + f) in allowed) o += f
                o
            }
            val frets = arrayOfNulls<Int>(opens.size)

            fun evaluate() {
                val sounding = frets.indices.filter { frets[it] != null }
                if (sounding.size < minStrings) return
                val firstS = sounding.first()
                val lastS = sounding.last()
                val pcs = sounding.map { mod12(opens[it] + frets[it]!!) }.toSet()
                if (!pcs.containsAll(required) || !allowed.containsAll(pcs)) return
                // At least three different notes above a foreign bass, or the shape names as another chord.
                if (pcs.intersect(chordPCs).size < minOf(3, chordPCs.size)) return
                // The bass string must really be the lowest note (an open string can sound below a high fret).
                val bassPitch = opens[firstS] + frets[firstS]!!
                if (!sounding.drop(1).all { opens[it] + frets[it]!! >= bassPitch }) return
                // A foreign slash bass sounds only in the bass.
                if (bassPC !in chordPCs && sounding.drop(1).any { mod12(opens[it] + frets[it]!!) == bassPC }) return
                val fretted = sounding.map { frets[it]!! }.filter { it > 0 }
                val minF = fretted.minOrNull() ?: 0
                val maxF = fretted.maxOrNull() ?: 0
                if (maxF - minF > 3) return
                // Fingers: a barre at the lowest fret counts once when nothing between its strings is lower.
                val atMin = sounding.filter { frets[it] == minF && minF > 0 }
                var fingers = fretted.size
                if (atMin.size >= 2) {
                    val barreOK = (atMin.first()..atMin.last()).all { (frets[it] ?: 0) >= minF }
                    if (barreOK) fingers = fretted.size - atMin.size + 1
                }
                if (fingers > 4) return
                val interiorMutes = (firstS..lastS).count { frets[it] == null }
                if (interiorMutes > 1) return
                val openCount = sounding.count { frets[it] == 0 }
                // Leaving out the 5th is normal; leaving out another tone costs more.
                val omitted = r.optional.filter { mod12(r.root + it.pitchClass) !in pcs }.map { if (it == ChordInterval(5)) 3 else 8 }.sum()
                val sorted = sounding.map { opens[it] + frets[it]!! }.sorted()
                // Two strings on the same pitch waste a string and sound thin.
                val unisons = sorted.zipWithNext().count { (a, b) -> a == b }
                var score = 100 + 7 * sounding.size - 3 * minF - omitted - 25 * interiorMutes - 10 * unisons
                // Open strings ring well in first position; higher up they make awkward jumps.
                score += if (minF <= 3) 3 * openCount else -5 * openCount
                if (fingers == 4) score -= 4
                score -= if (maxF - minF == 3) 10 else if (maxF - minF == 2) 2 else 0
                // A close interval at the bottom of the guitar sounds muddy.
                if (sorted.size >= 2 && sorted[0] < 52) {
                    val gap = sorted[1] - sorted[0]
                    score -= if (gap <= 2) 14 else if (gap == 3) 8 else 0
                }
                // Semitone rubs (a minor 2nd or 9th between two strings) sound harsh unless the chord is built on one.
                if (!hasFlatNine) {
                    for (i in sorted.indices) for (j in i + 1 until sorted.size) {
                        val d = sorted[j] - sorted[i]
                        if (d == 1) score -= 10 else if (d == 13) score -= 5
                    }
                }
                score -= 2 * (opens.size - 1 - lastS)
                // Prefer the bass on one of the three lowest strings.
                if (firstS > 2) score -= 4 * (firstS - 2)
                val v = ChordVoicing(frets.toList(), score)
                if ((best[v.shape]?.score ?: Int.MIN_VALUE) < score) best[v.shape] = v
            }

            // Strings are chosen low to high; the first sounding string must give the bass note, and at
            // most one string inside the shape may be muted.
            fun visit(s: Int, started: Boolean, gap: Int, interior: Int) {
                if (s == opens.size) { evaluate(); return }
                for (o in options[s]) {
                    if (o != null) {
                        if (!started && mod12(opens[s] + o) != bassPC) continue
                        val inside = interior + if (started) gap else 0
                        if (inside > 1) continue
                        frets[s] = o
                        visit(s + 1, true, 0, inside)
                    } else {
                        frets[s] = null
                        visit(s + 1, started, if (started) gap + 1 else 0, interior)
                    }
                }
                frets[s] = null
            }
            visit(0, false, 0, 0)
        }
        // Best first, with a few shapes per neck region (open position, frets 1–4, 5–8 …) so the list covers the neck.
        val perRegion = HashMap<Int, Int>()
        val out = mutableListOf<ChordVoicing>()
        for (v in best.values.sortedWith(compareByDescending<ChordVoicing> { it.score }.thenBy { it.shape })) {
            val region = if (v.lowestFret == 0) 0 else (v.lowestFret + 3) / 4
            if ((perRegion[region] ?: 0) >= (if (region <= 1) 3 else 2)) continue
            perRegion[region] = (perRegion[region] ?: 0) + 1
            out += v
            if (out.size == limit) break
        }
        return out
    }

    // Helpers

    fun shapeString(frets: List<Int?>): String {
        val parts = frets.map { it?.toString() ?: "x" }
        return if (frets.any { (it ?: 0) >= 10 }) parts.joinToString("-") else parts.joinToString("")
    }

    /** Reads "x20003" or "x-10-12-12-11-x" (lowest string first). */
    fun frets(fromShape: String): List<Int?>? {
        val parts = if (fromShape.contains("-")) fromShape.split("-").filter { it.isNotEmpty() } else fromShape.map { it.toString() }
        if (parts.size != 6) return null
        return parts.map { p ->
            if (p.lowercase() == "x") null else p.toIntOrNull()?.takeIf { it in 0..24 } ?: return null
        }
    }

    private fun noteLetter(c: Char): String? = c.uppercaseChar().toString().takeIf { it in listOf("A", "B", "C", "D", "E", "F", "G") }

    /** Root spelling for a name: sharps for minor chords on C#, D#, F#, G#; flats for Eb, Ab, Bb majors. */
    internal fun preferredName(pc: Int, minor: Boolean): String {
        val major = listOf("C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
        val minorNames = listOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "Bb", "B")
        return (if (minor) minorNames else major)[mod12(pc)]
    }

    internal fun letterIndex(name: String): Int = mapOf("C" to 0, "D" to 1, "E" to 2, "F" to 3, "G" to 4, "A" to 5, "B" to 6)[name.take(1)] ?: 0

    /**
     * Spells a chord tone from its degree (B11's 3rd is D#, not Eb). null when that spelling would need
     * a double accidental or an unusual name such as E# or Cb; the caller then uses a plain name.
     */
    internal fun spell(rootLetter: Int, root: Int, interval: ChordInterval): String? {
        val letters = listOf("C", "D", "E", "F", "G", "A", "B")
        val naturals = listOf(0, 2, 4, 5, 7, 9, 11)
        val steps = (interval.degree - 1) % 7
        val letter = (rootLetter + steps) % 7
        var alter = mod12(root + interval.semitones - naturals[letter])
        if (alter > 6) alter -= 12
        if (kotlin.math.abs(alter) > 1) return null
        val name = letters[letter] + when (alter) { 1 -> "#"; -1 -> "b"; else -> "" }
        return if (name in listOf("E#", "B#", "Cb", "Fb")) null else name
    }

    private fun ordinal(label: String): String {
        val digits = label.filter { it.isDigit() }
        val prefix = label.takeWhile { !it.isDigit() }
        val suffix = when (digits) { "1" -> "st"; "2" -> "nd"; "3" -> "rd"; else -> "th" }
        return prefix + digits + suffix
    }
}
