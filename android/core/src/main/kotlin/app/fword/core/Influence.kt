// Port of FWordCore Generator/PlayerInfluence.swift.
package app.fword.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Phrasing presets for the local generator, each inspired by the general playing traits a
 * well-known guitarist is known for (note choice, rhythm, techniques). A preset changes how the
 * rule-based generator phrases a NEW melody; it does not contain, quote or imitate any actual
 * song, riff or solo, and the players named here have nothing to do with this app.
 */
@Serializable
enum class PlayerInfluence(val displayName: String, val inspiredBy: String, val traits: String, val suggested: Suggested) {
    @SerialName("bluesPopSoul") BLUES_POP_SOUL(
        "Blues-Pop Soul", "John Mayer",
        "Laid-back blues-pop phrasing: short vocal-like phrases with plenty of space, minor pentatonic mixed with the major third and sixth, half- and whole-step bends with wide vibrato, slides into notes.",
        Suggested(genre = Genre.BLUES, mood = Mood.EMOTIONAL, style = MelodyStyle.EMOTIONAL_LEAD, mode = KeyMode.MINOR, scale = ScaleType.MINOR_PENTATONIC, guitarType = GuitarType.CLEAN_ELECTRIC, tempo = 84),
    ),
    @SerialName("neoSoulLegato") NEO_SOUL_LEGATO(
        "Neo-Soul Legato", "Mateus Asato",
        "Neo-soul phrasing: syncopated sixteenths, hammer-on and pull-off flourishes, slides, chromatic approach notes and enclosures around chord tones, rests that let the groove breathe.",
        Suggested(genre = Genre.POP, mood = Mood.ROMANTIC, style = MelodyStyle.MAIN_MELODY, mode = KeyMode.MAJOR, scale = ScaleType.MAJOR_PENTATONIC, guitarType = GuitarType.CLEAN_ELECTRIC, tempo = 78),
    ),
    @SerialName("cascadingPentatonic") CASCADING_PENTATONIC(
        "Cascading Pentatonic", "Eric Johnson",
        "Fluid pentatonic cascades: fast sextuplet runs that tumble down across octaves in a smooth legato, singing sustained notes with vibrato between the runs.",
        Suggested(genre = Genre.ROCK, mood = Mood.ENERGETIC, style = MelodyStyle.GUITAR_SOLO, mode = KeyMode.MINOR, scale = ScaleType.MINOR_PENTATONIC, guitarType = GuitarType.OVERDRIVE_ELECTRIC, tempo = 112),
    ),
    @SerialName("progShred") PROG_SHRED(
        "Prog Shred", "John Petrucci",
        "Progressive-metal lead: alternate-picked sixteenth and sextuplet scale sequences in groups of four, harmonic or natural minor, wide range and leaps, long bent notes with vibrato at phrase ends.",
        Suggested(genre = Genre.METAL, mood = Mood.DARK, style = MelodyStyle.GUITAR_SOLO, mode = KeyMode.MINOR, scale = ScaleType.HARMONIC_MINOR, guitarType = GuitarType.DISTORTION_ELECTRIC, tempo = 120),
    ),
    @SerialName("jazzGospel") JAZZ_GOSPEL(
        "Jazz-Gospel Chromatic", "Jack Jezzro",
        "Smooth jazz-gospel lines: eighth-note triplets, chromatic enclosures (a note above, then a half step below the target), blue-note curls, warm sustained notes, few bends.",
        Suggested(genre = Genre.JAZZ, mood = Mood.PEACEFUL, style = MelodyStyle.MAIN_MELODY, mode = KeyMode.MAJOR, scale = ScaleType.MAJOR, guitarType = GuitarType.CLEAN_ELECTRIC, tempo = 88),
    ),
    @SerialName("psychedelicBlues") PSYCHEDELIC_BLUES(
        "Psychedelic Blues", "Jimi Hendrix",
        "Wild psychedelic blues: minor pentatonic with the flat fifth, big whole-step and step-and-a-half bends, wide vibrato, syncopated call-and-response phrases.",
        Suggested(genre = Genre.BLUES, mood = Mood.MYSTERIOUS, style = MelodyStyle.BLUES_LICKS, mode = KeyMode.MINOR, scale = ScaleType.MINOR_PENTATONIC, guitarType = GuitarType.OVERDRIVE_ELECTRIC, tempo = 92),
    ),
    @SerialName("modernBluesRock") MODERN_BLUES_ROCK(
        "Modern Blues-Rock", "Joe Bonamassa",
        "Modern blues-rock: fast repeating pentatonic patterns in sixteenths and sextuplets, the blue flat fifth, pull-offs, aggressive bends with vibrato.",
        Suggested(genre = Genre.BLUES, mood = Mood.ENERGETIC, style = MelodyStyle.GUITAR_SOLO, mode = KeyMode.MINOR, scale = ScaleType.BLUES, guitarType = GuitarType.OVERDRIVE_ELECTRIC, tempo = 100),
    ),
    @SerialName("classicBluesRock") CLASSIC_BLUES_ROCK(
        "Classic Blues-Rock", "Eric Clapton",
        "Classic blues-rock: singing minor pentatonic phrases with the major third and sixth mixed in, eighth notes and triplets, bends to chord tones, steady vibrato, room between phrases.",
        Suggested(genre = Genre.ROCK, mood = Mood.MELANCHOLIC, style = MelodyStyle.BLUES_LICKS, mode = KeyMode.MINOR, scale = ScaleType.MINOR_PENTATONIC, guitarType = GuitarType.OVERDRIVE_ELECTRIC, tempo = 90),
    );

