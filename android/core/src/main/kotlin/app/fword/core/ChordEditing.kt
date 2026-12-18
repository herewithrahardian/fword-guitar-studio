// Port of FWordCore Editing/ChordEditing.swift: changing chords in the Studio, with the melody
// moving the shortest distance to fit the new chord. Every change is one undo step.
package app.fword.core

/** How a chord change treats the melody under the chord. */
enum class ChordChangeMelody(val raw: String) {
    /**
     * Notes move the shortest distance to fit the new chord (chord tones to the nearest tone of
     * the new chord, other notes to the nearest note of the scale over it).
     */
    FOLLOW("follow"),
    /** Only the chord symbol changes. */
    KEEP("keep"),
}

/** What a chord edit did, for the message the app shows. */
data class ChordChangeReport(val chordsChanged: Int, val notesMoved: Int)

/** Moves melody notes onto a new chord with as little movement as possible. */
object ChordFitter {
    /**
     * The new pitch for a note that sounded over [old] and now sounds over [new]:
     * - chord tones of the old chord go to the nearest tone of the new chord;
     * - other notes stay if they belong to the scale over the new chord (the key's scale with the
     *   new chord's borrowed notes), else go to its nearest note; a long note that would clash a
     *   semitone above a tone of the new chord goes to that chord's nearest tone.
     * Ties go in the direction the chord root moves, then down.
     */
    fun fit(pitch: Int, duration: Int, old: ChordInfo, new: ChordInfo, key: MusicKey, scale: ScaleType,
            isPlayable: (Int) -> Boolean = { true }): Int {
        val pc = mod12(pitch)
        val newTones = new.pitchClasses
        val chordScale = ChordScale(new, key, scale)
        val newScale = chordScale.pitchClasses
        val rootMove = ChordScale.delta(old.root, new.root)
        val targets: Set<Int>
        if (pc in old.pitchClasses) {
            targets = newTones
        } else if (pc in newScale) {
            val clashes = mod12(pc - 1) in newTones && pc !in newTones
            if (!(clashes && duration >= Ticks.QUARTER)) return pitch
            targets = newTones
        } else {
            targets = newScale
        }
        if (pc in targets) return pitch
        // A scale note the new chord changes (E over Eb in C major) becomes the chord's version of it.
        chordScale.alterations[pc]?.let { to ->
            val q = pitch + ChordScale.delta(pc, to)
            if (mod12(q) in targets && isPlayable(q)) return q
        }
        val preferUp = rootMove > 0
        for (d in 1..11) {
            val order = if (preferUp) listOf(pitch + d, pitch - d) else listOf(pitch - d, pitch + d)
            for (q in order) if (mod12(q) in targets && isPlayable(q)) return q
        }
        return pitch
    }
}

private fun unreadable(symbol: String) = EditError.unplayable("“$symbol” is not a chord symbol the app can read.")

private fun CompositionEditor.Draft.refingerAll() {
    val list = refinger(c, notes).first
    notes.clear()
    notes.addAll(list.sortedBy { it.start })
}

/** Sets a note's pitch, keeping its string when the new fret exists there. */
private fun CompositionEditor.Draft.repitch(k: Int, pitch: Int, m: FretboardMapper) {
    val n = notes[k]
    val pos = n.position?.let { FretPosition(it.string, pitch - c.tuning.openPitch(it.string) - c.capo) }
    notes[k] = n.copy(pitch = pitch, position = pos?.takeIf { m.isValid(it, pitch) })
    CompositionEditor.sanitizeTechnique(notes, k)
    if (k + 1 < notes.size) CompositionEditor.sanitizeTechnique(notes, k + 1)
}

/**
 * Changes a chord symbol. With [ChordChangeMelody.FOLLOW], the notes that start while the chord
 * sounds move to the nearest notes that fit the new chord and are fingered again. With
 * [allMatching], every chord with the same symbol changes. One undo step.
 */
fun CompositionEditor.changeChord(id: String, symbol: String, melody: ChordChangeMelody = ChordChangeMelody.FOLLOW,
                                  allMatching: Boolean = false): ChordChangeReport {
    val target = composition.chords.firstOrNull { it.id == id } ?: throw EditError.noteNotFound
    val newInfo = ChordInfo.of(symbol) ?: throw unreadable(symbol)
    var changed = 0
    var moved = 0
    commit { d ->
        val cache = ChordInfo.Cache()
        val m = FretboardMapper(d.c)
        val chords = d.c.chords.toMutableList()
        // Notes sort by start inside the draft; work on a start-ordered copy of the indices.
        d.notes.sortBy { it.start }
        for (i in chords.indices) {
            val ch = chords[i]
            if (ch.id != id && !(allMatching && ch.symbol == target.symbol)) continue
            val old = cache.info(ch.symbol)
            chords[i] = ch.copy(symbol = newInfo.symbol)
            changed++
            if (melody != ChordChangeMelody.FOLLOW || old == null) continue
            for (k in d.notes.indices) {
                val n = d.notes[k]
                if (n.start < ch.start || n.start >= ch.end) continue
                val fitted = ChordFitter.fit(n.pitch, n.duration, old, newInfo, d.c.key, d.c.scale) { m.isPlayable(it) }
                if (fitted == n.pitch) continue
                d.repitch(k, fitted, m)
                moved++
            }
        }
        d.c = d.c.copy(chords = tidyChords(chords, d.c.totalTicks))
        if (melody == ChordChangeMelody.FOLLOW) d.refingerAll()
    }
    return ChordChangeReport(changed, moved)
}

