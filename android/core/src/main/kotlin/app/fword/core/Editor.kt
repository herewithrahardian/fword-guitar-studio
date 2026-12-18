// Port of FWordCore Editing/CompositionEditor.swift and AI/AIContract.swift.
package app.fword.core

import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

class EditError(message: String) : Exception(message) {
    companion object {
        val noteNotFound get() = EditError("The selected note no longer exists.")
        val noRoom get() = EditError("There is no room for that note: the melody is monophonic and notes cannot overlap.")
        val outOfSong get() = EditError("The note would move outside the song.")
        fun unplayable(why: String) = EditError(why)
    }
}

/**
 * Every edit goes through this type. TAB edits (string/fret) and score edits (pitch) change the
 * same NoteEvent, so both views always agree. Undo/redo keeps full snapshots.
 */
class CompositionEditor(composition: Composition) {
    var composition: Composition = composition
        private set
    private val undoStack = ArrayDeque<Composition>()
    private val redoStack = ArrayDeque<Composition>()
    // While a group is open (a drag), every change after the first replaces the previous one.
    private var groupDepth = 0
    private var groupHasUndoStep = false

    companion object {
        const val HISTORY_LIMIT = 200

        /** Clears legato/bend/vibrato markings that became impossible after an edit. */
        internal fun sanitizeTechnique(notes: MutableList<NoteEvent>, i: Int) {
            if (i !in notes.indices) return
            val pos = notes[i].position ?: return
            val t = notes[i].technique
            var ok = true
            if (t.isLegatoFromPrevious) {
                val pp = if (i > 0) notes[i - 1].position else null
                if (i == 0 || pp == null) ok = false else {
                    val contiguous = notes[i].start - notes[i - 1].end <= Ticks.SIXTEENTH / 2
                    ok = when (t) {
                        Technique.HAMMER_ON -> contiguous && pp.string == pos.string && pos.fret > pp.fret
                        Technique.PULL_OFF -> contiguous && pp.string == pos.string && pos.fret < pp.fret
                        Technique.SLIDE -> contiguous && pp.string == pos.string && pos.fret != pp.fret && pos.fret > 0 && pp.fret > 0
                        else -> true
                    }
                }
            }
            if ((t == Technique.BEND || t == Technique.VIBRATO) && pos.fret == 0) ok = false
            if (!ok) notes[i] = notes[i].copy(technique = Technique.NORMAL, bendSemitones = null)
        }
    }

    val canUndo get() = undoStack.isNotEmpty()
    val canRedo get() = redoStack.isNotEmpty()

    /** Starts a group of edits that undo as one step (for example every move of a drag). */
    fun beginGroup() {
        if (groupDepth == 0) groupHasUndoStep = false
        groupDepth++
    }

    fun endGroup() { groupDepth = max(0, groupDepth - 1) }

    fun undo() {
        val previous = undoStack.removeLastOrNull() ?: return
        redoStack.addLast(composition)
        composition = previous
    }

    fun redo() {
        val next = redoStack.removeLastOrNull() ?: return
        undoStack.addLast(composition)
        composition = next
    }

    /** A mutable working copy for one edit. */
    internal class Draft(c: Composition) {
        var c = c
        val notes = c.notes.toMutableList()
        fun index(id: String) = notes.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: throw EditError.noteNotFound
    }

    internal fun commit(change: (Draft) -> Unit) {
        val d = Draft(composition)
        change(d)
        val draft = d.c.copy(notes = d.notes.sortedBy { it.start })
        if (groupDepth == 0 || !groupHasUndoStep) {
            undoStack.addLast(composition)
            if (undoStack.size > HISTORY_LIMIT) undoStack.removeFirst()
            if (groupDepth > 0) groupHasUndoStep = true
        }
        redoStack.clear()
        composition = draft
    }

    internal val mapper get() = FretboardMapper(composition)

    fun setTitle(title: String) {
        val t = title.trim()
        commit { it.c = it.c.copy(title = t.ifEmpty { "Untitled" }) }
    }

    fun setTempo(bpm: Int) = commit { it.c = it.c.copy(tempo = bpm.coerceIn(40, 220)) }

