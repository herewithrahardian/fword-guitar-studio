// Port of FWordCore Fretboard/FretboardMapper.swift and Validation/CompositionValidator.swift.
package app.fword.core

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

data class MappingWarning(val kind: Kind, val noteID: String, val message: String) {
    enum class Kind { OUT_OF_RANGE, TRANSPOSED_OCTAVE, FAST_POSITION_SHIFT, TECHNIQUE_REMOVED }
}

/**
 * Converts sounding MIDI pitches into realistic string/fret positions with a Viterbi search over
 * (position, hand anchor) states: stay in one hand position, avoid long shifts in fast passages,
 * keep legato on one string, no bends/vibrato on open strings, stay low for beginners and in the
 * middle of the neck for advanced players.
 */
class FretboardMapper(val tuning: Tuning, capo: Int, val maxFret: Int, val difficulty: Difficulty) {
    val capo: Int = capo.coerceIn(0, 12)

    constructor(c: Composition) : this(c.tuning, c.capo, c.maxFret, c.difficulty)

    val maxRelativeFret: Int get() = max(0, maxFret - capo)
    val lowestPitch: Int get() = (tuning.openStrings.minOrNull() ?: 40) + capo
    val highestPitch: Int get() = (tuning.openStrings.maxOrNull() ?: 64) + maxFret
    val playableRange: IntRange get() = lowestPitch..highestPitch

    fun pitchOf(p: FretPosition): Int = tuning.openPitch(p.string) + capo + p.fret

    fun candidates(pitch: Int): List<FretPosition> = (1..tuning.stringCount).mapNotNull { s ->
        val fret = pitch - tuning.openPitch(s) - capo
        if (fret in 0..maxRelativeFret) FretPosition(s, fret) else null
    }

    fun isPlayable(pitch: Int) = candidates(pitch).isNotEmpty()

    /** True when the position exists on this guitar and produces the pitch. */
    fun isValid(position: FretPosition, pitch: Int): Boolean =
        position.string in 1..tuning.stringCount && position.fret in 0..maxRelativeFret && pitchOf(position) == pitch

    fun foldIntoRange(pitch: Int): Int {
        var p = pitch
        while (p < lowestPitch) p += 12
        while (p > highestPitch) p -= 12
        return if (isPlayable(p)) p else pitch
    }

    data class Result(val notes: List<NoteEvent>, val warnings: List<MappingWarning>)

    private data class State(val pos: FretPosition, val anchor: Int)

    /**
     * Assigns positions to all notes. With [keepingValidPositions], a note whose position already
     * produces its pitch keeps it (a fingering from a TAB file or chosen by the user).
     */
    fun map(input: List<NoteEvent>, secondsPerTick: Double, keepingValidPositions: Boolean = false): Result {
        val notes = input.sortedBy { it.start }.toMutableList()
        val warnings = mutableListOf<MappingWarning>()
        for (i in notes.indices) {
            if (isPlayable(notes[i].pitch)) continue
            val folded = foldIntoRange(notes[i].pitch)
            if (folded != notes[i].pitch && isPlayable(folded)) {
                warnings += MappingWarning(MappingWarning.Kind.TRANSPOSED_OCTAVE, notes[i].id,
                    "${PitchSpeller.nameMidi(notes[i].pitch)} is outside the guitar range for this tuning; moved to ${PitchSpeller.nameMidi(folded)}.")
                notes[i] = notes[i].copy(pitch = folded)
            }
        }
        for (n in notes.filter { !isPlayable(it.pitch) }) {
            warnings += MappingWarning(MappingWarning.Kind.OUT_OF_RANGE, n.id, "${PitchSpeller.nameMidi(n.pitch)} cannot be played with this tuning and capo; note removed.")
        }
        notes.removeAll { !isPlayable(it.pitch) }
        if (notes.isEmpty()) return Result(emptyList(), warnings)

        fun fixedOrCandidates(i: Int): List<FretPosition> {
            val p = notes[i].position
            return if (keepingValidPositions && p != null && isValid(p, notes[i].pitch)) listOf(p) else candidates(notes[i].pitch)
        }
        fun states(i: Int, previous: List<State>?): List<State> {
            val out = mutableListOf<State>()
            for (c in fixedOrCandidates(i)) {
                if (c.fret == 0) {
                    val anchors = (previous ?: emptyList()).map { it.anchor }.toSortedSet()
                    for (a in if (anchors.isEmpty()) listOf(1) else anchors.toList()) out += State(c, a)
                } else {
                    for (a in max(1, c.fret - 3)..c.fret) out += State(c, a)
                }
            }
            return out
        }
        val columns = mutableListOf(states(0, null))
        val cost = mutableListOf(columns[0].map { positionCost(it.pos, notes[0]) + fingerCost(it.pos, it.anchor) }.toDoubleArray())
        val back = mutableListOf(IntArray(columns[0].size) { -1 })
        for (i in 1 until notes.size) {
            val gapSeconds = max(1, notes[i].start - notes[i - 1].start) * secondsPerTick
            val col = states(i, columns[i - 1])
            val row = DoubleArray(col.size)
            val brow = IntArray(col.size)
            val prevCol = columns[i - 1]
            val prevCost = cost[i - 1]
            for ((k, st) in col.withIndex()) {
                var best = Double.POSITIVE_INFINITY
                var bestJ = 0
                for (j in prevCol.indices) {
                    val p = prevCol[j]
                    val v = prevCost[j] + anchorTransitionCost(p.pos, p.anchor, st.pos, st.anchor, notes[i - 1], notes[i], gapSeconds)
                    if (v < best) { best = v; bestJ = j }
                }
                row[k] = best + positionCost(st.pos, notes[i]) + fingerCost(st.pos, st.anchor)
                brow[k] = bestJ
            }
            columns += col
            cost += row
            back += brow
        }
        val last = cost[notes.size - 1]
        var idx = last.indices.minBy { last[it] }
        for (i in notes.size - 1 downTo 0) {
            notes[i] = notes[i].copy(position = columns[i][idx].pos)
            if (i > 0) idx = back[i][idx]
        }
        warnings += enforceTechniques(notes)
        warnings += fastShiftWarnings(notes, secondsPerTick)
        return Result(notes, warnings)
    }