/**
 * Writes a new chord at a tick (snapped by the caller). A chord sounding there is split: it ends
 * at [tick] and the new chord lasts until the next chord (or the end of the split chord, or the
 * end of the song). Notes are not changed.
 */
fun CompositionEditor.addChord(tick: Int, symbol: String): String {
    if (tick < 0 || tick >= composition.totalTicks) throw EditError.outOfSong
    val info = ChordInfo.of(symbol) ?: throw unreadable(symbol)
    val id = newID()
    commit { d ->
        val chords = d.c.chords.toMutableList()
        val same = chords.indexOfFirst { it.start == tick }
        if (same >= 0) {
            chords[same] = chords[same].copy(id = id, symbol = info.symbol)
        } else {
            var end = chords.firstOrNull { it.start > tick }?.start ?: d.c.totalTicks
            val across = chords.indexOfFirst { it.start < tick && it.end > tick }
            if (across >= 0) {
                end = chords[across].end
                chords[across] = chords[across].copy(duration = tick - chords[across].start)
            } else if (chords.isEmpty()) {
                end = minOf(end, tick + d.c.timeSignature.measureTicks)
            }
            chords += ChordEvent(id = id, start = tick, duration = end - tick, symbol = info.symbol)
        }
        d.c = d.c.copy(chords = tidyChords(chords, d.c.totalTicks))
    }
    return id
}

/** Removes a chord; the chord before it (if it ended where this one began) keeps sounding. */
fun CompositionEditor.removeChord(id: String) {
    val ch = composition.chords.firstOrNull { it.id == id } ?: throw EditError.noteNotFound
    commit { d ->
        val chords = d.c.chords.filter { it.id != id }.toMutableList()
        val before = chords.indexOfFirst { it.end == ch.start }
        if (before >= 0) chords[before] = chords[before].copy(duration = chords[before].duration + ch.duration)
        d.c = d.c.copy(chords = tidyChords(chords, d.c.totalTicks))
    }
}

/**
 * Replaces the whole chord track with a progression laid over the bars. With
 * [ChordChangeMelody.FOLLOW] the melody is fitted bar by bar to the new chords (from the chords
 * sounding before).
 */
fun CompositionEditor.setProgression(symbols: List<String>, barsPerChord: Int, melody: ChordChangeMelody = ChordChangeMelody.FOLLOW): ChordChangeReport {
    if (symbols.size !in ChordProgression.lengthRange || barsPerChord !in ChordProgression.barsPerChordRange) {
        throw EditError.unplayable("A progression has 1–16 chords of 1–4 bars each.")
    }
    val infos = symbols.map { ChordInfo.of(it) ?: throw unreadable(it) }
    var changed = 0
    var moved = 0
    commit { d ->
        val old = d.c.chords
        val new = ChordPad.layout(infos.map { it.symbol }, barsPerChord, d.c.barCount, d.c.timeSignature)
        d.c = d.c.copy(chords = new)
        changed = new.size
        if (melody != ChordChangeMelody.FOLLOW) return@commit
        val cache = ChordInfo.Cache()
        val m = FretboardMapper(d.c)
        for (k in d.notes.indices) {
            val n = d.notes[k]
            val was = old.lastOrNull { it.start <= n.start && n.start < it.end }?.let { cache.info(it.symbol) } ?: continue
            val now = new.lastOrNull { it.start <= n.start && n.start < it.end }?.let { cache.info(it.symbol) } ?: continue
            val fitted = ChordFitter.fit(n.pitch, n.duration, was, now, d.c.key, d.c.scale) { m.isPlayable(it) }
            if (fitted != n.pitch) {
                d.repitch(k, fitted, m)
                moved++
            }
        }
        d.refingerAll()
    }
    return ChordChangeReport(changed, moved)
}

// MARK: Keeping the chord track in step with bar edits

/** Chords after a deletion of ticks a until b (later chords move up; a chord across the cut shrinks). */
internal fun chordsAfterDeleting(chords: List<ChordEvent>, a: Int, b: Int): List<ChordEvent> {
    fun map(x: Int) = if (x < a) x else if (x >= b) x - (b - a) else a
    return chords.mapNotNull { ch ->
        val start = map(ch.start)
        val duration = map(ch.end) - start
        if (duration > 0) ch.copy(start = start, duration = duration) else null
    }
}

/** Chords after inserting [shift] ticks at [at] (a chord across the insertion point keeps sounding through the new bars). */
internal fun chordsAfterInserting(chords: List<ChordEvent>, at: Int, shift: Int): List<ChordEvent> = chords.map { ch ->
    when {
        ch.start >= at -> ch.copy(start = ch.start + shift)
        ch.end > at -> ch.copy(duration = ch.duration + shift)
        else -> ch
    }
}
