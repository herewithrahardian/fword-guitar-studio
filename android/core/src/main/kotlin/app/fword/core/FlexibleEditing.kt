// Port of FWordCore Editing/FlexibleEditing.swift: writing at a cursor, editing several notes at
// once, copy/paste, bars and song properties. Every change is one undo step.
package app.fword.core

import kotlin.math.ceil
import kotlin.math.abs
import kotlin.math.min

/** Notes copied from a song; starts are relative to the beginning of the copied span. */
data class NoteClip(val notes: List<NoteEvent>, val length: Int) {
    val isEmpty: Boolean get() = notes.isEmpty()
}

private const val GRID = CompositionValidator.GRID_TICKS

private fun CompositionEditor.unplayable(pitch: Int) =
    EditError.unplayable("${PitchSpeller.nameMidi(pitch)} is outside the range of ${composition.tuning.name} with capo ${composition.capo}.")

/** Re-fingers notes whose position is missing or wrong, keeping every position that still works. */
internal fun refinger(c: Composition, notes: List<NoteEvent>): Pair<List<NoteEvent>, List<String>> {
    val r = FretboardMapper(c).map(notes, c.secondsPerTick, keepingValidPositions = true)
    return r.notes to r.warnings.filter { it.kind != MappingWarning.Kind.FAST_POSITION_SHIFT }.map { it.message }
}

private fun CompositionEditor.Draft.replaceNotes(list: List<NoteEvent>) { notes.clear(); notes.addAll(list.sortedBy { it.start }) }

// MARK: Writing at a cursor

/**
 * Writes a fret on a string at a time, as when typing into TAB. A note that starts there is changed
 * (its length and technique stay); otherwise a new note is written, shortening a note still sounding
 * at that time and fitting before the next note.
 */
fun CompositionEditor.enterFret(tick: Int, string: Int, fret: Int, duration: Int): String {
    val m = mapper
    if (string !in 1..composition.tuning.stringCount || fret !in 0..m.maxRelativeFret) {
        throw EditError.unplayable("Fret $fret on string $string is not available (max fret ${m.maxRelativeFret} above the capo).")
    }
    val pos = FretPosition(string, fret)
    return place(tick, duration, m.pitchOf(pos), pos)
}

/** Writes a pitch at a time, as when tapping a line or space of the staff. Same rules as [enterFret]. */
fun CompositionEditor.enterPitch(tick: Int, pitch: Int, duration: Int): String {
    if (!mapper.isPlayable(pitch)) throw unplayable(pitch)
    return place(tick, duration, pitch, null)
}

private fun CompositionEditor.place(rawTick: Int, rawDuration: Int, pitch: Int, position: FretPosition?): String {
    val tick = rawTick / GRID * GRID
    val duration = maxOf(GRID, rawDuration / GRID * GRID)
    if (tick < 0 || tick >= composition.totalTicks) throw EditError.outOfSong
    val m = mapper
    val spt = composition.secondsPerTick
    val notPlayable = unplayable(pitch)
    var id = ""
    commit { d ->
        val ns = d.notes
        val existing = ns.indexOfFirst { it.start == tick }
        if (existing >= 0) {
            val i = existing
            var n = ns[i].copy(pitch = pitch)
            val s = n.position?.string
            val keepFret = if (s != null) pitch - d.c.tuning.openPitch(s) - d.c.capo else -1
            n = when {
                position != null -> n.copy(position = position)
                s != null && keepFret in 0..m.maxRelativeFret -> n.copy(position = FretPosition(s, keepFret))
                else -> n.copy(position = m.bestPosition(n, ns.getOrNull(i - 1), ns.getOrNull(i + 1), spt))
            }
            ns[i] = n
            id = n.id
            CompositionEditor.sanitizeTechnique(ns, i)
            CompositionEditor.sanitizeTechnique(ns, i + 1)
            return@commit
        }
        val j = ns.indexOfLast { it.start < tick && it.end > tick }
        if (j >= 0) ns[j] = ns[j].copy(duration = tick - ns[j].start)
        val nextStart = ns.firstOrNull { it.start > tick }?.start ?: d.c.totalTicks
        var n = NoteEvent(pitch = pitch, start = tick, duration = min(duration, nextStart - tick))
        val i = ns.indexOfFirst { it.start > tick }.let { if (it < 0) ns.size else it }
        n = n.copy(position = position ?: m.bestPosition(n, ns.getOrNull(i - 1), ns.getOrNull(i), spt))
        if (n.position == null) throw notPlayable
        ns.add(i, n)
        id = n.id
        CompositionEditor.sanitizeTechnique(ns, i + 1)
    }
    return id
}