    fun bestPosition(note: NoteEvent, previous: NoteEvent?, next: NoteEvent?, secondsPerTick: Double): FretPosition? =
        candidates(note.pitch).minByOrNull { localCost(it, note, previous, next, secondsPerTick) }

    private fun localCost(c: FretPosition, note: NoteEvent, previous: NoteEvent?, next: NoteEvent?, secondsPerTick: Double): Double {
        var v = positionCost(c, note)
        val pp = previous?.position
        if (previous != null && pp != null) v += transitionCost(pp, c, previous, note, max(1, note.start - previous.start) * secondsPerTick)
        val np = next?.position
        if (next != null && np != null) v += transitionCost(c, np, note, next, max(1, next.start - note.start) * secondsPerTick)
        return v
    }

    internal fun fingerCost(c: FretPosition, anchor: Int): Double = if (c.fret == 0) 0.0 else (c.fret - anchor) * 0.06

    internal fun anchorTransitionCost(p: FretPosition, a1: Int, c: FretPosition, a2: Int, prev: NoteEvent, cur: NoteEvent, gapSeconds: Double): Double {
        var v = 0.0
        val speed = min(4.0, max(0.5, 0.25 / gapSeconds))
        v += legatoPenalty(p, c, cur)
        val shift = abs(a2 - a1)
        if (shift > 0) {
            var shiftCost = (1.0 + shift * 0.45) * speed
            if (cur.technique == Technique.SLIDE && p.string == c.string) shiftCost *= 0.4
            v += shiftCost
        }
        val s = abs(p.string - c.string).toDouble()
        v += s * 0.25 + max(0.0, s - 2) * 0.8 * speed
        if (p.fret == 0 || c.fret == 0) v += 0.15
        return v
    }

    private fun legatoPenalty(p: FretPosition, c: FretPosition, cur: NoteEvent): Double {
        if (!cur.technique.isLegatoFromPrevious) return 0.0
        var v = 0.0
        if (p.string != c.string) v += 30
        if (cur.technique == Technique.HAMMER_ON && c.fret <= p.fret) v += 30
        if (cur.technique == Technique.PULL_OFF && (c.fret >= p.fret || p.fret == 0)) v += 30
        if (cur.technique == Technique.SLIDE && (c.fret == p.fret || c.fret == 0 || p.fret == 0)) v += 30
        return v
    }

    internal fun positionCost(c: FretPosition, note: NoteEvent): Double {
        var v = 0.0
        val absFret = c.fret + capo
        if (c.fret == 0) {
            if (note.technique == Technique.BEND || note.technique == Technique.VIBRATO) v += 50
            v += if (difficulty == Difficulty.BEGINNER) -0.4 else 0.35
        } else {
            v += when (difficulty) {
                Difficulty.BEGINNER -> absFret * 0.25
                Difficulty.INTERMEDIATE -> max(0, absFret - 9) * 0.25
                Difficulty.ADVANCED, Difficulty.PROFESSIONAL ->
                    max(0, absFret - 15) * 0.2 + (max(0, HOME_LOW - c.fret) + max(0, c.fret - HOME_HIGH)) * 0.05
            }
        }
        // Beginner and intermediate parts lean towards the nut.
        if (difficulty < Difficulty.ADVANCED) v += c.fret * 0.01
        return v
    }

