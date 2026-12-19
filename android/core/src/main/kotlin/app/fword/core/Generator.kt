// Port of FWordCore Generator/LocalMelodyGenerator.swift.
package app.fword.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

data class GenerationResult(val composition: Composition, val warnings: List<String>)

/**
 * On-device, rule-based melody generator. It is NOT an AI model: music-theory rules (chord
 * progressions per mood, motif repetition and variation, contour shaping, rhythm vocabularies
 * per style and difficulty) plus a seeded random generator. The app labels it "Local Generator".
 */
class LocalMelodyGenerator {
    fun generate(request: GenerationRequest): GenerationResult {
        request.validate()
        val seed = request.seed ?: (kotlin.random.Random.nextLong(1, Long.MAX_VALUE))
        val rng = SeededRandom(seed)
        val ctx = GenContext(request)

        val sections = SectionPlanner.plan(request.bars, request.style)
        val chords = Harmony.chordsPerBar(request, sections, ctx.poolScale.type)

        val notes = mutableListOf<NoteEvent>()
        val motifs = mutableMapOf<SectionKind, Phrase>()
        var lastIndex = ctx.centerIndex
        for ((sIdx, section) in sections.withIndex()) {
            val phraseLen = ctx.phraseBars(section)
            var bar = section.startBar
            var phraseNo = 0
            var sectionA: Phrase? = null
            while (bar < section.endBar) {
                val len = min(phraseLen, section.endBar - bar)
                val isSectionEnd = bar + len >= section.endBar
                val isSongEnd = isSectionEnd && sIdx == sections.size - 1
                val barChords = chords.subList(bar, bar + len)
                val role = phraseNo % 4
                val a = sectionA ?: motifs[section.kind]
                val phrase = if (a != null && len == a.bars && role != 2) {
                    // A' is often a sequence: the motif restated one or two scale steps higher or lower.
                    val shift = if (role == 1 && rng.chance(0.45)) rng.pick(listOf(1, -1, 2)) else 0
                    ctx.vary(a, barChords, isSectionEnd, isSongEnd, if (role == 0) 0.15 else 0.5, rng, shift)
                } else {
                    ctx.makePhrase(len, barChords, section.kind, lastIndex, isSectionEnd, isSongEnd, rng)
                }
                if (sectionA == null) sectionA = phrase
                if (motifs[section.kind] == null) motifs[section.kind] = phrase
                val offset = bar * request.timeSignature.measureTicks
                for (e in phrase.events) if (!e.isRest) notes += NoteEvent(pitch = e.pitch, start = offset + e.start, duration = e.duration, velocity = 90)
                phrase.events.lastOrNull { !it.isRest }?.let { lastIndex = ctx.indexOfPitch(it.pitch) }
                bar += len
                phraseNo++
            }
        }

        notes.sortBy { it.start }
        ctx.applyApproachTones(notes, chords, rng)
        ctx.applyTechniques(notes, rng)
        ctx.applyOrnaments(notes, chords, rng)
        ctx.applyVelocities(notes, rng)

        var composition = Composition(
            title = TitleMaker.title(request.mood, rng),
            genre = request.genre, mood = request.mood, style = request.style, key = request.key, scale = request.scale,
            tempo = request.tempo, timeSignature = request.timeSignature, barCount = request.bars,
            difficulty = request.difficulty, guitarType = request.guitarType, tuning = request.tuning, capo = request.capo,
            sections = sections, notes = notes, source = GenerationSource.LocalAlgorithmic(seed),
            chords = ChordPad.mergeBars(chords.map { it.symbol }, request.timeSignature),
        )
        val mapped = FretboardMapper(composition).map(composition.notes, composition.secondsPerTick)
        composition = composition.copy(notes = mapped.notes)
        val warnings = mapped.warnings.filter { it.kind != MappingWarning.Kind.TECHNIQUE_REMOVED }.map { it.message }.toMutableList()
        val report = CompositionValidator().validate(composition)
        warnings += report.warnings.map { it.message }
        if (report.errors.isNotEmpty()) throw ValidationFailure(report.errors)
        return GenerationResult(composition, warnings)
    }

    companion object {
        /**
         * The chords a request will be generated over: the user's progression laid over the bars, or
         * the progression the generator picks for the mood and style ("Auto"). The chord pad shows this.
         */
        fun plannedChords(request: GenerationRequest): List<ChordEvent> {
            val r = request.copy(bars = request.bars.coerceIn(GenerationRequest.barRange))
            val sections = SectionPlanner.plan(r.bars, r.style)
            return ChordPad.mergeBars(Harmony.chordsPerBar(r, sections, r.scale).map { it.symbol }, r.timeSignature)
        }
    }
}

/** The chord of one bar as the generator uses it. */
internal class HarmonyBar(
    val symbol: String,
    val root: Int,
    /** Pitch classes (absolute, 0-11) the melody aims for on strong beats. */
    val tones: Set<Int>,
    /** Only for chords the user chose: the scale fitted to the chord. Null for the generator's own chords. */
    val chordScale: ChordScale?,
) {
    operator fun contains(pc: Int) = pc in tones
}

internal data class PhraseEvent(val start: Int, val duration: Int, val isRest: Boolean, var pitch: Int, val strong: Boolean)
internal data class Phrase(val bars: Int, val events: List<PhraseEvent>)

