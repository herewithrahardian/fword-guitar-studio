// Port of FWordCore Model/ and Theory/ (Swift). Same rules, same numbers.
package app.fword.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.util.UUID

/** Musical time is stored in integer ticks. 48 ticks = one quarter note. */
object Ticks {
    const val PER_QUARTER = 48
    const val THIRTY_SECOND = 6
    const val SIXTEENTH = 12
    const val EIGHTH_TRIPLET = 16
    const val EIGHTH = 24
    const val QUARTER = 48
    const val HALF = 96
    const val WHOLE = 192
    fun fromBeats(beats: Double): Int = Math.round(beats * PER_QUARTER).toInt()
    fun toBeats(ticks: Int): Double = ticks.toDouble() / PER_QUARTER
}

internal fun mod12(x: Int) = ((x % 12) + 12) % 12

@Serializable
enum class KeyMode(val displayName: String) {
    @SerialName("major") MAJOR("Major"),
    @SerialName("minor") MINOR("Minor");
    val raw: String get() = name.lowercase()
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

/** A key: tonic pitch class (0 = C ... 11 = B) and mode. */
@Serializable
private data class MusicKeySurrogate(val tonic: Int, val mode: KeyMode)

private object MusicKeySerializer : kotlinx.serialization.KSerializer<MusicKey> {
    override val descriptor = MusicKeySurrogate.serializer().descriptor
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: MusicKey) =
        encoder.encodeSerializableValue(MusicKeySurrogate.serializer(), MusicKeySurrogate(value.tonic, value.mode))
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): MusicKey =
        decoder.decodeSerializableValue(MusicKeySurrogate.serializer()).let { MusicKey(it.tonic, it.mode) }
}

@Serializable(with = MusicKeySerializer::class)
class MusicKey(tonic: Int, val mode: KeyMode) {
    val tonic: Int = mod12(tonic)
    override fun equals(other: Any?) = other is MusicKey && other.tonic == tonic && other.mode == mode
    override fun hashCode() = tonic * 2 + mode.ordinal
    override fun toString() = displayName
    fun copy(tonic: Int = this.tonic, mode: KeyMode = this.mode) = MusicKey(tonic, mode)

    companion object {
        val majorPresets: List<MusicKey> = listOf(0, 2, 4, 5, 7, 9, 11).map { MusicKey(it, KeyMode.MAJOR) }
        val minorPresets: List<MusicKey> = listOf(9, 4, 11, 2, 7, 0, 5).map { MusicKey(it, KeyMode.MINOR) }
        fun parse(root: String, mode: KeyMode): MusicKey? = PitchSpeller.pitchClass(root)?.let { MusicKey(it, mode) }
    }

    /** Number of sharps (positive) or flats (negative) in the key signature. */
    val fifths: Int
        get() {
            val majorFifths = intArrayOf(0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5)
            val relativeMajor = if (mode == KeyMode.MAJOR) tonic else (tonic + 3) % 12
            var f = majorFifths[relativeMajor]
            if (mode == KeyMode.MINOR && f == 6) f = -6
            return f
        }
    val prefersFlats: Boolean get() = fifths < 0
    val tonicName: String get() = PitchSpeller.name(tonic, prefersFlats || (mode == KeyMode.MAJOR && tonic in listOf(1, 3, 8, 10)))
    val displayName: String get() = "$tonicName ${mode.displayName}"
}

