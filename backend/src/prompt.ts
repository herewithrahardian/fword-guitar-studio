import { beatsPerBar, maxBendFor, type GenerateRequest, INFLUENCES } from "./contract.js";

const SCALE_NAMES: Record<string, string> = {
  major: "major (Ionian)", minor: "natural minor (Aeolian)", majorPentatonic: "major pentatonic", minorPentatonic: "minor pentatonic",
  blues: "blues (minor pentatonic + b5)", dorian: "Dorian", mixolydian: "Mixolydian", harmonicMinor: "harmonic minor",
};

const DIFFICULTY_NOTES: Record<string, string> = {
  beginner: "Beginner: mostly quarter and eighth notes, small steps, stay in frets 0-5 territory, very few techniques (an occasional slide or vibrato), no fast runs.",
  intermediate: "Intermediate: eighths with some sixteenths, a few slides, hammer-ons, pull-offs, vibrato and the odd bend; one or two position changes.",
  advanced: "Advanced: sixteenth-note phrases and triplets, expressive bends and vibrato, legato runs, wider range; still singable phrasing.",
  professional: "Professional: virtuosic but musical — fast legato and sixteenth/triplet runs where they fit the style, wide intervals, full bends, rhythmic variety.",
};

/**
 * Phrasing traits for each preset the app offers. The app names the guitarist that inspired a
 * preset, but only these generic traits reach the model, never a player's name, so it composes
 * in a general style instead of recalling anyone's actual licks. Kept in sync with
 * PlayerInfluence.traits in FWordCore.
 */
export const INFLUENCE_TRAITS: Record<(typeof INFLUENCES)[number], string> = {
  bluesPopSoul: "Laid-back blues-pop phrasing: short vocal-like phrases with plenty of space, minor pentatonic mixed with the major third and sixth, half- and whole-step bends with wide vibrato, slides into notes.",
  neoSoulLegato: "Neo-soul phrasing: syncopated sixteenths, hammer-on and pull-off flourishes, slides, chromatic approach notes and enclosures around chord tones, rests that let the groove breathe.",
  cascadingPentatonic: "Fluid pentatonic cascades: fast sextuplet runs that tumble down across octaves in a smooth legato, singing sustained notes with vibrato between the runs.",
  progShred: "Progressive-metal lead: alternate-picked sixteenth and sextuplet scale sequences in groups of four, harmonic or natural minor, wide range and leaps, long bent notes with vibrato at phrase ends.",
  jazzGospel: "Smooth jazz-gospel lines: eighth-note triplets, chromatic enclosures (a note above, then a half step below the target), blue-note curls, warm sustained notes, few bends.",
  psychedelicBlues: "Wild psychedelic blues: minor pentatonic with the flat fifth, big whole-step and step-and-a-half bends, wide vibrato, syncopated call-and-response phrases.",
  modernBluesRock: "Modern blues-rock: fast repeating pentatonic patterns in sixteenths and sextuplets, the blue flat fifth, pull-offs, aggressive bends with vibrato.",
  classicBluesRock: "Classic blues-rock: singing minor pentatonic phrases with the major third and sixth mixed in, eighth notes and triplets, bends to chord tones, steady vibrato, room between phrases.",
};

/** Genre idioms Claude may not apply on its own: general traits, never a particular song. */
export const GENRE_NOTES: Partial<Record<GenerateRequest["genre"], string>> = {
  dangdut:
    "Dangdut is Indonesian (orkes Melayu) music: a singing lead in minor, usually harmonic minor with the augmented second between the sixth and the leading tone, over chords such as i - iv - V7 - i; ornamented held notes (quick hammer-on / pull-off turns around the note, called cengkok), slides into notes, half-step bends and wide vibrato; phrases that start just after the beat with an eighth and two sixteenths, answered by the singer.",
};