internal object SectionPlanner {
    fun plan(bars: Int, style: MelodyStyle): List<SongSection> {
        val soloLike = style == MelodyStyle.GUITAR_SOLO || style == MelodyStyle.BLUES_LICKS
        val middle = if (soloLike) SectionKind.GUITAR_SOLO else SectionKind.BRIDGE
        val spec: MutableList<Pair<SectionKind, Int>> = when {
            bars < 8 -> mutableListOf((if (soloLike) SectionKind.GUITAR_SOLO else SectionKind.VERSE) to bars)
            bars == 8 -> mutableListOf(SectionKind.VERSE to 4, (if (soloLike) SectionKind.GUITAR_SOLO else SectionKind.CHORUS) to 4)
            bars == 16 -> mutableListOf(SectionKind.INTRO to 2, SectionKind.VERSE to 4, SectionKind.PRE_CHORUS to 2, SectionKind.CHORUS to 4, middle to 2, SectionKind.OUTRO to 2)
            bars == 32 -> mutableListOf(SectionKind.INTRO to 4, SectionKind.VERSE to 8, SectionKind.PRE_CHORUS to 4, SectionKind.CHORUS to 8, middle to 4, SectionKind.OUTRO to 4)
            else -> {
                val edge = if (bars >= 12) 2 else 0
                var remaining = bars - edge * 2
                val out = if (edge > 0) mutableListOf(SectionKind.INTRO to edge) else mutableListOf()
                val cycle = listOf(SectionKind.VERSE, SectionKind.CHORUS, SectionKind.VERSE, SectionKind.CHORUS, middle, SectionKind.CHORUS)
                var i = 0
                while (remaining > 0) {
                    val len = if (remaining < 8) remaining else 4
                    out += cycle[i % cycle.size] to len
                    remaining -= len
                    i++
                }
                if (edge > 0) out += SectionKind.OUTRO to edge
                out
            }
        }
        var start = 0
        return spec.map { (kind, len) -> SongSection(kind = kind, startBar = start, barCount = len).also { start += len } }
    }
}

internal object Harmony {
    /** The chord for each bar. */
    fun chordsPerBar(request: GenerationRequest, sections: List<SongSection>, poolScale: ScaleType): List<HarmonyBar> {
        val tonic = request.key.tonic
        val prog = request.chordProgression
        if (prog != null && prog.symbols.isNotEmpty()) {
            val cache = ChordInfo.Cache()
            val span = maxOf(1, prog.barsPerChord)
            return (0 until request.bars).map { bar ->
                val symbol = prog.symbols[(bar / span) % prog.symbols.size]
                val info = cache.info(symbol) ?: return@map HarmonyBar(symbol, tonic, setOf(tonic), null)
                HarmonyBar(info.symbol, info.root, info.pitchClasses, ChordScale(info, request.key, poolScale))
            }
        }
        val blues = request.genre == Genre.BLUES || request.style == MelodyStyle.BLUES_LICKS
        val result = mutableListOf<HarmonyBar>()
        // The melody aims for root, 5th and b7: the blues lead plays both the minor and major 3rd.
        fun dominant(root: Int) = HarmonyBar(ChordSpelling.rootName(root, request.key) + "7", root, setOf(root, (root + 7) % 12, (root + 10) % 12), null)
        if (blues) {
            val twelveBar = intArrayOf(0, 5, 0, 0, 5, 5, 0, 0, 7, 5, 0, 7)
            for (bar in 0 until request.bars) result += dominant((tonic + twelveBar[bar % 12]) % 12)
            if (request.bars > 0) result[request.bars - 1] = dominant(tonic)
            return result
        }
        val diatonic = if (request.scale.intervals.size == 7) request.scale.intervals
        else if (request.key.mode == KeyMode.MAJOR) ScaleType.MAJOR.intervals else ScaleType.MINOR.intervals
        // In natural minor the dominant (V) borrows the raised seventh from harmonic minor, the
        // usual Western cadence (e.g. B major -> E minor), instead of a modal minor v. Dangdut
        // always cadences on a major V7, whatever minor scale is chosen.
        val dangdut = request.genre == Genre.DANGDUT
        val raisedSeventh = request.key.mode == KeyMode.MINOR && (request.scale == ScaleType.MINOR || dangdut)
        fun triad(degree: Int): HarmonyBar {
            val chord = setOf(diatonic[degree % 7], diatonic[(degree + 2) % 7], diatonic[(degree + 4) % 7]).map { (tonic + it) % 12 }.toMutableSet()
            if (raisedSeventh && degree % 7 == 4) { chord.remove((tonic + 10) % 12); chord.add((tonic + 11) % 12) }
            val root = (tonic + diatonic[degree % 7]) % 12
            // Dangdut's dominant is a seventh chord (E7 in A minor): the melody may land on its b7.
            val seventh = if (dangdut && degree % 7 == 4 && (root + 4) % 12 in chord) 10 else null
            if (seventh != null) chord.add((root + 10) % 12)
            val quality = ChordPad.qualitySuffix(if ((root + 4) % 12 in chord) 4 else 3,
                if ((root + 7) % 12 in chord) 7 else if ((root + 6) % 12 in chord) 6 else 8, seventh)
            return HarmonyBar(ChordSpelling.degreeName(root, degree % 7, request.key) + quality, root, chord, null)
        }
        val mode = request.key.mode
        var verse = if (mode == KeyMode.MAJOR) when (request.mood) {
            Mood.HAPPY -> listOf(0, 4, 5, 3)
            Mood.ROMANTIC -> listOf(0, 5, 3, 4)
            Mood.PEACEFUL -> listOf(0, 3, 0, 4)
            Mood.ENERGETIC -> listOf(0, 3, 4, 3)
            else -> listOf(0, 5, 3, 4)
        } else when (request.mood) {
            Mood.SAD -> listOf(0, 5, 2, 6)
            Mood.DARK -> listOf(0, 5, 6, 0)
            Mood.MELANCHOLIC -> listOf(0, 6, 5, 6)
            Mood.MYSTERIOUS -> listOf(0, 6, 5, 4)
            else -> listOf(0, 5, 3, 4)
        }
        var chorus = verse.drop(1) + verse.take(1)
        var bridge = if (mode == KeyMode.MAJOR) listOf(3, 4, 5, 4) else listOf(3, 4, 5, 6)
        if (dangdut) {
            // The dangdut / orkes Melayu cadence: i - iv - V7 - i (Am Dm E7 Am), the chorus opening
            // on iv, and a bridge from the sixth (F Am Dm E7 in A minor). III and vii are left
            // out: in harmonic minor they are augmented and diminished.
            verse = listOf(0, 3, 4, 0)
            chorus = listOf(3, 0, 4, 0)
            bridge = if (mode == KeyMode.MAJOR) listOf(5, 3, 4, 4) else listOf(5, 0, 3, 4)
        }
        val barsPerChord = if (request.style == MelodyStyle.AMBIENT_LEAD || request.genre == Genre.AMBIENT || request.genre == Genre.CINEMATIC) 2 else 1
        for (section in sections) {
            val prog = when (section.kind) {
                SectionKind.CHORUS, SectionKind.GUITAR_SOLO -> chorus
                SectionKind.BRIDGE, SectionKind.PRE_CHORUS -> bridge
                else -> verse
            }
            for (i in 0 until section.barCount) result += triad(prog[(i / barsPerChord) % prog.size])
        }
        if (sections.isNotEmpty() && sections.last().barCount > 0) result[result.size - 1] = triad(0)
        return result
    }
}