@Serializable
enum class ScaleType(val displayName: String, val intervals: List<Int>, val impliedMode: KeyMode) {
    @SerialName("major") MAJOR("Major", listOf(0, 2, 4, 5, 7, 9, 11), KeyMode.MAJOR),
    @SerialName("minor") MINOR("Minor", listOf(0, 2, 3, 5, 7, 8, 10), KeyMode.MINOR),
    @SerialName("majorPentatonic") MAJOR_PENTATONIC("Pentatonic", listOf(0, 2, 4, 7, 9), KeyMode.MAJOR),
    @SerialName("minorPentatonic") MINOR_PENTATONIC("Minor Pentatonic", listOf(0, 3, 5, 7, 10), KeyMode.MINOR),
    @SerialName("blues") BLUES("Blues", listOf(0, 3, 5, 6, 7, 10), KeyMode.MINOR),
    @SerialName("dorian") DORIAN("Dorian", listOf(0, 2, 3, 5, 7, 9, 10), KeyMode.MINOR),
    @SerialName("mixolydian") MIXOLYDIAN("Mixolydian", listOf(0, 2, 4, 5, 7, 9, 10), KeyMode.MAJOR),
    @SerialName("harmonicMinor") HARMONIC_MINOR("Harmonic Minor", listOf(0, 2, 3, 5, 7, 8, 11), KeyMode.MINOR);
    val raw: String get() = rawName(this)
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

/** The camelCase wire name of an enum constant (its @SerialName). */
internal fun rawName(e: Enum<*>): String = e.name.lowercase().split('_').mapIndexed { i, p -> if (i == 0) p else p.replaceFirstChar { it.uppercase() } }.joinToString("")

class Scale(tonic: Int, val type: ScaleType) {
    val tonic = mod12(tonic)
    val pitchClasses: Set<Int> = type.intervals.map { (this.tonic + it) % 12 }.toSet()
    fun contains(midi: Int) = mod12(midi) in pitchClasses
    fun notes(range: IntRange): List<Int> = range.filter(::contains)
    /** Nearest scale note to a pitch (ties resolve downwards). */
    fun nearest(midi: Int): Int {
        for (d in 0..6) {
            if (contains(midi - d)) return midi - d
            if (contains(midi + d)) return midi + d
        }
        return midi
    }
}

/** Converts MIDI pitches to spelled note names and staff positions. */
object PitchSpeller {
    val sharpNames = listOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")
    val flatNames = listOf("C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B")

    fun name(pitchClass: Int, preferFlats: Boolean): String = (if (preferFlats) flatNames else sharpNames)[mod12(pitchClass)]

    /** Scientific pitch notation, e.g. 64 -> "E4". */
    fun nameMidi(midi: Int, preferFlats: Boolean = false): String = "${name(midi, preferFlats)}${Math.floorDiv(midi, 12) - 1}"

    fun pitchClass(name: String): Int? {
        val t = name.trim()
        if (t.isEmpty()) return null
        var pc = mapOf('C' to 0, 'D' to 2, 'E' to 4, 'F' to 5, 'G' to 7, 'A' to 9, 'B' to 11)[t[0].uppercaseChar()] ?: return null
        for (ch in t.drop(1)) {
            when (ch) {
                '#', '♯' -> pc += 1
                'b', '♭' -> pc -= 1
                else -> return null
            }
        }
        return mod12(pc)
    }

    /** A spelled pitch: diatonic step (0 = C ... 6 = B), alteration in semitones and octave. */
    data class Spelled(val step: Int, val alter: Int, val octave: Int) {
        val stepLetter: String get() = listOf("C", "D", "E", "F", "G", "A", "B")[step]
        val diatonicIndex: Int get() = octave * 7 + step
    }

    fun spell(midi: Int, fifths: Int): Spelled {
        val pc = mod12(midi)
        val octave = Math.floorDiv(midi, 12) - 1
        val keyAlters = keySignatureAlterations(fifths)
        val naturalPCs = intArrayOf(0, 2, 4, 5, 7, 9, 11)
        for (step in 0 until 7) {
            val alter = keyAlters[step]
            if (mod12(naturalPCs[step] + alter) == pc) {
                return Spelled(step, alter, octave + octaveAdjust(step, alter))
            }
        }
        val useFlats = fifths < 0
        val n = (if (useFlats) flatNames else sharpNames)[pc]
        val step = "CDEFGAB".indexOf(n[0])
        val alter = if (n.length > 1) (if (useFlats) -1 else 1) else 0
        return Spelled(step, alter, octave)
    }