    val raw: String get() = rawName(this)

    data class Suggested(val genre: Genre, val mood: Mood, val style: MelodyStyle, val mode: KeyMode, val scale: ScaleType, val guitarType: GuitarType, val tempo: Int)

    /** Applies the suggested settings to a request (key tonic, length, difficulty and tuning stay). */
    fun applySuggestions(request: GenerationRequest): GenerationRequest = request.copy(
        influence = this, genre = suggested.genre, mood = suggested.mood, style = suggested.style,
        key = MusicKey(request.key.tonic, suggested.mode), scale = suggested.scale, guitarType = suggested.guitarType, tempo = suggested.tempo,
    )

    companion object { fun fromRaw(s: String) = entries.firstOrNull { it.raw == s } }
}

/**
 * Numeric knobs the generator reads. The neutral profile (no influence) leaves every rule as it
 * was, so melodies without an influence are unchanged.
 */
internal class InfluenceProfile {
    /** Seven-note scale walked under a minor pentatonic choice (null = natural minor). */
    var minorParent: ScaleType? = null
    /** Extra pitch classes (semitones above the tonic) allowed as weak-beat passing tones. */
    var colorTones: List<Int> = emptyList()
    var densityShift = 0.0
    var leapShift = 0.0
    var amplitudeShift = 0.0
    var liftShift = 0
    /** Multiplies the weight of rhythm cells that start with a rest, and the phrase-end breath. */
    var space = 1.0
    /** Extra rhythm cells for a quarter-note pulse, with a weight multiplier each. */
    var extraCells: List<Pair<GenContext.Cell, Double>> = emptyList()
    /** Weight multiplier for existing cells made only of sixteenths or faster. */
    var fastBoost = 1.0
    /** Step pattern (in scale steps) for runs of sixteenths or faster; null = no run shaping. */
    var runPattern: List<Int>? = null
    /** Chance that a run goes down rather than following the contour. */
    var runDownBias = 0.0
    var approach: Double? = null
    var enclosure = 0.0
    var legato = 1.0
    var slide = 1.0
    var bend = 1.0
    var vibrato = 1.0
    var bendAmounts: List<Double>? = null
    /** Chance that a held note on the beat gets a cengkok mordent (note, neighbour, note). */
    var mordent = 0.0