internal object TitleMaker {
    fun title(mood: Mood, rng: SeededRandom): String {
        val first = mapOf(
            Mood.SAD to listOf("Fading", "Empty", "Grey", "Lonely"), Mood.DARK to listOf("Shadow", "Iron", "Black", "Hollow"),
            Mood.ROMANTIC to listOf("Velvet", "Golden", "Tender", "Rose"), Mood.HAPPY to listOf("Bright", "Sunny", "Lucky", "Open"),
            Mood.MELANCHOLIC to listOf("Autumn", "Distant", "Faded", "Quiet"), Mood.EMOTIONAL to listOf("Burning", "Silent", "Broken", "Endless"),
            Mood.MYSTERIOUS to listOf("Hidden", "Secret", "Midnight", "Veiled"), Mood.ENERGETIC to listOf("Electric", "Wild", "Rapid", "Neon"),
            Mood.PEACEFUL to listOf("Still", "Gentle", "Morning", "Calm"),
        )
        val second = listOf("Echo", "River", "Sky", "Road", "Light", "Waves", "Line", "Heart", "Signal", "Horizon", "Ashes", "Bloom", "Tide", "Fire")
        return "${rng.pick(first[mood] ?: listOf("New"))} ${rng.pick(second)}"
    }
}

internal data class Slot(val start: Int, val duration: Int, val isRest: Boolean, val strong: Boolean)

internal class GenContext(val request: GenerationRequest) {
    /** Phrasing knobs from the chosen player influence (neutral when none is chosen). */
    val profile = InfluenceProfile.of(request.influence, request.genre)
    /** The scale the user chose. Strong beats, long notes and phrase endings stay in it. */
    val scale = Scale(request.key.tonic, request.scale)
    /**
     * The scale the melody walks through. For a pentatonic choice this is its parent seven-note
     * scale, so the in-between degrees can appear as short passing tones on weak beats; walking
     * only the five pentatonic notes step by step sounds East Asian.
     */
    val poolScale = Scale(request.key.tonic, when (request.scale) {
        ScaleType.MAJOR_PENTATONIC -> ScaleType.MAJOR
        ScaleType.MINOR_PENTATONIC -> profile.minorParent ?: ScaleType.MINOR
        else -> request.scale
    })
    val ts = request.timeSignature
    val pulse = if (ts.pulseTicks == 48 || ts.pulseTicks == 72) ts.pulseTicks else Ticks.EIGHTH
    val pool: List<Int>
    val centerIndex: Int
    val density: Double