    private fun octaveAdjust(step: Int, alter: Int): Int = when {
        step == 6 && alter > 0 -> -1
        step == 0 && alter < 0 -> 1
        else -> 0
    }

    /**
     * Sounding pitch of a line or space on the guitar staff, which is written an octave above where
     * it sounds. Step 0 is the bottom line (written E4); the key signature is applied.
     */
    fun soundingPitch(staffStep: Int, fifths: Int): Int {
        val index = 30 + staffStep
        val octave = Math.floorDiv(index, 7)
        val step = Math.floorMod(index, 7)
        return (octave + 1) * 12 + intArrayOf(0, 2, 4, 5, 7, 9, 11)[step] + keySignatureAlterations(fifths)[step] - 12
    }

    fun keySignatureAlterations(fifths: Int): IntArray {
        val alters = IntArray(7)
        val sharpOrder = intArrayOf(3, 0, 4, 1, 5, 2, 6)
        val flatOrder = intArrayOf(6, 2, 5, 1, 4, 0, 3)
        if (fifths > 0) for (i in 0 until minOf(fifths, 7)) alters[sharpOrder[i]] = 1
        else if (fifths < 0) for (i in 0 until minOf(-fifths, 7)) alters[flatOrder[i]] = -1
        return alters
    }
}

@Serializable
enum class Genre(val displayName: String) {
    @SerialName("pop") POP("Pop"),
    @SerialName("rock") ROCK("Rock"),
    @SerialName("alternativeRock") ALTERNATIVE_ROCK("Alternative Rock"),
    @SerialName("indie") INDIE("Indie"),
    @SerialName("blues") BLUES("Blues"),
    @SerialName("jazz") JAZZ("Jazz"),
    @SerialName("metal") METAL("Metal"),
    @SerialName("acoustic") ACOUSTIC("Acoustic"),
    @SerialName("ambient") AMBIENT("Ambient"),
    @SerialName("folk") FOLK("Folk"),
    @SerialName("cinematic") CINEMATIC("Cinematic"),
    @SerialName("dangdut") DANGDUT("Dangdut");
    val raw: String get() = rawName(this)
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
enum class Mood(val energy: Double, val prefersMinor: Boolean) {
    @SerialName("sad") SAD(0.25, true),
    @SerialName("dark") DARK(0.6, true),
    @SerialName("romantic") ROMANTIC(0.35, false),
    @SerialName("happy") HAPPY(0.7, false),
    @SerialName("melancholic") MELANCHOLIC(0.3, true),
    @SerialName("emotional") EMOTIONAL(0.5, true),
    @SerialName("mysterious") MYSTERIOUS(0.4, true),
    @SerialName("energetic") ENERGETIC(0.95, false),
    @SerialName("peaceful") PEACEFUL(0.15, false);
    val raw: String get() = rawName(this)
    val displayName: String get() = raw.replaceFirstChar { it.uppercase() }
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
enum class MelodyStyle(val displayName: String) {
    @SerialName("emotionalLead") EMOTIONAL_LEAD("Emotional Lead"),
    @SerialName("guitarHook") GUITAR_HOOK("Guitar Hook"),
    @SerialName("mainMelody") MAIN_MELODY("Main Melody"),
    @SerialName("guitarSolo") GUITAR_SOLO("Guitar Solo"),
    @SerialName("bluesLicks") BLUES_LICKS("Blues Licks"),
    @SerialName("melodicRiff") MELODIC_RIFF("Melodic Riff"),
    @SerialName("ambientLead") AMBIENT_LEAD("Ambient Lead");
    val raw: String get() = rawName(this)
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
enum class Difficulty(val maxFret: Int) {
    @SerialName("beginner") BEGINNER(12),
    @SerialName("intermediate") INTERMEDIATE(15),
    @SerialName("advanced") ADVANCED(19),
    @SerialName("professional") PROFESSIONAL(22);
    val raw: String get() = rawName(this)
    val displayName: String get() = raw.replaceFirstChar { it.uppercase() }
    val rank: Int get() = ordinal
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
enum class GuitarVoice(val displayName: String) {
    @SerialName("clean") CLEAN("Clean Guitar"),
    @SerialName("acoustic") ACOUSTIC("Acoustic Guitar"),
    @SerialName("nylon") NYLON("Nylon Guitar"),
    @SerialName("overdrive") OVERDRIVE("Overdrive Guitar"),
    @SerialName("distortion") DISTORTION("Distortion Guitar");
    val raw: String get() = rawName(this)
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
enum class GuitarType(val displayName: String, val fretCount: Int, val generalMIDIProgram: Int, val defaultVoice: GuitarVoice, val maxBend: Double) {
    @SerialName("cleanElectric") CLEAN_ELECTRIC("Clean Electric Guitar", 22, 27, GuitarVoice.CLEAN, 3.0),
    @SerialName("overdriveElectric") OVERDRIVE_ELECTRIC("Overdrive Electric Guitar", 22, 29, GuitarVoice.OVERDRIVE, 3.0),
    @SerialName("distortionElectric") DISTORTION_ELECTRIC("Distortion Electric Guitar", 22, 30, GuitarVoice.DISTORTION, 3.0),
    @SerialName("acousticSteel") ACOUSTIC_STEEL("Acoustic Steel String", 20, 25, GuitarVoice.ACOUSTIC, 1.0),
    @SerialName("classicalNylon") CLASSICAL_NYLON("Classical Nylon Guitar", 19, 24, GuitarVoice.NYLON, 1.0);
    val raw: String get() = rawName(this)
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
data class TimeSignature(val beats: Int, val beatUnit: Int) {
    companion object {
        val FOUR_FOUR = TimeSignature(4, 4)
        val THREE_FOUR = TimeSignature(3, 4)
        val SIX_EIGHT = TimeSignature(6, 8)
        val TWO_FOUR = TimeSignature(2, 4)
        val presets = listOf(FOUR_FOUR, THREE_FOUR, SIX_EIGHT, TWO_FOUR)
    }
    val displayName: String get() = "$beats/$beatUnit"
    val isValid: Boolean get() = beatUnit in listOf(2, 4, 8, 16) && beats in 1..16
    val measureTicks: Int get() = beats * Ticks.WHOLE / beatUnit
    val isCompound: Boolean get() = beatUnit == 8 && beats % 3 == 0 && beats > 3
    val pulseTicks: Int get() = if (isCompound) Ticks.EIGHTH * 3 else Ticks.WHOLE / beatUnit
    val pulsesPerMeasure: Int get() = measureTicks / pulseTicks
}

@Serializable
enum class SectionKind(val displayName: String) {
    @SerialName("intro") INTRO("Intro"),
    @SerialName("verse") VERSE("Verse"),
    @SerialName("preChorus") PRE_CHORUS("Pre-Chorus"),
    @SerialName("chorus") CHORUS("Chorus"),
    @SerialName("bridge") BRIDGE("Bridge"),
    @SerialName("guitarSolo") GUITAR_SOLO("Guitar Solo"),
    @SerialName("outro") OUTRO("Outro");
    val raw: String get() = rawName(this)
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

@Serializable
data class SongSection(val id: String = newID(), val kind: SectionKind, val startBar: Int, val barCount: Int) {
    val endBar: Int get() = startBar + barCount
}

fun newID(): String = UUID.randomUUID().toString()

/** Guitar tuning. `openStrings` is ordered from the lowest string (6th) to the highest (1st). */
@Serializable
data class Tuning(val id: String, val name: String, val openStrings: List<Int>) {
    companion object {
        val STANDARD = Tuning("standard", "Standard EADGBE", listOf(40, 45, 50, 55, 59, 64))
        val DROP_D = Tuning("dropD", "Drop D", listOf(38, 45, 50, 55, 59, 64))
        val E_FLAT_STANDARD = Tuning("ebStandard", "Eb Standard", listOf(39, 44, 49, 54, 58, 63))
        val D_STANDARD = Tuning("dStandard", "D Standard", listOf(38, 43, 48, 53, 57, 62))
        val presets = listOf(STANDARD, DROP_D, E_FLAT_STANDARD, D_STANDARD)
        fun custom(openStrings: List<Int>) = Tuning("custom", "Custom " + openStrings.joinToString("") { PitchSpeller.name(it, false) }, openStrings)
    }
    val stringCount: Int get() = openStrings.size
    /** Open pitch of a guitar string number (1 = highest string ... 6 = lowest). */
    fun openPitch(string: Int): Int = openStrings[stringCount - string]
    val isValid: Boolean
        get() = openStrings.size == 6 && openStrings.all { it in 28..76 } && openStrings.zipWithNext().all { (a, b) -> a < b }
    val stringLabelsHighToLow: List<String> get() = openStrings.reversed().map { PitchSpeller.name(it, id == "ebStandard") }
}

/** Position on the fretboard. string 1 = highest; fret relative to the capo. */
@Serializable
data class FretPosition(val string: Int, val fret: Int)

@Serializable
enum class Technique(val displayName: String) {
    @SerialName("normal") NORMAL("Normal"),
    @SerialName("hammerOn") HAMMER_ON("Hammer-on"),
    @SerialName("pullOff") PULL_OFF("Pull-off"),
    @SerialName("slide") SLIDE("Slide"),
    @SerialName("bend") BEND("Bend"),
    @SerialName("vibrato") VIBRATO("Vibrato"),
    @SerialName("palmMute") PALM_MUTE("Palm Mute");
    val raw: String get() = rawName(this)
    val isLegatoFromPrevious: Boolean get() = this == HAMMER_ON || this == PULL_OFF || this == SLIDE
    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

/** One note of the monophonic guitar melody. Pitches are sounding MIDI pitches. */
@Serializable
data class NoteEvent(
    val id: String = newID(),
    val pitch: Int,
    /** Start in ticks from the beginning of the song. */
    val start: Int,
    val duration: Int,
    val velocity: Int = 90,
    val technique: Technique = Technique.NORMAL,
    val bendSemitones: Double? = null,
    val position: FretPosition? = null,
) {
    val end: Int get() = start + duration
}

/** What was recorded; it changes how pitch frames are turned into notes. */
@Serializable
enum class AudioSourceKind(val displayName: String) {
    @SerialName("guitar") GUITAR("Guitar (one note at a time)"),
    @SerialName("voice") VOICE("Voice / humming"),
    @SerialName("fullSong") FULL_SONG("Full band (lead line)");
    val raw: String get() = rawName(this)
}

@Serializable
sealed class GenerationSource {
    @Serializable @SerialName("cloudAI") data class CloudAI(val model: String) : GenerationSource()
    @Serializable @SerialName("localAlgorithmic") data class LocalAlgorithmic(val seed: Long) : GenerationSource()
    @Serializable @SerialName("manual") data object Manual : GenerationSource()
    @Serializable @SerialName("transcription") data class Transcription(val onDevice: Boolean, val input: AudioSourceKind) : GenerationSource()
    /** Opened from a sheet-music file (MusicXML or MIDI). */
    @Serializable @SerialName("imported") data class Imported(val format: SheetFormat) : GenerationSource()