    fun setPosition(noteID: String, string: Int, fret: Int) {
        val m = mapper
        if (string !in 1..composition.tuning.stringCount || fret !in 0..m.maxRelativeFret) {
            throw EditError.unplayable("Fret $fret on string $string is not available (max fret ${m.maxRelativeFret} above the capo).")
        }
        commit { d ->
            val i = d.index(noteID)
            val pos = FretPosition(string, fret)
            d.notes[i] = d.notes[i].copy(position = pos, pitch = m.pitchOf(pos))
            sanitizeTechnique(d.notes, i)
        }
    }

    fun setPitch(noteID: String, pitch: Int) {
        val m = mapper
        if (!m.isPlayable(pitch)) throw EditError.unplayable("${PitchSpeller.nameMidi(pitch)} is outside the range of ${composition.tuning.name} with capo ${composition.capo}.")
        val spt = composition.secondsPerTick
        commit { d ->
            val i = d.index(noteID)
            var n = d.notes[i].copy(pitch = pitch)
            val s = n.position?.string
            val fret = if (s != null) pitch - d.c.tuning.openPitch(s) - d.c.capo else -1
            n = if (s != null && fret in 0..m.maxRelativeFret) n.copy(position = FretPosition(s, fret))
            else n.copy(position = m.bestPosition(n, if (i > 0) d.notes[i - 1] else null, if (i + 1 < d.notes.size) d.notes[i + 1] else null, spt))
            d.notes[i] = n
            sanitizeTechnique(d.notes, i)
        }
    }

    fun transposeNote(noteID: String, semitones: Int) {
        val n = composition.notes.firstOrNull { it.id == noteID } ?: throw EditError.noteNotFound
        setPitch(noteID, n.pitch + semitones)
    }

    fun stepInScale(noteID: String, up: Boolean) {
        val n = composition.notes.firstOrNull { it.id == noteID } ?: throw EditError.noteNotFound
        val scale = Scale(composition.key.tonic, composition.scale)
        var p = n.pitch
        do { p += if (up) 1 else -1 } while (!scale.contains(p) && abs(p - n.pitch) < 12)
        setPitch(noteID, p)
    }

    /**
     * Changes a note's length. With [overwrite], a longer note writes over the notes after it (as in
     * notation software): notes it covers are removed and one it reaches into starts later.
     */
    fun setDuration(noteID: String, ticks: Int, overwrite: Boolean = false) {
        if (ticks <= 0) throw EditError.noRoom
        commit { d ->
            val i = d.index(noteID)
            val newEnd = d.notes[i].start + ticks
            if (newEnd > d.c.totalTicks) throw EditError.outOfSong
            if (overwrite) {
                var k = i + 1
                while (k < d.notes.size && d.notes[k].start < newEnd) {
                    val n = d.notes[k]
                    if (n.end <= newEnd || n.end - newEnd < CompositionValidator.GRID_TICKS) d.notes.removeAt(k)
                    else { d.notes[k] = n.copy(start = newEnd, duration = n.end - newEnd); k++ }
                }
            }
            val limit = if (i + 1 < d.notes.size) d.notes[i + 1].start else d.c.totalTicks
            if (newEnd > limit) throw EditError.noRoom
            d.notes[i] = d.notes[i].copy(duration = ticks)
            sanitizeTechnique(d.notes, if (i + 1 < d.notes.size) i + 1 else i)
        }
    }

    fun move(noteID: String, deltaTicks: Int) = commit { d ->
        val i = d.index(noteID)
        val n = d.notes[i]
        val newStart = n.start + deltaTicks
        val lower = if (i > 0) d.notes[i - 1].end else 0
        val upper = if (i + 1 < d.notes.size) d.notes[i + 1].start else d.c.totalTicks
        if (newStart < 0 || newStart + n.duration > d.c.totalTicks) throw EditError.outOfSong
        if (newStart < lower || newStart + n.duration > upper) throw EditError.noRoom
        d.notes[i] = n.copy(start = newStart)
        sanitizeTechnique(d.notes, i)
        if (i + 1 < d.notes.size) sanitizeTechnique(d.notes, i + 1)
    }

    fun delete(noteID: String) = commit { d ->
        val i = d.index(noteID)
        d.notes.removeAt(i)
        if (i < d.notes.size) sanitizeTechnique(d.notes, i)
    }