// MARK: Several notes at once

fun CompositionEditor.delete(noteIDs: Collection<String>) {
    val ids = noteIDs.toSet()
    if (ids.isEmpty()) return
    commit { d ->
        d.notes.removeAll { it.id in ids }
        for (i in d.notes.indices) CompositionEditor.sanitizeTechnique(d.notes, i)
    }
}

/** Moves the selected notes by semitones. Each note stays on its string when it can. */
fun CompositionEditor.transpose(noteIDs: Collection<String>, semitones: Int) = repitch(noteIDs) { it + semitones }

/** Moves the selected notes by steps of the song's scale (diatonic transposition). */
fun CompositionEditor.stepInScale(noteIDs: Collection<String>, steps: Int) {
    val scale = Scale(composition.key.tonic, composition.scale)
    repitch(noteIDs) { pitch ->
        var p = pitch
        repeat(abs(steps)) {
            val from = p
            do { p += if (steps > 0) 1 else -1 } while (!scale.contains(p) && abs(p - from) < 12)
        }
        p
    }
}

private fun CompositionEditor.repitch(noteIDs: Collection<String>, f: (Int) -> Int) {
    val ids = noteIDs.toSet()
    if (ids.isEmpty()) return
    val m = mapper
    for (n in composition.notes) if (n.id in ids && !m.isPlayable(f(n.pitch))) throw unplayable(f(n.pitch))
    commit { d ->
        for (i in d.notes.indices) {
            val n = d.notes[i]
            if (n.id !in ids) continue
            val p = f(n.pitch)
            val s = n.position?.string
            val pos = s?.let { FretPosition(it, p - d.c.tuning.openPitch(it) - d.c.capo) }
            d.notes[i] = n.copy(pitch = p, position = pos?.takeIf { m.isValid(it, p) })
        }
        d.replaceNotes(refinger(d.c, d.notes).first)
    }
}

/** Moves the selected notes in time together. They may not overlap other notes or leave the song. */
fun CompositionEditor.move(noteIDs: Collection<String>, deltaTicks: Int) {
    val ids = noteIDs.toSet()
    if (ids.isEmpty() || deltaTicks == 0) return
    commit { d ->
        val moved = d.notes.filter { it.id in ids }.map { it.copy(start = it.start + deltaTicks) }
        if (!moved.all { it.start >= 0 && it.end <= d.c.totalTicks }) throw EditError.outOfSong
        val others = d.notes.filter { it.id !in ids }
        for (n in moved) if (others.any { it.start < n.end && n.start < it.end }) throw EditError.noRoom
        d.replaceNotes(others + moved)
        for (i in d.notes.indices) CompositionEditor.sanitizeTechnique(d.notes, i)
    }
}

// MARK: Copy and paste

fun CompositionEditor.copy(noteIDs: Collection<String>): NoteClip {
    val ids = noteIDs.toSet()
    val sel = composition.sortedNotes().filter { it.id in ids }
    val first = sel.firstOrNull() ?: return NoteClip(emptyList(), 0)
    val length = sel.maxOf { it.end } - first.start
    return NoteClip(sel.map { it.copy(start = it.start - first.start) }, length)
}

/** Copies whole bars (0-based, inclusive), rests included. */
fun CompositionEditor.copyBars(bars: IntRange): NoteClip {
    val mt = composition.timeSignature.measureTicks
    val a = bars.first * mt
    val b = (bars.last + 1) * mt
    val notes = composition.sortedNotes().filter { it.start in a until b }
        .map { it.copy(start = it.start - a, duration = min(it.duration, b - it.start)) }
    return NoteClip(notes, b - a)
}

/**
 * Writes a clip at a time, replacing what is there for the clip's length. The song grows by whole
 * bars when the clip runs past the end. Returns the new notes' IDs.
 */