    val label: String
        get() = when (this) {
            is CloudAI -> "Cloud AI · $model"
            is LocalAlgorithmic -> "Local Generator (offline, rule-based)"
            Manual -> "Manual"
            is Transcription -> if (onDevice) "Transcribed from audio (on-device)" else "Transcribed from audio (server)"
            is Imported -> "Imported sheet (${format.displayName})"
        }
    val shortLabel: String
        get() = when (this) {
            is CloudAI -> "Cloud AI"
            is LocalAlgorithmic -> "Local Generator"
            Manual -> "Manual"
            is Transcription -> "Transcribed"
            is Imported -> "Imported"
        }
    val isCloudAI: Boolean get() = this is CloudAI
    val isTranscription: Boolean get() = this is Transcription
}

/** The single source of truth for a song: notation, TAB, playback and exports derive from it. */
@Serializable
data class Composition(
    val id: String = newID(),
    val title: String,
    val genre: Genre,
    val mood: Mood,
    val style: MelodyStyle,
    val key: MusicKey,
    val scale: ScaleType,
    val tempo: Int,
    val timeSignature: TimeSignature,
    val barCount: Int,
    val difficulty: Difficulty,
    val guitarType: GuitarType,
    val tuning: Tuning,
    val capo: Int,
    val sections: List<SongSection>,
    /** Sorted by start, non-overlapping (monophonic). */
    val notes: List<NoteEvent>,
    val source: GenerationSource,
    val sourceDetail: String? = null,
    val createdAt: Long = System.currentTimeMillis(),
    /** The chord track: sorted by start, non-overlapping. Songs saved before it existed have none. */
    val chords: List<ChordEvent> = emptyList(),
) {
    val totalTicks: Int get() = barCount * timeSignature.measureTicks
    val maxFret: Int get() = minOf(guitarType.fretCount, difficulty.maxFret + 3)
    fun bar(ofTick: Int): Int = ofTick / timeSignature.measureTicks
    fun section(containingBar: Int): SongSection? = sections.firstOrNull { containingBar >= it.startBar && containingBar < it.endBar }
    fun indexOf(noteID: String): Int? = notes.indexOfFirst { it.id == noteID }.takeIf { it >= 0 }
    val secondsPerTick: Double get() = 60.0 / tempo / Ticks.PER_QUARTER
    fun sortedNotes(): List<NoteEvent> = notes.sortedBy { it.start }

    fun duplicated(newTitle: String? = null): Composition = copy(
        id = newID(),
        title = newTitle ?: "$title (Copy)",
        createdAt = System.currentTimeMillis(),
        notes = notes.map { it.copy(id = newID()) },
        sections = sections.map { it.copy(id = newID()) },
        chords = chords.map { it.copy(id = newID()) },
    )

    fun toJson(): String = FWordJson.encodeToString(serializer(), this)

    /** The note sounding at a tick, if any. */
    fun noteAt(tick: Int): NoteEvent? = notes.firstOrNull { it.start <= tick && tick < it.end }

    /** Notes that start inside the given bars (0-based, inclusive). */
    fun noteIDs(inBars: IntRange): List<String> {
        val a = inBars.first * timeSignature.measureTicks
        val b = (inBars.last + 1) * timeSignature.measureTicks
        return sortedNotes().filter { it.start in a until b }.map { it.id }
    }

    companion object {
        /** Bars a song may have. Generators keep to GenerationRequest.barRange; imported and edited songs may be longer. */
        val BAR_LIMIT = 1..512

        fun fromJson(s: String): Composition = FWordJson.decodeFromString(serializer(), s)

        /** An empty sheet to write in by hand, with the whole fretboard available. */
        fun blank(
            title: String = "Untitled", key: MusicKey = MusicKey(4, KeyMode.MINOR), scale: ScaleType? = null,
            tempo: Int = 100, timeSignature: TimeSignature = TimeSignature.FOUR_FOUR, bars: Int = 8,
            guitarType: GuitarType = GuitarType.CLEAN_ELECTRIC, tuning: Tuning = Tuning.STANDARD, capo: Int = 0,
        ) = Composition(
            title = title, genre = Genre.ROCK, mood = Mood.EMOTIONAL, style = MelodyStyle.MAIN_MELODY, key = key,
            scale = scale ?: if (key.mode == KeyMode.MINOR) ScaleType.MINOR else ScaleType.MAJOR,
            tempo = tempo.coerceIn(GenerationRequest.tempoRange), timeSignature = timeSignature,
            barCount = bars.coerceIn(1, BAR_LIMIT.last), difficulty = Difficulty.PROFESSIONAL, guitarType = guitarType,
            tuning = tuning, capo = capo, sections = emptyList(), notes = emptyList(), source = GenerationSource.Manual,
        )
    }
}

val FWordJson = kotlinx.serialization.json.Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = false
    classDiscriminator = "kind"
}

/** Everything the user chooses on the Generate screen. */
@Serializable
data class GenerationRequest(
    val genre: Genre = Genre.ROCK,
    val mood: Mood = Mood.EMOTIONAL,
    val style: MelodyStyle = MelodyStyle.EMOTIONAL_LEAD,
    val key: MusicKey = MusicKey(4, KeyMode.MINOR),
    val scale: ScaleType = ScaleType.MINOR,
    val tempo: Int = 96,
    val timeSignature: TimeSignature = TimeSignature.FOUR_FOUR,
    val bars: Int = 8,
    val difficulty: Difficulty = Difficulty.INTERMEDIATE,
    val guitarType: GuitarType = GuitarType.CLEAN_ELECTRIC,
    val tuning: Tuning = Tuning.STANDARD,
    val capo: Int = 0,
    val seed: Long? = null,
    /** Optional phrasing preset (null = the generator's own phrasing). */
    val influence: PlayerInfluence? = null,
    /** Chords from the chord pad; null = the generator picks them from the mood and style. */
    val chordProgression: ChordProgression? = null,
) {
    companion object {
        val tempoRange = 40..220
        val barRange = 1..64
    }

    class Problem(message: String) : IllegalArgumentException(message)

    fun validate() {
        if (tempo !in tempoRange) throw Problem("Tempo $tempo BPM is outside 40–220 BPM.")
        if (bars !in barRange) throw Problem("Length $bars bars is outside 1–64 bars.")
        if (!timeSignature.isValid) throw Problem("Unsupported time signature.")
        if (!tuning.isValid) throw Problem("The custom tuning must have 6 ascending strings.")
        if (capo !in 0..12) throw Problem("Capo $capo is outside 0–12.")
        chordProgression?.let { p ->
            if (p.symbols.size !in ChordProgression.lengthRange) throw Problem("A chord progression has 1–16 chords (this one has ${p.symbols.size}).")
            if (p.barsPerChord !in ChordProgression.barsPerChordRange) throw Problem("Each chord lasts 1–4 bars (not ${p.barsPerChord}).")
            p.symbols.firstOrNull { ChordInfo.of(it) == null }?.let { throw Problem("“$it” is not a chord symbol the app can read.") }
        }
    }
}

/** Deterministic random generator (SplitMix64) so a seed always gives the same melody. */
class SeededRandom(seed: Long) : kotlin.random.Random() {
    private var state: Long = seed + -0x61c8864680b583ebL
    fun nextLong64(): Long {
        state += -0x61c8864680b583ebL
        var z = state
        z = (z xor (z ushr 30)) * -0x40a7b892e31b1a47L
        z = (z xor (z ushr 27)) * -0x6b2fb644ecceee15L
        return z xor (z ushr 31)
    }
    override fun nextBits(bitCount: Int): Int = (nextLong64() ushr (64 - bitCount)).toInt()
    fun chance(p: Double): Boolean = nextDouble() < p
    fun <T> pick(items: List<T>): T = items[nextInt(items.size)]
    fun <T> weighted(items: List<Pair<T, Double>>): T {
        val total = items.sumOf { maxOf(0.0, it.second) }
        if (total <= 0) return items[0].first
        var r = nextDouble() * total
        for ((item, w) in items) {
            r -= maxOf(0.0, w)
            if (r < 0) return item
        }
        return items.last().first
    }
}