    internal fun transitionCost(p: FretPosition, c: FretPosition, prev: NoteEvent, cur: NoteEvent, gapSeconds: Double): Double {
        var v = legatoPenalty(p, c, cur)
        val speed = min(4.0, max(0.5, 0.25 / gapSeconds))
        if (p.fret > 0 && c.fret > 0) {
            val d = abs(p.fret - c.fret).toDouble()
            v += (max(0.0, d - 3) * 1.2 + d * 0.12) * speed
        } else {
            v += 0.2
        }
        val s = abs(p.string - c.string).toDouble()
        v += s * 0.3 + max(0.0, s - 2) * 0.8 * speed
        return v
    }

    internal fun enforceTechniques(notes: MutableList<NoteEvent>): List<MappingWarning> {
        val warnings = mutableListOf<MappingWarning>()
        for (i in notes.indices) {
            val pos = notes[i].position ?: continue
            val t = notes[i].technique
            var ok = true
            if (t.isLegatoFromPrevious) {
                val pp = if (i > 0) notes[i - 1].position else null
                if (i == 0 || pp == null) ok = false else {
                    val contiguous = notes[i].start - notes[i - 1].end <= Ticks.SIXTEENTH / 2
                    val sameString = pp.string == pos.string
                    ok = when (t) {
                        Technique.HAMMER_ON -> contiguous && sameString && pos.fret > pp.fret
                        Technique.PULL_OFF -> contiguous && sameString && pos.fret < pp.fret && pp.fret > 0
                        Technique.SLIDE -> contiguous && sameString && pos.fret != pp.fret && pos.fret > 0 && pp.fret > 0
                        else -> true
                    }
                }
            }
            if ((t == Technique.BEND || t == Technique.VIBRATO) && pos.fret == 0) ok = false
            if (!ok) {
                warnings += MappingWarning(MappingWarning.Kind.TECHNIQUE_REMOVED, notes[i].id,
                    "${t.displayName} is not playable at string ${pos.string} fret ${pos.fret}; changed to normal.")
                notes[i] = notes[i].copy(technique = Technique.NORMAL, bendSemitones = null)
            }
        }
        return warnings
    }

    internal fun fastShiftWarnings(notes: List<NoteEvent>, secondsPerTick: Double): List<MappingWarning> {
        val w = mutableListOf<MappingWarning>()
        for (i in 1 until notes.size) {
            val a = notes[i - 1].position ?: continue
            val b = notes[i].position ?: continue
            if (a.fret <= 0 || b.fret <= 0) continue
            val gap = (notes[i].start - notes[i - 1].start) * secondsPerTick
            if (abs(a.fret - b.fret) >= 8 && gap < 0.15) {
                w += MappingWarning(MappingWarning.Kind.FAST_POSITION_SHIFT, notes[i].id, "Fast shift of ${abs(a.fret - b.fret)} frets in ${(gap * 1000).toInt()} ms.")
            }
        }
        return w
    }

    companion object {
        /**
         * Frets (above the capo) where experienced players keep their hand: a mild cost outside
         * them for advanced and professional parts. Set on GuitarSet's players 00-02, it raised the
         * share of notes put on the player's own string from 59 % to 68 % (62 % to 68 % for players
         * 03-05, not used to set it; see eval/guitarset and the Swift FretboardMapper).
         */
        const val HOME_LOW = 3
        const val HOME_HIGH = 9
    }
}

data class ValidationIssue(val severity: Severity, val code: String, val message: String, val noteID: String? = null) {
    enum class Severity { ERROR, WARNING }
    override fun toString() = "[${severity.name.lowercase()}] $code: $message"
}

data class ValidationReport(val issues: List<ValidationIssue>) {
    val errors get() = issues.filter { it.severity == ValidationIssue.Severity.ERROR }
    val warnings get() = issues.filter { it.severity == ValidationIssue.Severity.WARNING }
    val isValid get() = errors.isEmpty()
}

class ValidationFailure(val issues: List<ValidationIssue>) : Exception(issues.joinToString("\n") { it.message })

/** Checks that a composition can be displayed, played and exported, and every note is playable. */
class CompositionValidator {
    companion object { const val GRID_TICKS = 2 }