fun CompositionEditor.paste(clip: NoteClip, rawTick: Int): List<String> {
    if (clip.isEmpty) return emptyList()
    val tick = rawTick / GRID * GRID
    if (tick < 0 || tick >= composition.totalTicks) throw EditError.outOfSong
    var ids = mutableListOf<String>()
    commit { d ->
        val mt = d.c.timeSignature.measureTicks
        val needed = ceil((tick + clip.length).toDouble() / mt).toInt()
        if (needed > d.c.barCount) d.c = d.c.copy(barCount = min(needed, Composition.BAR_LIMIT.last))
        val total = d.c.totalTicks
        val end = min(tick + clip.length, total)
        d.notes.removeAll { it.start in tick until end }
        val j = d.notes.indexOfLast { it.start < tick && it.end > tick }
        if (j >= 0) d.notes[j] = d.notes[j].copy(duration = tick - d.notes[j].start)
        val m = FretboardMapper(d.c)
        for (n in clip.notes) {
            val start = n.start + tick
            if (start >= total) continue
            var x = n.copy(id = newID(), start = start, duration = min(n.duration, total - start))
            if (x.position != null && !m.isValid(x.position!!, x.pitch)) x = x.copy(position = null)
            d.notes += x
            ids += x.id
        }
        d.replaceNotes(refinger(d.c, d.notes).first)
        val kept = d.notes.map { it.id }.toSet()
        ids = ids.filter { it in kept }.toMutableList()
    }
    return ids
}

/** Repeats the selected notes straight after themselves. */
fun CompositionEditor.duplicate(noteIDs: Collection<String>): List<String> {
    val ids = noteIDs.toSet()
    val first = composition.sortedNotes().firstOrNull { it.id in ids } ?: return emptyList()
    val clip = copy(noteIDs)
    return paste(clip, first.start + clip.length)
}

// MARK: Bars

/** Inserts empty bars before [bar] (0-based; barCount appends at the end). */
fun CompositionEditor.insertBars(bar: Int, count: Int = 1) {
    if (count < 1 || bar !in 0..composition.barCount) throw EditError.outOfSong
    if (composition.barCount + count > Composition.BAR_LIMIT.last) {
        throw EditError.unplayable("A song can have at most ${Composition.BAR_LIMIT.last} bars.")
    }
    commit { d ->
        val mt = d.c.timeSignature.measureTicks
        val at = bar * mt
        val shift = count * mt
        for (i in d.notes.indices) {
            val n = d.notes[i]
            if (n.start >= at) d.notes[i] = n.copy(start = n.start + shift)
            else if (n.end > at) d.notes[i] = n.copy(duration = at - n.start)
        }
        val sections = d.c.sections.map { s ->
            when {
                s.startBar >= bar -> s.copy(startBar = s.startBar + count)
                s.endBar > bar -> s.copy(barCount = s.barCount + count)
                else -> s
            }
        }
        d.c = d.c.copy(sections = sections, barCount = d.c.barCount + count, chords = chordsAfterInserting(d.c.chords, at, shift))
    }
}

/** Removes bars (0-based, inclusive) and the notes that start in them; later music moves up. */
fun CompositionEditor.deleteBars(bars: IntRange) {
    val n = bars.last - bars.first + 1
    if (bars.first < 0 || bars.last >= composition.barCount || n < 1) throw EditError.outOfSong
    if (composition.barCount - n < 1) throw EditError.unplayable("A song needs at least one bar.")
    commit { d ->
        val mt = d.c.timeSignature.measureTicks
        val a = bars.first * mt
        val b = (bars.last + 1) * mt
        d.notes.removeAll { it.start in a until b }
        for (i in d.notes.indices) {
            val x = d.notes[i]
            if (x.start >= b) d.notes[i] = x.copy(start = x.start - (b - a))
            else if (x.end > a) d.notes[i] = x.copy(duration = a - x.start)
        }
        fun mapStart(x: Int) = if (x < bars.first) x else if (x > bars.last) x - n else bars.first
        fun mapEnd(x: Int) = if (x <= bars.first) x else if (x > bars.last + 1) x - n else bars.first
        val sections = d.c.sections.mapNotNull { s ->
            val start = mapStart(s.startBar)
            val end = mapEnd(s.endBar)
            if (end > start) s.copy(startBar = start, barCount = end - start) else null
        }
        d.c = d.c.copy(sections = sections, barCount = d.c.barCount - n, chords = chordsAfterDeleting(d.c.chords, a, b))
        for (i in d.notes.indices) CompositionEditor.sanitizeTechnique(d.notes, i)
    }
}