    init {
        var (lo, hi) = when (request.difficulty) {
            Difficulty.BEGINNER -> 52 to 72
            Difficulty.INTERMEDIATE -> 50 to 79
            Difficulty.ADVANCED -> 47 to 84
            Difficulty.PROFESSIONAL -> 45 to 88
        }
        when (request.style) {
            MelodyStyle.MELODIC_RIFF -> { lo -= 6; hi -= 9 }
            MelodyStyle.AMBIENT_LEAD, MelodyStyle.EMOTIONAL_LEAD -> lo += 3
            MelodyStyle.GUITAR_SOLO -> hi += 2
            else -> {}
        }
        if (request.genre == Genre.METAL) { lo -= 3; hi -= 3 }
        val mapper = FretboardMapper(request.tuning, request.capo, min(request.guitarType.fretCount, request.difficulty.maxFret), request.difficulty)
        lo = max(lo, mapper.lowestPitch)
        hi = min(hi, mapper.highestPitch)
        if (hi - lo < 12) { hi = min(mapper.highestPitch, lo + 12); lo = max(mapper.lowestPitch, hi - 12) }
        var notes = poolScale.notes(lo..hi)
        if (notes.size < 5) notes = poolScale.notes(mapper.lowestPitch..mapper.highestPitch)
        if (profile.colorTones.isNotEmpty() && notes.isNotEmpty()) {
            // Colour tones (blue notes, the major third over minor, ...) join the walk as passing tones.
            val colours = profile.colorTones.map { mod12(it + request.key.tonic) }.toSet()
            val inPool = notes.toSet()
            notes = (notes.first()..notes.last()).filter { it in inPool || mod12(it) in colours }
        }
        pool = notes

        val target = lo + (hi - lo) * 2 / 5
        val tonic = request.key.tonic
        val tonics = notes.indices.filter { mod12(notes[it] - tonic) == 0 }
        centerIndex = tonics.minByOrNull { abs(notes[it] - target) } ?: (notes.size / 2)

        var d = 0.6 + 1.6 * request.mood.energy
        d += when (request.style) {
            MelodyStyle.GUITAR_SOLO -> 1.0
            MelodyStyle.BLUES_LICKS -> 0.5
            MelodyStyle.MELODIC_RIFF -> 0.7
            MelodyStyle.GUITAR_HOOK -> 0.2
            MelodyStyle.AMBIENT_LEAD -> -0.9
            MelodyStyle.EMOTIONAL_LEAD -> -0.3
            MelodyStyle.MAIN_MELODY -> 0.0
        }
        d += when (request.difficulty) {
            Difficulty.BEGINNER -> -0.6
            Difficulty.INTERMEDIATE -> 0.0
            Difficulty.ADVANCED -> 0.3
            Difficulty.PROFESSIONAL -> 0.6
        }
        d += (110 - request.tempo) / 120.0
        d += profile.densityShift
        density = min(4.0, max(0.5, d))
    }

    fun phraseBars(section: SongSection): Int = when (request.style) {
        MelodyStyle.GUITAR_HOOK, MelodyStyle.MELODIC_RIFF -> 1
        MelodyStyle.AMBIENT_LEAD -> min(4, section.barCount)
        else -> 2
    }

    fun indexOfPitch(p: Int): Int = pool.indices.minByOrNull { abs(pool[it] - p) } ?: centerIndex

    val hasPassingTones: Boolean get() = poolScale.type != scale.type || profile.colorTones.isNotEmpty()

    /** Whether a pool note belongs to the chosen scale (always true for seven-note scales). */
    fun isCore(idx: Int): Boolean = scale.contains(pool[idx])

    /** Moves a passing-tone index to the neighbouring scale note, preferring [dir]. */
    fun settle(index: Int, dir: Int): Int {
        val idx = min(pool.size - 1, max(0, index))
        if (isCore(idx)) return idx
        for (c in listOf(idx + dir, idx - dir)) if (c in pool.indices && isCore(c)) return c
        return nearest(pool.indices.filter { isCore(it) }, idx)
    }

    /**
     * Adjusts a pool pitch to the bar's chord when the chord borrows a note from outside the scale:
     * over a dominant with a raised seventh, the flat seventh becomes the leading tone and the flat
     * sixth (which would make an augmented second with it) drops to the fifth.
     */
    fun fit(pitch: Int, chord: HarmonyBar): Int {
        val tonic = request.key.tonic
        val leading = (tonic + 11) % 12
        if (leading in chord && !poolScale.contains(leading)) {
            when (mod12(pitch - tonic)) {
                10 -> return pitch + 1
                8 -> return pitch - 1
            }
        }
        // A chord the user chose may borrow notes from outside the key: use its version of the scale note.
        return chord.chordScale?.fit(pitch) ?: pitch
    }

    class Cell(val durations: List<Int>, val minDifficulty: Difficulty = Difficulty.BEGINNER, val styles: Set<MelodyStyle>? = null, val genres: Set<Genre>? = null) {
        val density: Double get() = durations.count { it > 0 }.toDouble()
    }

    fun cells(): List<Cell> = when (pulse) {
        72 -> listOf(Cell(listOf(72)), Cell(listOf(48, 24)), Cell(listOf(24, 48)), Cell(listOf(24, 24, 24)),
            Cell(listOf(-24, 24, 24)), Cell(listOf(36, 12, 24), Difficulty.INTERMEDIATE),
            Cell(listOf(12, 12, 24, 24), Difficulty.INTERMEDIATE), Cell(listOf(24, 12, 12, 24), Difficulty.INTERMEDIATE),
            Cell(listOf(12, 12, 12, 12, 24), Difficulty.ADVANCED))
        48 -> listOf(Cell(listOf(48)), Cell(listOf(24, 24)), Cell(listOf(-24, 24)),
            Cell(listOf(36, 12), Difficulty.INTERMEDIATE), Cell(listOf(12, 12, 24), Difficulty.INTERMEDIATE),
            Cell(listOf(24, 12, 12), Difficulty.INTERMEDIATE), Cell(listOf(12, 12, 12, 12), Difficulty.INTERMEDIATE),
            Cell(listOf(16, 16, 16), Difficulty.ADVANCED, genres = setOf(Genre.JAZZ, Genre.BLUES)),
            Cell(listOf(6, 6, 12, 24), Difficulty.PROFESSIONAL, styles = setOf(MelodyStyle.GUITAR_SOLO)))
        else -> listOf(Cell(listOf(24)), Cell(listOf(12, 12)), Cell(listOf(-12, 12)), Cell(listOf(6, 6, 12), Difficulty.ADVANCED))
    }