    fun insert(pitch: Int, start: Int, duration: Int, technique: Technique = Technique.NORMAL): String {
        val m = mapper
        if (!m.isPlayable(pitch)) throw EditError.unplayable("${PitchSpeller.nameMidi(pitch)} cannot be played on this guitar.")
        if (start < 0 || duration <= 0 || start + duration > composition.totalTicks) throw EditError.outOfSong
        val id = newID()
        val spt = composition.secondsPerTick
        commit { d ->
            if (d.notes.any { it.start < start + duration && start < it.end }) throw EditError.noRoom
            var n = NoteEvent(id = id, pitch = pitch, start = start, duration = duration, velocity = 90, technique = technique)
            val i = d.notes.indexOfFirst { it.start > start }.let { if (it < 0) d.notes.size else it }
            n = n.copy(position = m.bestPosition(n, if (i > 0) d.notes[i - 1] else null, if (i < d.notes.size) d.notes[i] else null, spt))
            d.notes.add(i, n)
            sanitizeTechnique(d.notes, i)
            if (i + 1 < d.notes.size) sanitizeTechnique(d.notes, i + 1)
        }
        return id
    }

    fun insertAfter(noteID: String, duration: Int): String {
        val n = composition.notes.firstOrNull { it.id == noteID } ?: throw EditError.noteNotFound
        return insert(n.pitch, n.end, duration)
    }

    fun setTechnique(noteID: String, technique: Technique, bendSemitones: Double? = null) = commit { d ->
        val i = d.index(noteID)
        val n = d.notes[i]
        val pos = n.position
        val prev = if (i > 0) d.notes[i - 1] else null
        var bend: Double? = null
        when (technique) {
            Technique.BEND -> {
                if ((pos?.fret ?: 0) <= 0) throw EditError.unplayable("An open string cannot be bent.")
                val amount = bendSemitones ?: 2.0
                if (amount < 0.5 || amount > d.c.guitarType.maxBend) throw EditError.unplayable("A bend of $amount semitones is not realistic on a ${d.c.guitarType.displayName}.")
                bend = amount
            }
            Technique.VIBRATO -> if ((pos?.fret ?: 0) <= 0) throw EditError.unplayable("Vibrato needs a fretted note.")
            Technique.HAMMER_ON, Technique.PULL_OFF, Technique.SLIDE -> {
                val pp = prev?.position
                if (prev == null || pp == null || pos == null || pp.string != pos.string || n.start - prev.end > Ticks.SIXTEENTH / 2) {
                    throw EditError.unplayable("${technique.displayName} needs a previous note on the same string directly before this one.")
                }
                if (technique == Technique.HAMMER_ON && pos.fret <= pp.fret) throw EditError.unplayable("A hammer-on must go to a higher fret.")
                if (technique == Technique.PULL_OFF && (pos.fret >= pp.fret || pp.fret == 0)) throw EditError.unplayable("A pull-off must go to a lower fret.")
                if (technique == Technique.SLIDE && (pos.fret == pp.fret || pos.fret == 0 || pp.fret == 0)) throw EditError.unplayable("A slide needs two different fretted notes.")
            }
            Technique.NORMAL, Technique.PALM_MUTE -> {}
        }
        d.notes[i] = n.copy(technique = technique, bendSemitones = bend)
    }

    fun setVelocity(noteID: String, velocity: Int) = commit { d ->
        val i = d.index(noteID)
        d.notes[i] = d.notes[i].copy(velocity = velocity.coerceIn(1, 127))
    }

    /** Changes tuning/capo and re-maps every note; unplayable notes are folded by octaves. */
    fun setTuning(tuning: Tuning, capo: Int): List<String> {
        if (!tuning.isValid || capo !in 0..12) throw EditError.unplayable("Invalid tuning or capo.")
        var warnings = emptyList<String>()
        commit { d ->
            d.c = d.c.copy(tuning = tuning, capo = capo)
            val result = FretboardMapper(d.c).map(d.notes, d.c.secondsPerTick)
            d.notes.clear()
            d.notes.addAll(result.notes)
            warnings = result.warnings.map { it.message }
        }
        return warnings
    }
}

/** JSON contract between the app and the AI backend (docs/AI_CONTRACT.md). Times in quarter-note beats. */
object AIContract {
    const val VERSION = 1