/** Repeats bars straight after themselves (one undo step). */
fun CompositionEditor.duplicateBars(bars: IntRange): List<String> {
    val clip = copyBars(bars)
    val mt = composition.timeSignature.measureTicks
    val a = bars.first * mt
    val b = (bars.last + 1) * mt
    // The chords of the copied bars (cut to them) come along.
    val chordCopies = composition.chords.mapNotNull { ch ->
        val s = maxOf(ch.start, a)
        val e = min(ch.end, b)
        if (e > s) ChordEvent(start = s - a + b, duration = e - s, symbol = ch.symbol) else null
    }
    beginGroup()
    try {
        insertBars(bars.last + 1, bars.last - bars.first + 1)
        val ids = paste(clip, b)
        if (chordCopies.isNotEmpty()) {
            commit { d ->
                val length = b - a
                // Inserting stretched a chord that crossed the insertion point over the new bars:
                // split it around them so the copies fit in between.
                val kept = mutableListOf<ChordEvent>()
                for (ch in d.c.chords) {
                    if (ch.start < b && ch.end > b + length) {
                        kept += ChordEvent(start = ch.start, duration = b - ch.start, symbol = ch.symbol)
                        kept += ChordEvent(start = b + length, duration = ch.end - b - length, symbol = ch.symbol)
                    } else if (!(ch.start >= b && ch.start < b + length)) {
                        kept += ch
                    }
                }
                d.c = d.c.copy(chords = tidyChords(kept + chordCopies, d.c.totalTicks))
            }
        }
        return ids
    } finally {
        endGroup()
    }
}

// MARK: Song properties

/**
 * Changes key and scale. With [transposeNotes] every note moves by the distance between the tonics
 * (the nearer direction); otherwise only the key signature changes.
 */
fun CompositionEditor.setKey(key: MusicKey, scale: ScaleType, transposeNotes: Boolean): List<String> {
    var interval = mod12(key.tonic - composition.key.tonic)
    if (interval > 6) interval -= 12
    var warnings = emptyList<String>()
    val oldKey = composition.key
    commit { d ->
        d.c = d.c.copy(key = key, scale = scale)
        if (!transposeNotes || interval == 0) return@commit
        val cache = ChordInfo.Cache()
        d.c = d.c.copy(chords = d.c.chords.map { ch -> cache.info(ch.symbol)?.let { ch.copy(symbol = it.transposed(oldKey, key)) } ?: ch })
        val m = FretboardMapper(d.c)
        for (i in d.notes.indices) {
            val x = d.notes[i]
            val p = x.pitch + interval
            val pos = x.position?.let { FretPosition(it.string, p - d.c.tuning.openPitch(it.string) - d.c.capo) }
            d.notes[i] = x.copy(pitch = p, position = pos?.takeIf { m.isValid(it, p) })
        }
        val (list, w) = refinger(d.c, d.notes)
        d.replaceNotes(list)
        warnings = w
    }
    return warnings
}

/** Changes the meter. Notes keep their time; bars and sections are recounted. */
fun CompositionEditor.setTimeSignature(ts: TimeSignature) {
    if (!ts.isValid) throw EditError.unplayable("Unsupported time signature ${ts.displayName}.")
    val oldMT = composition.timeSignature.measureTicks
    val newMT = ts.measureTicks
    val total = maxOf(composition.totalTicks, composition.notes.maxOfOrNull { it.end } ?: 0)
    val bars = maxOf(1, ceil(total.toDouble() / newMT).toInt())
    if (bars > Composition.BAR_LIMIT.last) {
        throw EditError.unplayable("In ${ts.displayName} the song would need $bars bars; the limit is ${Composition.BAR_LIMIT.last}.")
    }
    commit { d ->
        var lastEnd = 0
        val sections = d.c.sections.sortedBy { it.startBar }.mapNotNull { s ->
            val start = maxOf(lastEnd, s.startBar * oldMT / newMT)
            val end = min(bars, ceil((s.endBar * oldMT).toDouble() / newMT).toInt())
            if (end > start) { lastEnd = end; s.copy(startBar = start, barCount = end - start) } else null
        }
        d.c = d.c.copy(timeSignature = ts, barCount = bars, sections = sections)
        d.c = d.c.copy(chords = tidyChords(d.c.chords, d.c.totalTicks))
    }
}

/** Changes the guitar. Bends are limited to what its strings allow and notes above its highest fret are fingered again. */
fun CompositionEditor.setGuitarType(type: GuitarType): List<String> {
    var warnings = emptyList<String>()
    commit { d ->
        d.c = d.c.copy(guitarType = type)
        for (i in d.notes.indices) {
            val x = d.notes[i]
            if (x.technique == Technique.BEND) d.notes[i] = x.copy(bendSemitones = min(x.bendSemitones ?: 1.0, type.maxBend))
        }
        val (list, w) = refinger(d.c, d.notes)
        d.replaceNotes(list)
        warnings = w
    }
    return warnings
}
