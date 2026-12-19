// JSON contract between the F WORD iOS app and this server (contract version 1).
// Mirrors Packages/FWordCore/Sources/FWordCore/AI/AIContract.swift. See docs/AI_CONTRACT.md.
import { z } from "zod";

export const CONTRACT_VERSION = 1;

export const GENRES = ["pop", "rock", "alternativeRock", "indie", "blues", "jazz", "metal", "acoustic", "ambient", "folk", "cinematic", "dangdut"] as const;
export const MOODS = ["sad", "dark", "romantic", "happy", "melancholic", "emotional", "mysterious", "energetic", "peaceful"] as const;
export const STYLES = ["emotionalLead", "guitarHook", "mainMelody", "guitarSolo", "bluesLicks", "melodicRiff", "ambientLead"] as const;
export const SCALES = ["major", "minor", "majorPentatonic", "minorPentatonic", "blues", "dorian", "mixolydian", "harmonicMinor"] as const;
export const DIFFICULTIES = ["beginner", "intermediate", "advanced", "professional"] as const;
export const GUITAR_TYPES = ["cleanElectric", "overdriveElectric", "distortionElectric", "acousticSteel", "classicalNylon"] as const;
export const TECHNIQUES = ["normal", "hammerOn", "pullOff", "slide", "bend", "vibrato", "palmMute"] as const;
export const SECTION_NAMES = ["intro", "verse", "preChorus", "chorus", "bridge", "guitarSolo", "outro"] as const;
export const KEY_MODES = ["major", "minor"] as const;
/** Phrasing presets the app can send (PlayerInfluence in FWordCore). */
export const INFLUENCES = ["bluesPopSoul", "neoSoulLegato", "cascadingPentatonic", "progShred", "jazzGospel", "psychedelicBlues", "modernBluesRock", "classicBluesRock"] as const;
export const NOTE_NAMES = ["C", "C#", "Db", "D", "D#", "Eb", "E", "F", "F#", "Gb", "G", "G#", "Ab", "A", "A#", "Bb", "B"] as const;

/** Rhythmic grid: 1/24 of a quarter note (32nd notes and triplets fit exactly). */
export const GRID_BEATS = 1 / 24;

const int = () => z.number().int();

/** A chord symbol over a span of the song (the harmony under the guitar line). */
export const ChordSpanSchema = z.object({
  symbol: z.string(),
  startBeat: z.number(),
  durationBeats: z.number(),
});
export type ChordSpan = z.infer<typeof ChordSpanSchema>;

/** Chord symbols the app reads: a root A–G, then the chord type and an optional slash bass. */
export const CHORD_SYMBOL = /^[A-G][#b]?[A-Za-z0-9#b+°ø()/\-]{0,20}$/;

/** What the app sends to POST /v1/generate. Validated strictly before anything reaches Claude. */
export const GenerateRequestSchema = z.object({
  contractVersion: z.literal(CONTRACT_VERSION),
  genre: z.enum(GENRES),
  mood: z.enum(MOODS),
  style: z.enum(STYLES),
  key: z.object({ root: z.enum(NOTE_NAMES), mode: z.enum(KEY_MODES) }),
  scale: z.enum(SCALES),
  bpm: int().min(40).max(220),
  timeSignature: z.object({ beats: int().min(1).max(16), beatUnit: z.union([z.literal(2), z.literal(4), z.literal(8), z.literal(16)]) }),
  bars: int().min(1).max(64),
  difficulty: z.enum(DIFFICULTIES),
  guitarType: z.enum(GUITAR_TYPES),
  tuning: z.object({ name: z.string().max(60), openStringsMidi: z.array(int().min(24).max(76)).length(6) }),
  capo: int().min(0).max(12),
  playableRange: z.object({ lowestMidi: int().min(20).max(100), highestMidi: int().min(30).max(110) }),
  influence: z.enum(INFLUENCES).optional(),
  /** Chords the user chose on the chord pad (laid over the bars). The melody is written over them. */
  chords: z
    .array(
      z.object({
        symbol: z.string().regex(CHORD_SYMBOL),
        startBeat: z.number().min(0),
        durationBeats: z.number().positive(),
      }),
    )
    .max(256)
    .optional(),
});
export type GenerateRequest = z.infer<typeof GenerateRequestSchema>;

/**
 * Shape Claude must return (enforced with structured outputs). Only types and enums live here:
 * numeric limits are checked afterwards by validateSong(), so a near-miss can be repaired
 * instead of failing JSON parsing.
 */
export const SongSchema = z.object({
  title: z.string(),
  genre: z.enum(GENRES),
  key: z.object({ root: z.enum(NOTE_NAMES), mode: z.enum(KEY_MODES) }),
  scale: z.enum(SCALES),
  bpm: int(),
  timeSignature: z.object({ beats: int(), beatUnit: int() }),
  bars: int(),
  sections: z.array(z.object({ name: z.enum(SECTION_NAMES), startBar: int(), bars: int() })),
  notes: z.array(
    z.object({
      pitchMidi: int(),
      startBeat: z.number(),
      durationBeats: z.number(),
      velocity: int(),
      technique: z.enum(TECHNIQUES),
      bendSemitones: z.number().optional(),
    }),
  ),
  /** The chords the melody is written over (the user's, copied, or ones the model chose). */
  chords: z.array(ChordSpanSchema),
});
export type Song = z.infer<typeof SongSchema>;

/** What the server returns on success. */
export interface GenerateResponse {
  song: Song;
  model: string;
  contractVersion: number;
}

export interface ErrorBody {
  error: { code: string; message: string };
}

export const maxBendFor = (guitarType: GenerateRequest["guitarType"]): number =>
  guitarType === "acousticSteel" || guitarType === "classicalNylon" ? 1 : 3;

/** Length of one bar in quarter-note beats (6/8 = 3, 3/4 = 3, 4/4 = 4). */
export const beatsPerBar = (ts: { beats: number; beatUnit: number }): number => (ts.beats * 4) / ts.beatUnit;
