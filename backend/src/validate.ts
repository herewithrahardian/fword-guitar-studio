// Server-side checks on a song before it is sent to the app. The app checks again on device
// (CompositionValidator + fretboard mapping), but catching problems here lets the server ask
// Claude to repair them instead of returning a broken song.
import { GRID_BEATS, beatsPerBar, maxBendFor, type GenerateRequest, type Song } from "./contract.js";

export interface SongReport {
  errors: string[];
  warnings: string[];
}

const PITCH_CLASS: Record<string, number> = {
  C: 0, "C#": 1, Db: 1, D: 2, "D#": 3, Eb: 3, E: 4, F: 5, "F#": 6, Gb: 6, G: 7, "G#": 8, Ab: 8, A: 9, "A#": 10, Bb: 10, B: 11,
};

const SCALE_INTERVALS: Record<string, number[]> = {
  major: [0, 2, 4, 5, 7, 9, 11],
  minor: [0, 2, 3, 5, 7, 8, 10],
  majorPentatonic: [0, 2, 4, 7, 9],
  minorPentatonic: [0, 3, 5, 7, 10],
  blues: [0, 3, 5, 6, 7, 10],
  dorian: [0, 2, 3, 5, 7, 9, 10],
  mixolydian: [0, 2, 4, 5, 7, 9, 10],
  harmonicMinor: [0, 2, 3, 5, 7, 8, 11],
};

export const pitchClassOf = (root: string): number | undefined => PITCH_CLASS[root];

/** Pitch classes of the requested key + scale. */
export function scalePitchClasses(root: string, scale: string): Set<number> {
  const tonic = PITCH_CLASS[root] ?? 0;
  return new Set((SCALE_INTERVALS[scale] ?? SCALE_INTERVALS.major).map((i) => (tonic + i) % 12));
}

const onGrid = (x: number): boolean => Math.abs(x / GRID_BEATS - Math.round(x / GRID_BEATS)) < 1e-3;

/** Checks a song against the request: structure, timing, range, monophony and techniques. */
export function validateSong(song: Song, req: GenerateRequest): SongReport {
  const errors: string[] = [];
  const warnings: string[] = [];

  if (song.bars !== req.bars) errors.push(`bars is ${song.bars} but the request asked for ${req.bars}`);
  if (song.bpm !== req.bpm) errors.push(`bpm is ${song.bpm} but the request asked for ${req.bpm}`);
  if (song.timeSignature.beats !== req.timeSignature.beats || song.timeSignature.beatUnit !== req.timeSignature.beatUnit) {
    errors.push(`timeSignature must be ${req.timeSignature.beats}/${req.timeSignature.beatUnit}`);
  }
  if (song.key.root !== req.key.root && pitchClassOf(song.key.root) !== pitchClassOf(req.key.root)) {
    errors.push(`key root must be ${req.key.root}`);
  }
  if (song.notes.length === 0) errors.push("the melody has no notes");
  if (song.title.trim().length === 0) warnings.push("missing title");

  const barBeats = beatsPerBar(req.timeSignature);
  const totalBeats = req.bars * barBeats;
  const { lowestMidi, highestMidi } = req.playableRange;
  const maxBend = maxBendFor(req.guitarType);

  // Sections: inside the song, in order, not overlapping.
  let lastEnd = 0;
  for (const s of song.sections) {
    if (s.startBar < 0 || s.bars < 1 || s.startBar + s.bars > req.bars) {
      errors.push(`section ${s.name} (startBar ${s.startBar}, bars ${s.bars}) is outside the ${req.bars}-bar song`);
    } else if (s.startBar < lastEnd) {
      errors.push(`section ${s.name} overlaps the previous section`);
    } else {
      lastEnd = s.startBar + s.bars;
    }
  }

  const notes = [...song.notes].sort((a, b) => a.startBeat - b.startBeat);
  const problems = new Map<string, number[]>();
  const flag = (kind: string, index: number) => {
    const list = problems.get(kind) ?? [];
    list.push(index);
    problems.set(kind, list);
  };

  notes.forEach((n, i) => {
    if (n.pitchMidi < lowestMidi || n.pitchMidi > highestMidi) flag(`pitch outside the playable range ${lowestMidi}-${highestMidi}`, i);
    if (n.startBeat < 0 || n.startBeat >= totalBeats) flag(`startBeat outside 0..${totalBeats}`, i);
    if (n.durationBeats <= 0) flag("durationBeats must be > 0", i);
    if (n.startBeat + n.durationBeats > totalBeats + 1e-6) flag(`note continues past the end of bar ${req.bars}`, i);
    if (!onGrid(n.startBeat) || !onGrid(n.durationBeats)) flag("timing not on the 1/24-beat grid (use 16ths, 8ths, triplets, etc.)", i);
    if (n.velocity < 1 || n.velocity > 127) flag("velocity outside 1-127", i);
    if (n.technique === "bend") {
      const amount = n.bendSemitones ?? 2;
      if (amount <= 0 || amount > maxBend) flag(`bendSemitones must be between 0.5 and ${maxBend} on this guitar`, i);
    }
    const prev = notes[i - 1];
    if (prev) {
      if (Math.abs(prev.startBeat - n.startBeat) < 1e-6) flag("two notes start at the same time (the melody must be monophonic)", i);
      else if (prev.startBeat + prev.durationBeats > n.startBeat + 1e-6) flag("note overlaps the previous note (the melody must be monophonic)", i);
      if ((n.technique === "hammerOn" && n.pitchMidi <= prev.pitchMidi) || (n.technique === "pullOff" && n.pitchMidi >= prev.pitchMidi)) {
        flag("hammerOn must go up / pullOff must go down from the previous note", i);
      }
      if ((n.technique === "hammerOn" || n.technique === "pullOff") && Math.abs(n.pitchMidi - prev.pitchMidi) > 5) {
        flag("hammerOn/pullOff span larger than 5 semitones", i);
      }
    } else if (n.technique === "hammerOn" || n.technique === "pullOff" || n.technique === "slide") {
      flag("the first note cannot be a hammerOn, pullOff or slide", i);
    }
  });
  for (const [kind, indices] of problems) {
    const shown = indices.slice(0, 6).map((i) => `#${i} (beat ${notes[i].startBeat})`).join(", ");
    errors.push(`${indices.length} note(s): ${kind} — ${shown}${indices.length > 6 ? ", …" : ""}`);
  }

  // Musical sanity (warnings only).
  if (notes.length > 0) {
    const pcs = scalePitchClasses(req.key.root, req.scale);
    const outside = notes.filter((n) => !pcs.has(((n.pitchMidi % 12) + 12) % 12)).length;
    if (outside / notes.length > 0.25) warnings.push(`${Math.round((outside / notes.length) * 100)}% of notes are outside ${req.key.root} ${req.scale}`);
    const covered = notes.reduce((sum, n) => sum + n.durationBeats, 0);
    if (covered / totalBeats < 0.2) warnings.push("the melody is very sparse");
    const lastBar = Math.floor(notes[notes.length - 1].startBeat / barBeats);
    if (lastBar < req.bars - 2) warnings.push(`the melody stops early (last note in bar ${lastBar + 1} of ${req.bars})`);
  }
  return { errors, warnings };
}