    @Serializable data class KeyDTO(val root: String, val mode: String)
    @Serializable data class TimeSignatureDTO(val beats: Int, val beatUnit: Int)
    @Serializable data class TuningDTO(val name: String, val openStringsMidi: List<Int>)
    @Serializable data class RangeDTO(val lowestMidi: Int, val highestMidi: Int)
    @Serializable data class SectionDTO(val name: String, val startBar: Int, val bars: Int)
    @Serializable data class NoteDTO(val pitchMidi: Int, val startBeat: Double, val durationBeats: Double, val velocity: Int, val technique: String, val bendSemitones: Double? = null)
    @Serializable data class ChordDTO(val symbol: String, val startBeat: Double, val durationBeats: Double)
    /** [chords]: the chords the melody is written over (absent from older servers). */
    @Serializable data class Song(val title: String, val genre: String, val key: KeyDTO, val scale: String, val bpm: Int, val timeSignature: TimeSignatureDTO, val bars: Int, val sections: List<SectionDTO>, val notes: List<NoteDTO>, val chords: List<ChordDTO>? = null)
    @Serializable data class Response(val song: Song, val model: String, val contractVersion: Int)

    @Serializable
    data class Request(
        val contractVersion: Int, val genre: String, val mood: String, val style: String, val key: KeyDTO, val scale: String,
        val bpm: Int, val timeSignature: TimeSignatureDTO, val bars: Int, val difficulty: String, val guitarType: String,
        val tuning: TuningDTO, val capo: Int, val playableRange: RangeDTO,
        /** Optional phrasing preset id. The server keeps its own description; no player name is sent. */
        val influence: String? = null,
        /** Chords the user chose on the chord pad, laid over the bars. Null = the AI chooses. */
        val chords: List<ChordDTO>? = null,
    ) {
        companion object {
            fun from(r: GenerationRequest): Request {
                val m = FretboardMapper(r.tuning, r.capo, min(r.guitarType.fretCount, r.difficulty.maxFret), r.difficulty)
                val chords = r.chordProgression?.takeIf { it.symbols.isNotEmpty() }?.let { p ->
                    ChordPad.layout(p.symbols, p.barsPerChord, r.bars, r.timeSignature)
                        .map { ChordDTO(it.symbol, Ticks.toBeats(it.start), Ticks.toBeats(it.duration)) }
                }
                return Request(VERSION, r.genre.raw, r.mood.raw, r.style.raw, KeyDTO(r.key.tonicName, r.key.mode.raw), r.scale.raw,
                    r.tempo, TimeSignatureDTO(r.timeSignature.beats, r.timeSignature.beatUnit), r.bars, r.difficulty.raw, r.guitarType.raw,
                    TuningDTO(r.tuning.name, r.tuning.openStrings), r.capo, RangeDTO(m.lowestPitch, m.highestPitch), r.influence?.raw, chords)
            }
        }
    }

    class ConversionError(message: String) : Exception(message)