    fun makeRhythm(bars: Int, rng: SeededRandom): List<Slot> {
        val pulsesPerBar = max(1, ts.measureTicks / pulse)
        val extras = if (pulse == Ticks.QUARTER) profile.extraCells else emptyList()
        val candidates = cells().map { it to 1.0 } + extras
        val available = candidates.filter { (c, _) ->
            c.minDifficulty.rank <= request.difficulty.rank &&
                (c.styles == null || request.style in c.styles) &&
                (c.genres == null || request.genre in c.genres) &&
                !(request.difficulty == Difficulty.BEGINNER && request.tempo > 120 && c.durations.any { abs(it) < 24 })
        }
        val out = mutableListOf<Slot>()
        var t = 0
        val total = bars * ts.measureTicks
        for (b in 0 until bars) {
            val isLast = b == bars - 1
            val endPulses = if (isLast) (if (pulsesPerBar >= 4) 2 else 1) else 0
            var p = 0
            while (p < pulsesPerBar - endPulses) {
                val strong = p == 0 || (pulsesPerBar >= 4 && p == pulsesPerBar / 2)
                if (p + 1 < pulsesPerBar - endPulses && p % 2 == 0 && rng.chance(max(0.04, 0.35 - density * 0.1))) {
                    if (rng.chance(0.5)) out += Slot(t, pulse * 2, false, strong) else {
                        out += Slot(t, pulse + pulse / 2, false, strong); out += Slot(t + pulse + pulse / 2, pulse / 2, false, false)
                    }
                    t += pulse * 2; p += 2; continue
                }
                val cell = rng.weighted(available.map { (c, extra) ->
                    var w = exp(-abs(c.density - density) * 1.6) * extra
                    if ((c.durations.firstOrNull() ?: 0) < 0) w *= (if (request.style == MelodyStyle.GUITAR_HOOK) 1.6 else 0.6) * (if (strong) 0.4 else 1.0) * profile.space
                    if (request.style == MelodyStyle.MELODIC_RIFF && c.durations == listOf(12, 12, 24)) w *= 2
                    if (c.durations.size >= 4 && c.durations.all { it in 1..Ticks.SIXTEENTH }) w *= profile.fastBoost
                    c to w
                })
                var ct = t
                for ((i, d) in cell.durations.withIndex()) {
                    out += Slot(ct, abs(d), d < 0, strong && i == 0)
                    ct += abs(d)
                }
                t += pulse; p++
            }
            if (endPulses > 0) {
                val len = endPulses * pulse
                val breathe = rng.chance(min(0.8, (if (request.style == MelodyStyle.AMBIENT_LEAD) 0.2 else 0.35) * profile.space)) && endPulses >= 2
                if (breathe) {
                    out += Slot(t, len - pulse, false, true); out += Slot(t + len - pulse, pulse, true, false)
                } else {
                    out += Slot(t, len, false, true)
                }
                t += len
            }
        }
        check(t == total) { "rhythm must fill the phrase" }
        return out
    }

    fun chordIndices(chord: Set<Int>): List<Int> {
        val tones = pool.indices.filter { mod12(pool[it]) in chord }
        val core = tones.filter { isCore(it) }
        if (core.isNotEmpty()) return core
        if (tones.isNotEmpty()) return tones
        return pool.indices.filter { isCore(it) }.ifEmpty { pool.indices.toList() }
    }

    /** Pool notes that are tones of the bar's chord (after fitting the scale to the chord). */
    fun chordIndices(bar: HarmonyBar): List<Int> {
        val cs = bar.chordScale ?: return chordIndices(bar.tones)
        val tones = pool.indices.filter { mod12(cs.fit(pool[it])) in bar.tones }
        val core = tones.filter { isCore(it) }
        if (core.isNotEmpty()) return core
        if (tones.isNotEmpty()) return tones
        return chordIndices(bar.tones)
    }

    /** Where a phrase that ends a section lands: the tonic, or (over a chosen chord without the tonic) the chord's root. */
    fun endTargets(bar: HarmonyBar): List<Int> {
        if (bar.chordScale == null || request.key.tonic in bar.tones) return chordIndices(setOf(request.key.tonic))
        val roots = chordIndices(bar).filter { mod12(fit(pool[it], bar)) == bar.root }
        return roots.ifEmpty { chordIndices(bar) }
    }

    fun nearest(candidates: List<Int>, idx: Int): Int = candidates.minByOrNull { abs(it - idx) } ?: idx