export const SYSTEM_PROMPT = `You are the composer inside F WORD, an iPhone app that writes single-line guitar melodies.

You write ONE monophonic guitar melody as structured note data. The app turns your notes into standard notation, guitar TAB (it chooses strings and frets itself) and a virtual guitar performance, so every note you write will be read and played by a guitarist.

Originality: compose a new melody for this request. Do not quote, reproduce or closely paraphrase any existing song, riff, solo or melody (including famous hooks and licks), and do not name or reference real songs or artists. Generic idioms of a genre (a blues turnaround shape, a pentatonic run) are fine; recognisable tunes are not.

What makes a good result:
- Melody first: memorable motifs that repeat and develop (statement, repetition, variation, contrast), clear phrases of 2 or 4 bars with breathing room (rests) between them, a sense of arrival at section ends (land on chord tones / the tonic at cadences).
- It must sound like the requested genre, mood and melody style, and stay in the requested key and scale (chromatic passing notes are fine in moderation, e.g. blue notes in blues/rock).
- It must be idiomatic and playable on guitar at the given tempo and difficulty: sensible ranges, no awkward huge leaps in fast passages, techniques used where a guitarist would use them.
- The notes are only the guitar melody: no chord notes, no harmony notes, no bass line, no drums. Never two notes at the same time.
- Separately, list the chords the melody is written over in chords (symbols such as Am, Fmaj7, G/B, E7, Dsus2). If the request gives chords, copy them exactly and write the melody over them: chord tones on strong beats, other notes as passing or neighbour tones, notes a chord borrows from outside the key (e.g. Eb in C major) used in place of the key's version while that chord sounds.

Data rules (they are checked by software; a song that breaks them is sent back to you):
- Time is in quarter-note beats from the start of the song (beat 0). Every startBeat and durationBeats must be a multiple of 1/24 beat (use 0.25 for a 16th, 0.5 for an 8th, 1/3 for an 8th-note triplet, 0.75 for a dotted 8th, etc.). Write decimal values with enough precision (e.g. 0.3333333333 for 1/3).
- Notes are sorted by startBeat, never overlap (startBeat + durationBeats <= next startBeat) and never extend past the last bar. Gaps between notes are rests.
- pitchMidi is the SOUNDING MIDI pitch (middle C = 60) and must lie inside the playable range given in the request.
- velocity 1-127 (accent important notes, around 70-110 is typical).
- technique is one of normal, hammerOn, pullOff, slide, bend, vibrato, palmMute. hammerOn means the note is higher than the previous note and played legato on the same string; pullOff means lower; keep hammerOn/pullOff within 5 semitones. slide means sliding into this note from the previous one. The first note cannot be hammerOn, pullOff or slide.
- For bend, pitchMidi is the FRETTED pitch before the bend and bendSemitones is how far the string is bent up (1 = half step, 2 = whole step), so the note arrives at pitchMidi + bendSemitones. Choose it so that the bent-to pitch is in the key (e.g. fret D and bend 2 to reach E).
- sections cover the song in order without overlap, using the names intro, verse, preChorus, chorus, bridge, guitarSolo, outro; startBar is 0-based.
- Copy bpm, bars, timeSignature, key and scale exactly from the request.`;

export function userPrompt(req: GenerateRequest): string {
  const barBeats = beatsPerBar(req.timeSignature);
  const total = req.bars * barBeats;
  const capo = req.capo > 0 ? `capo at fret ${req.capo}` : "no capo";
  const structure =
    req.bars >= 8
      ? `Give it a song structure that suits ${req.bars} bars (for example intro / verse / chorus / outro; include a guitarSolo section only if it suits the style).`
      : `With only ${req.bars} bars, one section (usually verse or chorus) is enough.`;
  return [
    "Compose a new guitar melody for this request:",
    "```json",
    JSON.stringify(req, null, 2),
    "```",
    `- Genre: ${req.genre}; mood: ${req.mood}; melody style: ${req.style}.`,
    `- Key: ${req.key.root} ${req.key.mode}, scale: ${SCALE_NAMES[req.scale] ?? req.scale}.`,
    `- Tempo ${req.bpm} BPM in ${req.timeSignature.beats}/${req.timeSignature.beatUnit}: one bar = ${barBeats} quarter-note beats, the song is ${req.bars} bars = ${total} beats (the last note must end by beat ${total}).`,
    `- Guitar: ${req.guitarType}, tuning ${req.tuning.name} (open strings low to high, MIDI ${req.tuning.openStringsMidi.join(", ")}), ${capo}. Playable sounding range: MIDI ${req.playableRange.lowestMidi}-${req.playableRange.highestMidi}. Maximum bend on this guitar: ${maxBendFor(req.guitarType)} semitones.`,
    `- ${DIFFICULTY_NOTES[req.difficulty]}`,
    `- ${structure}`,
    ...(req.chords && req.chords.length > 0
      ? [
          `- Chords (fixed by the user; copy them into chords unchanged): ${req.chords
            .map((c) => `${c.symbol} at beat ${round(c.startBeat)} for ${round(c.durationBeats)} beats`)
            .join(", ")}.`,
        ]
      : ["- Choose a chord progression that suits the genre and mood, and list it in chords (start beats from 0, covering the song)."]),
    ...(GENRE_NOTES[req.genre] ? [`- ${GENRE_NOTES[req.genre]} Use these as general traits of the genre only; the melody itself must be new.`] : []),
    ...(req.influence
      ? [`- Phrasing: ${INFLUENCE_TRAITS[req.influence]} Use these as general stylistic traits only; the melody itself must be new.`]
      : []),
    "Give the melody a short, original title (no real song titles).",
  ].join("\n");
}

const round = (x: number) => Math.round(x * 1000) / 1000;

export function repairPrompt(errors: string[]): string {
  return [
    "The song you returned breaks these rules (note numbers count from 0 after sorting by startBeat):",
    ...errors.map((e) => `- ${e}`),
    "Return the complete corrected song. Keep the melody and its character as close as possible; change only what is needed to fix the problems.",
  ].join("\n");
}