    /** Converts an AI response into a validated, fretboard-mapped Composition. The request stays authoritative for the guitar. */
    fun composition(response: Response, request: GenerationRequest): GenerationResult {
        if (response.contractVersion != VERSION) throw ConversionError("The AI server uses contract version ${response.contractVersion}; this app understands version $VERSION.")
        val song = response.song
        val ts = TimeSignature(song.timeSignature.beats, song.timeSignature.beatUnit)
        fun invalid(why: String): Nothing = throw ConversionError("The AI response was not valid: $why")
        if (!ts.isValid) invalid("time signature ${ts.displayName}")
        if (song.bars !in GenerationRequest.barRange) invalid("${song.bars} bars")
        if (song.bpm !in GenerationRequest.tempoRange) invalid("tempo ${song.bpm}")
        if (song.notes.isEmpty()) invalid("no notes")

        val warnings = mutableListOf<String>()
        val mode = KeyMode.fromRaw(song.key.mode) ?: request.key.mode
        val key = MusicKey.parse(song.key.root, mode) ?: request.key
        if (key != request.key) warnings += "The AI wrote in ${key.displayName} instead of ${request.key.displayName}."
        val scale = ScaleType.fromRaw(song.scale) ?: request.scale

        val g = CompositionValidator.GRID_TICKS
        val totalTicks = song.bars * ts.measureTicks
        val notes = mutableListOf<NoteEvent>()
        for (dto in song.notes) {
            val start = Math.round(Ticks.fromBeats(dto.startBeat).toDouble() / g).toInt() * g
            var duration = max(g, Math.round(Ticks.fromBeats(dto.durationBeats).toDouble() / g).toInt() * g)
            if (start < 0 || start >= totalTicks) continue
            duration = min(duration, totalTicks - start)
            val technique = Technique.fromRaw(dto.technique) ?: Technique.NORMAL
            notes += NoteEvent(pitch = dto.pitchMidi, start = start, duration = duration, velocity = dto.velocity.coerceIn(1, 127),
                technique = technique, bendSemitones = if (technique == Technique.BEND) (dto.bendSemitones ?: 2.0) else null)
        }
        notes.sortBy { it.start }
        val mono = mutableListOf<NoteEvent>()
        var trimmed = 0
        for (n in notes) {
            val last = mono.lastOrNull()
            if (last != null) {
                if (n.start == last.start) { trimmed++; continue }
                if (last.end > n.start) { mono[mono.size - 1] = last.copy(duration = n.start - last.start); trimmed++ }
            }
            mono += n
        }
        if (trimmed > 0) warnings += "$trimmed overlapping notes were trimmed to keep a single guitar line."

        val sections = mutableListOf<SongSection>()
        for (s in song.sections) {
            val kind = SectionKind.fromRaw(s.name) ?: continue
            if (s.startBar < 0 || s.bars <= 0 || s.startBar + s.bars > song.bars) continue
            if (sections.isNotEmpty() && s.startBar < sections.last().endBar) continue
            sections += SongSection(kind = kind, startBar = s.startBar, barCount = s.bars)
        }
        if (sections.isEmpty()) sections += SongSection(kind = SectionKind.VERSE, startBar = 0, barCount = song.bars)

        val maxBend = request.guitarType.maxBend
        for (i in mono.indices) if (mono[i].technique == Technique.BEND) mono[i] = mono[i].copy(bendSemitones = min(maxBend, max(0.5, mono[i].bendSemitones ?: 2.0)))

        var comp = Composition(
            title = if (song.title.isEmpty()) "Untitled" else song.title.take(60),
            genre = Genre.fromRaw(song.genre) ?: request.genre, mood = request.mood, style = request.style,
            key = key, scale = scale, tempo = song.bpm, timeSignature = ts, barCount = song.bars,
            difficulty = request.difficulty, guitarType = request.guitarType, tuning = request.tuning, capo = request.capo,
            sections = sections, notes = mono, source = GenerationSource.CloudAI(response.model),
        )
        val progression = request.chordProgression
        if (progression != null && progression.symbols.isNotEmpty()) {
            // The user's chords stay authoritative.
            comp = comp.copy(chords = ChordPad.layout(progression.symbols, progression.barsPerChord, song.bars, ts))
        } else if (song.chords != null) {
            val cache = ChordInfo.Cache()
            val eighth = Ticks.QUARTER / 2
            val events = song.chords.mapNotNull { d ->
                val info = cache.info(d.symbol) ?: return@mapNotNull null
                val start = Math.round(Ticks.fromBeats(d.startBeat).toDouble() / eighth).toInt() * eighth
                val length = max(eighth, Math.round(Ticks.fromBeats(d.durationBeats).toDouble() / eighth).toInt() * eighth)
                if (start >= 0) ChordEvent(start = start, duration = length, symbol = info.symbol) else null
            }
            comp = comp.copy(chords = tidyChords(events, totalTicks))
            if (events.size < song.chords.size) warnings += "${song.chords.size - events.size} chord symbol(s) from the AI could not be read and were left out."
        }
        val mapped = FretboardMapper(comp).map(comp.notes, comp.secondsPerTick)
        comp = comp.copy(notes = mapped.notes)
        warnings += mapped.warnings.map { it.message }
        val report = CompositionValidator().validate(comp)
        if (!report.isValid) throw ConversionError("The AI response failed validation: " + report.errors.take(3).joinToString(" ") { it.message })
        warnings += report.warnings.map { it.message }
        return GenerationResult(comp, warnings)
    }

    fun song(c: Composition) = Song(
        c.title, c.genre.raw, KeyDTO(c.key.tonicName, c.key.mode.raw), c.scale.raw, c.tempo,
        TimeSignatureDTO(c.timeSignature.beats, c.timeSignature.beatUnit), c.barCount,
        c.sections.map { SectionDTO(it.kind.raw, it.startBar, it.barCount) },
        c.notes.map { NoteDTO(it.pitch, Ticks.toBeats(it.start), Ticks.toBeats(it.duration), it.velocity, it.technique.raw, it.bendSemitones) },
        c.chords.map { ChordDTO(it.symbol, Ticks.toBeats(it.start), Ticks.toBeats(it.duration)) },
    )
}