    fun makePhrase(bars: Int, chords: List<HarmonyBar>, section: SectionKind, startIndex: Int, endsSection: Boolean, endsSong: Boolean, rng: SeededRandom): Phrase {
        val rhythm = makeRhythm(bars, rng)
        val noteCount = rhythm.count { !it.isRest }
        var idx = startIndex
        val lift = when (section) {
            SectionKind.CHORUS -> 3
            SectionKind.GUITAR_SOLO -> 4
            SectionKind.BRIDGE, SectionKind.PRE_CHORUS -> 2
            SectionKind.INTRO, SectionKind.OUTRO -> 0
            SectionKind.VERSE -> 1
        } + profile.liftShift
        val amplitude = (if (request.style == MelodyStyle.MELODIC_RIFF) 2 else if (request.style == MelodyStyle.GUITAR_SOLO) 6 else 4).toDouble() + profile.amplitudeShift
        val leapiness = when (request.difficulty) {
            Difficulty.BEGINNER -> 0.05
            Difficulty.INTERMEDIATE -> 0.12
            Difficulty.ADVANCED -> 0.2
            Difficulty.PROFESSIONAL -> 0.28
        } + (if (request.style == MelodyStyle.GUITAR_SOLO) 0.1 else 0.0) + profile.leapShift
        val repeatProb = if (request.style == MelodyStyle.MELODIC_RIFF || request.style == MelodyStyle.GUITAR_HOOK) 0.3 else 0.12
        val pedal = nearest(chordIndices(setOf(request.key.tonic)), max(0, centerIndex - 4))

        val events = mutableListOf<PhraseEvent>()
        var k = 0
        var resolveDir: Int? = null // set after a passing tone: continue by step in that direction
        // Run shaping (influences with a run pattern): consecutive sixteenths or faster follow the pattern.
        var runStep = 0
        var runSign = 1
        var previousDuration = Int.MAX_VALUE
        for (slot in rhythm) {
            if (slot.isRest) {
                events += PhraseEvent(slot.start, slot.duration, true, 0, slot.strong)
                previousDuration = Int.MAX_VALUE
                continue
            }
            val bar = min(chords.size - 1, slot.start / ts.measureTicks)
            val chord = chordIndices(chords[bar])
            val progress = if (noteCount > 1) k.toDouble() / (noteCount - 1) else 0.0
            val desired = (centerIndex + lift) + amplitude * sin(PI * progress)
            val dir = if (idx < desired) 1 else -1
            val isLastNote = k == noteCount - 1
            val prevIdx = idx
            val r = resolveDir
            val runPattern = profile.runPattern?.takeIf { k > 0 && slot.duration <= Ticks.SIXTEENTH }
            if (runPattern != null && previousDuration > Ticks.SIXTEENTH) {
                runStep = 0
                runSign = if (rng.chance(profile.runDownBias)) -1 else dir
            }

            if (r != null && !isLastNote) {
                idx = settle(idx + r, r)
            } else if (isLastNote) {
                val targets = if (endsSong || (endsSection && rng.chance(0.6))) endTargets(chords[bar]) else chord
                val moving = targets.filter { it != idx && abs(it - idx) <= 4 }
                idx = if (moving.isEmpty()) nearest(targets, idx) else nearest(moving, idx + dir)
            } else if (runPattern != null) {
                var next = idx + runPattern[runStep % runPattern.size] * runSign
                if (next !in pool.indices) {
                    runSign = -runSign
                    next = idx + runPattern[runStep % runPattern.size] * runSign
                }
                // Runs stay inside the chosen scale (no passing tones mid-run).
                idx = settle(next, if (next >= idx) 1 else -1)
                runStep++
            } else if (request.style == MelodyStyle.MELODIC_RIFF && !slot.strong && rng.chance(0.4)) {
                idx = pedal
            } else if (slot.strong && rng.chance(0.75)) {
                val cur = idx
                val near = chord.filter { abs(it - cur) <= 3 && (it != cur || rng.chance(repeatProb)) }
                idx = if (near.isEmpty()) nearest(chord, idx + dir) else rng.weighted(near.map { c ->
                    val towards = (c - cur) * dir > 0
                    c to ((if (towards) 2.2 else 1.0) / (1 + abs(c - cur) * 0.4))
                })
            } else {
                val move = rng.weighted(listOf(0 to repeatProb, 1 to 0.55, 2 to (0.15 + leapiness * 0.5), 3 to leapiness, 4 to leapiness * 0.5))
                val sign = if (rng.chance(0.68)) dir else -dir
                idx += move * sign
            }
            idx = min(pool.size - 1, max(0, idx))
            resolveDir = null
            if (!isCore(idx)) {
                // A note outside the chosen scale only as a short, stepwise passing tone on a weak beat.
                val passing = k > 0 && !slot.strong && !isLastNote && slot.duration <= Ticks.QUARTER && abs(idx - prevIdx) == 1
                if (passing) resolveDir = idx - prevIdx else idx = settle(idx, dir)
            }
            events += PhraseEvent(slot.start, slot.duration, false, fit(pool[idx], chords[bar]), slot.strong)
            previousDuration = slot.duration
            k++
        }
        return Phrase(bars, events)
    }

    fun vary(base: Phrase, chords: List<HarmonyBar>, endsSection: Boolean, endsSong: Boolean, amount: Double, rng: SeededRandom, shift: Int = 0): Phrase {
        val events = base.events.map { it.copy() }
        val noteIdx = events.indices.filter { !events[it].isRest }
        val tailStart = (noteIdx.size * (1 - amount)).toInt()
        var prevIdx: Int? = null
        for ((n, i) in noteIdx.withIndex()) {
            val bar = min(chords.size - 1, events[i].start / ts.measureTicks)
            val chord = chordIndices(chords[bar])
            var idx = indexOfPitch(events[i].pitch) + shift
            if (n >= tailStart && n < noteIdx.size - 1 && !events[i].strong) idx += rng.pick(listOf(-2, -1, 1, 1, 2))
            if (events[i].strong && idx !in chord) {
                val c = nearest(chord, idx)
                if (abs(c - idx) <= 2) idx = c
            }
            if (n == noteIdx.size - 1) {
                idx = if (endsSong || endsSection) nearest(endTargets(chords[bar]), idx) else nearest(chord, idx)
            }
            idx = min(pool.size - 1, max(0, idx))
            if (!isCore(idx)) {
                val last = prevIdx ?: idx
                val passing = !events[i].strong && n < noteIdx.size - 1 && events[i].duration <= Ticks.QUARTER && abs(idx - last) == 1
                if (!passing) idx = settle(idx, if (idx >= last) 1 else -1)
            }
            prevIdx = idx
            events[i].pitch = fit(pool[idx], chords[bar])
        }
        return Phrase(base.bars, events)
    }