    companion object {
        /**
         * Dangdut phrasing, used when the genre is Dangdut and no player influence is chosen:
         * harmonic minor (its augmented second between the sixth and the leading tone), cengkok
         * mordents and slides into held notes, half-step bends, a wide vibrato, and the pickup
         * figures (eighth + two sixteenths, triplets, off-beat entries) of an orkes Melayu melody.
         */
        fun dangdut(): InfluenceProfile {
            fun C(durations: List<Int>, minDifficulty: Difficulty) = GenContext.Cell(durations, minDifficulty)
            val p = InfluenceProfile()
            p.minorParent = ScaleType.HARMONIC_MINOR
            p.space = 1.2
            p.extraCells = listOf(C(listOf(24, 12, 12), Difficulty.INTERMEDIATE) to 1.4,
                C(listOf(16, 16, 16), Difficulty.INTERMEDIATE) to 1.0,
                C(listOf(-12, 12, 24), Difficulty.INTERMEDIATE) to 1.2,
                C(listOf(36, 12), Difficulty.INTERMEDIATE) to 1.0)
            p.legato = 1.3
            p.slide = 1.8
            p.bend = 0.8
            p.vibrato = 1.5
            p.bendAmounts = listOf(1.0, 1.0, 2.0)
            p.mordent = 0.35
            return p
        }

        fun of(influence: PlayerInfluence?, genre: Genre? = null): InfluenceProfile {
            val p = InfluenceProfile()
            if (influence == null) return if (genre == Genre.DANGDUT) dangdut() else p
            fun C(durations: List<Int>, minDifficulty: Difficulty) = GenContext.Cell(durations, minDifficulty)
            when (influence) {
                PlayerInfluence.BLUES_POP_SOUL -> {
                    p.minorParent = ScaleType.DORIAN
                    p.colorTones = listOf(4)
                    p.densityShift = -0.4
                    p.space = 2.2
                    p.extraCells = listOf(C(listOf(-12, 12, 24), Difficulty.INTERMEDIATE) to 1.2,
                        C(listOf(16, 16, 16), Difficulty.INTERMEDIATE) to 0.6)
                    p.approach = 0.12
                    p.slide = 1.6
                    p.bend = 1.5
                    p.vibrato = 1.4
                    p.bendAmounts = listOf(1.0, 2.0, 2.0)
                }
                PlayerInfluence.NEO_SOUL_LEGATO -> {
                    p.minorParent = ScaleType.DORIAN
                    p.colorTones = listOf(3)
                    p.densityShift = 0.1
                    p.leapShift = 0.08
                    p.space = 1.6
                    p.extraCells = listOf(C(listOf(-12, 12, 12, 12), Difficulty.INTERMEDIATE) to 1.4,
                        C(listOf(12, 24, 12), Difficulty.INTERMEDIATE) to 1.4,
                        C(listOf(6, 6, 12, 24), Difficulty.ADVANCED) to 1.2)
                    p.approach = 0.25
                    p.enclosure = 0.2
                    p.legato = 2.2
                    p.slide = 1.8
                    p.bend = 0.4
                    p.bendAmounts = listOf(1.0, 2.0)
                }
                PlayerInfluence.CASCADING_PENTATONIC -> {
                    p.densityShift = 0.5
                    p.amplitudeShift = 2.0
                    p.liftShift = 1
                    p.extraCells = listOf(C(listOf(8, 8, 8, 8, 8, 8), Difficulty.ADVANCED) to 2.5,
                        C(listOf(8, 8, 8, 24), Difficulty.INTERMEDIATE) to 1.6)
                    p.runPattern = listOf(-1, -1, -1, -1, -1, 3)
                    p.runDownBias = 0.85
                    p.legato = 1.8
                    p.vibrato = 1.3
                    p.bend = 0.7
                    p.bendAmounts = listOf(2.0, 1.0)
                }
                PlayerInfluence.PROG_SHRED -> {
                    p.densityShift = 0.8
                    p.leapShift = 0.1
                    p.amplitudeShift = 3.0
                    p.liftShift = 1
                    p.extraCells = listOf(C(listOf(8, 8, 8, 8, 8, 8), Difficulty.PROFESSIONAL) to 4.0,
                        C(listOf(12, 12, 12, 12), Difficulty.ADVANCED) to 1.0)
                    p.fastBoost = 1.8
                    p.runPattern = listOf(1, 1, 1, -2)
                    p.legato = 0.6
                    p.bend = 0.8
                    p.vibrato = 1.3
                    p.bendAmounts = listOf(2.0, 2.0, 1.0)
                }
                PlayerInfluence.JAZZ_GOSPEL -> {
                    p.minorParent = ScaleType.DORIAN
                    p.colorTones = listOf(3)
                    p.extraCells = listOf(C(listOf(16, 16, 16), Difficulty.INTERMEDIATE) to 2.0,
                        C(listOf(32, 16), Difficulty.INTERMEDIATE) to 1.6)
                    p.approach = 0.35
                    p.enclosure = 0.35
                    p.legato = 1.2
                    p.bend = 0.25
                    p.vibrato = 0.8
                    p.bendAmounts = listOf(1.0)
                }
                PlayerInfluence.PSYCHEDELIC_BLUES -> {
                    p.minorParent = ScaleType.DORIAN
                    p.colorTones = listOf(6)
                    p.leapShift = 0.06
                    p.space = 1.8
                    p.extraCells = listOf(C(listOf(-12, 12, 24), Difficulty.INTERMEDIATE) to 1.4,
                        C(listOf(36, 12), Difficulty.INTERMEDIATE) to 1.2)
                    p.approach = 0.15
                    p.slide = 1.4
                    p.bend = 1.5
                    p.vibrato = 1.5
                    p.bendAmounts = listOf(2.0, 3.0, 2.0, 1.0)
                }
                PlayerInfluence.MODERN_BLUES_ROCK -> {
                    p.minorParent = ScaleType.MINOR
                    p.colorTones = listOf(6)
                    p.densityShift = 0.6
                    p.extraCells = listOf(C(listOf(8, 8, 8, 8, 8, 8), Difficulty.ADVANCED) to 1.4,
                        C(listOf(12, 12, 12, 12), Difficulty.INTERMEDIATE) to 1.4)
                    p.runPattern = listOf(1, 1, -2)
                    p.legato = 1.5
                    p.bend = 1.6
                    p.vibrato = 1.3
                    p.bendAmounts = listOf(2.0, 2.0, 1.0)
                }
                PlayerInfluence.CLASSIC_BLUES_ROCK -> {
                    p.minorParent = ScaleType.DORIAN
                    p.colorTones = listOf(4)
                    p.densityShift = -0.2
                    p.space = 1.8
                    p.extraCells = listOf(C(listOf(16, 16, 16), Difficulty.INTERMEDIATE) to 1.4)
                    p.approach = 0.1
                    p.bend = 1.6
                    p.vibrato = 1.3
                    p.bendAmounts = listOf(2.0, 2.0, 1.0)
                }
            }
            return p
        }
    }
}