    fun validate(c: Composition): ValidationReport {
        val issues = mutableListOf<ValidationIssue>()
        fun err(code: String, msg: String, id: String? = null) { issues += ValidationIssue(ValidationIssue.Severity.ERROR, code, msg, id) }
        fun warn(code: String, msg: String) { issues += ValidationIssue(ValidationIssue.Severity.WARNING, code, msg) }

        if (c.tempo !in GenerationRequest.tempoRange) err("tempo", "Tempo ${c.tempo} BPM is outside 40–220 BPM.")
        if (!c.timeSignature.isValid) err("timeSignature", "Unsupported time signature ${c.timeSignature.displayName}.")
        // Generators keep to GenerationRequest.barRange themselves; edited and imported songs may be longer.
        val bars = Composition.BAR_LIMIT
        if (c.barCount !in bars) err("bars", "Bar count ${c.barCount} is outside ${bars.first}–${bars.last}.")
        if (!c.tuning.isValid) err("tuning", "Invalid tuning.")
        if (c.capo !in 0..12) err("capo", "Capo ${c.capo} is outside 0–12.")
        if (issues.isNotEmpty()) return ValidationReport(issues)

        var lastEnd = 0
        for (s in c.sections.sortedBy { it.startBar }) {
            if (s.barCount <= 0 || s.startBar < 0 || s.endBar > c.barCount) err("section", "Section ${s.kind.displayName} lies outside the song.")
            if (s.startBar < lastEnd) err("section", "Section ${s.kind.displayName} overlaps the previous section.")
            lastEnd = max(lastEnd, s.endBar)
        }

        val mapper = FretboardMapper(c)
        val scale = Scale(c.key.tonic, c.scale)
        var outOfScale = 0
        val chordCache = ChordInfo.Cache()
        var previous: NoteEvent? = null
        for (n in c.notes) {
            if (n.duration <= 0) err("duration", "A note has zero or negative length.", n.id)
            if (n.start < 0 || n.end > c.totalTicks) err("position", "A note lies outside the ${c.barCount} bars.", n.id)
            if (n.start % GRID_TICKS != 0 || n.duration % GRID_TICKS != 0) err("grid", "A note is not aligned to the rhythmic grid.", n.id)
            if (n.velocity !in 1..127) err("velocity", "Velocity ${n.velocity} is outside 1–127.", n.id)
            if (n.pitch !in 0..127) err("pitch", "Pitch ${n.pitch} is not a MIDI note.", n.id)
            previous?.let { p ->
                if (n.start < p.start) err("order", "Notes are not sorted by time.", n.id)
                if (n.start < p.end) err("overlap", "Two notes overlap; the melody must be monophonic.", n.id)
            }
            if (!mapper.isPlayable(n.pitch)) err("range", "${PitchSpeller.nameMidi(n.pitch)} cannot be played with ${c.tuning.name}, capo ${c.capo}.", n.id)
            val pos = n.position
            if (pos != null) {
                if (pos.string !in 1..c.tuning.stringCount || pos.fret !in 0..mapper.maxRelativeFret) {
                    err("position", "String ${pos.string} fret ${pos.fret} does not exist on this guitar.", n.id)
                } else if (mapper.pitchOf(pos) != n.pitch) {
                    err("positionPitch", "String ${pos.string} fret ${pos.fret} does not produce ${PitchSpeller.nameMidi(n.pitch)}.", n.id)
                }
            } else {
                err("unmapped", "A note has no string/fret position.", n.id)
            }
            if (n.technique == Technique.BEND) {
                val amount = n.bendSemitones ?: 0.0
                if (amount < 0.5 || amount > c.guitarType.maxBend) err("bend", "Bend of $amount semitones is not realistic on a ${c.guitarType.displayName}.", n.id)
            }
            val bend = if (n.technique == Technique.BEND) (n.bendSemitones ?: 0.0).toInt() else 0
            val sounding = n.pitch + bend
            if (!scale.contains(sounding)) {
                // A note that belongs to the chord under it (a borrowed chord's tone) is in place.
                val chordPCs = c.chordAt(n.start)?.let { chordCache.info(it.symbol) }?.let { ChordScale(it, c.key, c.scale).pitchClasses }
                if (chordPCs == null || mod12(sounding) !in chordPCs) outOfScale++
            }
            previous = n
        }
        if (c.notes.isNotEmpty() && outOfScale.toDouble() / c.notes.size > 0.25) {
            warn("key", "$outOfScale of ${c.notes.size} notes are outside ${c.key.tonicName} ${c.scale.displayName}.")
        }
        return ValidationReport(issues)
    }
}