    /**
     * Chromatic approach: a short off-beat note a whole step or minor third below a chord tone on the
     * next beat becomes the semitone below it (a common pop/rock/jazz/blues lead device).
     */
    fun applyApproachTones(notes: MutableList<NoteEvent>, chords: List<HarmonyBar>, rng: SeededRandom) {
        if (request.difficulty == Difficulty.BEGINNER || notes.size < 2 || chords.isEmpty()) return
        if (profile.enclosure > 0) applyEnclosures(notes, chords, rng)
        val p = profile.approach ?: when (request.genre) {
            Genre.JAZZ, Genre.BLUES -> 0.3
            Genre.POP, Genre.ROCK, Genre.ALTERNATIVE_ROCK, Genre.INDIE, Genre.METAL -> 0.1
            else -> 0.05
        }
        for (i in 1 until notes.size) {
            val prev = notes[i - 1]; val cur = notes[i]
            if (cur.start % ts.pulseTicks != 0 || prev.start % ts.pulseTicks == 0 || prev.end != cur.start ||
                prev.duration > Ticks.EIGHTH || (cur.pitch - prev.pitch) !in 2..3) continue
            val chord = chords[min(chords.size - 1, cur.start / ts.measureTicks)]
            if (mod12(cur.pitch) !in chord || !rng.chance(p)) continue
            if (i >= 2 && notes[i - 2].pitch == cur.pitch - 1) continue
            // Over a chord the user chose, the approach note must not bring back a note that chord changes.
            val under = chords[min(chords.size - 1, prev.start / ts.measureTicks)]
            if (under.chordScale?.alterations?.containsKey(mod12(cur.pitch - 1)) == true) continue
            notes[i - 1] = prev.copy(pitch = cur.pitch - 1)
        }
    }

    /**
     * Enclosure: two short off-beat notes before a chord tone on the beat become the scale note above
     * the target and then the semitone below it (a jazz / gospel / neo-soul device).
     */
    fun applyEnclosures(notes: MutableList<NoteEvent>, chords: List<HarmonyBar>, rng: SeededRandom) {
        if (notes.size <= 2) return
        for (i in 2 until notes.size) {
            val a = notes[i - 2]; val b = notes[i - 1]; val cur = notes[i]
            if (cur.start % ts.pulseTicks != 0 || b.start % ts.pulseTicks == 0 || a.end != b.start || b.end != cur.start ||
                a.duration > Ticks.EIGHTH || b.duration > Ticks.EIGHTH || a.technique != Technique.NORMAL || b.technique != Technique.NORMAL) continue
            val chord = chords[min(chords.size - 1, cur.start / ts.measureTicks)]
            if (mod12(cur.pitch) !in chord || !rng.chance(profile.enclosure)) continue
            val under = chords[min(chords.size - 1, a.start / ts.measureTicks)]
            val above = listOf(cur.pitch + 1, cur.pitch + 2).firstOrNull {
                scale.contains(it) && chord.chordScale?.alterations?.containsKey(mod12(it)) != true &&
                    under.chordScale?.alterations?.containsKey(mod12(it)) != true
            } ?: continue
            if (under.chordScale?.alterations?.containsKey(mod12(cur.pitch - 1)) == true) continue
            notes[i - 2] = a.copy(pitch = above)
            notes[i - 1] = b.copy(pitch = cur.pitch - 1)
        }
    }

    fun applyTechniques(notes: MutableList<NoteEvent>, rng: SeededRandom) {
        val electric = request.guitarType in listOf(GuitarType.CLEAN_ELECTRIC, GuitarType.OVERDRIVE_ELECTRIC, GuitarType.DISTORTION_ELECTRIC)
        val leadStyle = request.style in listOf(MelodyStyle.GUITAR_SOLO, MelodyStyle.BLUES_LICKS, MelodyStyle.EMOTIONAL_LEAD)
        val diffScale = when (request.difficulty) {
            Difficulty.BEGINNER -> 0.25
            Difficulty.INTERMEDIATE -> 0.7
            Difficulty.ADVANCED -> 1.0
            Difficulty.PROFESSIONAL -> 1.2
        }
        val legatoP = min(0.9, (if (leadStyle) 0.35 else 0.15) * diffScale * profile.legato)
        val slideP = min(0.9, (if (leadStyle) 0.22 else 0.1) * diffScale * profile.slide)
        val bendP = if (request.guitarType == GuitarType.CLASSICAL_NYLON || request.difficulty == Difficulty.BEGINNER) 0.0
        else min(0.9, (if (electric) (if (leadStyle || request.genre in listOf(Genre.ROCK, Genre.BLUES, Genre.METAL, Genre.ALTERNATIVE_ROCK)) 0.3 else 0.12) else 0.08) * diffScale * profile.bend)
        val vibratoP = min(0.95, (if (electric) 0.6 else 0.35) * (if (request.difficulty == Difficulty.BEGINNER) 0.4 else 1.0) * profile.vibrato)
        val pmP = if (request.style == MelodyStyle.MELODIC_RIFF || request.genre == Genre.METAL) 0.75 else if (request.genre == Genre.ROCK) 0.2 else 0.0
        val bendAmounts = if (electric) (profile.bendAmounts ?: listOf(2.0, 2.0, 1.0)).filter { it <= request.guitarType.maxBend } else listOf(1.0)

        for (i in notes.indices) {
            val n = notes[i]
            val prev = if (i > 0) notes[i - 1] else null
            val contiguous = prev?.let { n.start - it.end <= 0 } ?: false
            val interval = prev?.let { n.pitch - it.pitch } ?: 0
            if (contiguous && n.duration <= Ticks.EIGHTH && interval in 1..3 && rng.chance(legatoP)) {
                notes[i] = n.copy(technique = Technique.HAMMER_ON)
            } else if (contiguous && n.duration <= Ticks.EIGHTH && interval in -3..-1 && rng.chance(legatoP)) {
                notes[i] = n.copy(technique = Technique.PULL_OFF)
            } else if (contiguous && abs(interval) in 2..5 && rng.chance(slideP)) {
                notes[i] = n.copy(technique = Technique.SLIDE)
            } else if (n.duration >= Ticks.EIGHTH && rng.chance(bendP)) {
                for (amount in bendAmounts) {
                    val fretted = n.pitch - amount.toInt()
                    if (scale.contains(fretted) || request.scale == ScaleType.BLUES) {
                        notes[i] = n.copy(pitch = fretted, technique = Technique.BEND, bendSemitones = amount)
                        break
                    }
                }
            } else if (n.duration >= Ticks.QUARTER && rng.chance(vibratoP)) {
                notes[i] = n.copy(technique = Technique.VIBRATO)
            } else if (n.pitch < 55 && n.duration <= Ticks.EIGHTH && rng.chance(pmP)) {
                notes[i] = n.copy(technique = Technique.PALM_MUTE)
            }
        }
    }

    /**
     * Cengkok-style mordent (dangdut): a held note on the beat becomes the note, a quick scale
     * neighbour and the note again (sixteenth, sixteenth, the rest of its length), played as a
     * hammer-on and pull-off on one string. Only genres whose profile asks for it.
     */
    fun applyOrnaments(notes: MutableList<NoteEvent>, chords: List<HarmonyBar>, rng: SeededRandom) {
        val p = profile.mordent * when (request.difficulty) {
            Difficulty.BEGINNER -> 0.0
            Difficulty.INTERMEDIATE -> 0.6
            Difficulty.ADVANCED -> 1.0
            Difficulty.PROFESSIONAL -> 1.2
        }
        if (p <= 0 || chords.isEmpty()) return
        val out = ArrayList<NoteEvent>(notes.size + 8)
        for ((i, n) in notes.withIndex()) {
            val next = notes.getOrNull(i + 1)
            if (!(n.duration >= Ticks.QUARTER && n.start % ts.pulseTicks == 0 && n.bendSemitones == null &&
                    (n.technique == Technique.NORMAL || n.technique == Technique.VIBRATO) && (next == null || next.start >= n.end) &&
                    rng.chance(p))) { out += n; continue }
            val chord = chords[min(chords.size - 1, n.start / ts.measureTicks)]
            val idx = indexOfPitch(n.pitch)
            val up = rng.chance(0.7)
            val candidates = (if (up) listOf(idx + 1, idx - 1) else listOf(idx - 1, idx + 1)).filter { it in pool.indices && isCore(it) }
            val neighbour = candidates.map { fit(pool[it], chord) }.firstOrNull {
                it != n.pitch && abs(it - n.pitch) <= 3 && chord.chordScale?.alterations?.containsKey(mod12(it)) != true
            }
            if (neighbour == null) { out += n; continue }
            val upward = neighbour > n.pitch
            out += NoteEvent(pitch = n.pitch, start = n.start, duration = Ticks.SIXTEENTH, velocity = n.velocity)
            out += NoteEvent(pitch = neighbour, start = n.start + Ticks.SIXTEENTH, duration = Ticks.SIXTEENTH, velocity = n.velocity,
                technique = if (upward) Technique.HAMMER_ON else Technique.PULL_OFF)
            out += NoteEvent(pitch = n.pitch, start = n.start + 2 * Ticks.SIXTEENTH, duration = n.duration - 2 * Ticks.SIXTEENTH,
                velocity = n.velocity, technique = if (upward) Technique.PULL_OFF else Technique.HAMMER_ON)
        }
        notes.clear()
        notes.addAll(out)
    }

    fun applyVelocities(notes: MutableList<NoteEvent>, rng: SeededRandom) {
        val base = 62.0 + 36.0 * request.mood.energy
        for (i in notes.indices) {
            val posInBar = notes[i].start % ts.measureTicks
            var v = base
            v += if (posInBar == 0) 10.0 else if (posInBar % ts.pulseTicks == 0) 4.0 else -6.0
            if (notes[i].technique == Technique.HAMMER_ON || notes[i].technique == Technique.PULL_OFF) v -= 10
            if (notes[i].technique == Technique.PALM_MUTE) v -= 4
            v += rng.nextInt(-5, 6)
            notes[i] = notes[i].copy(velocity = min(127.0, max(30.0, v)).toInt())
        }
    }
}
