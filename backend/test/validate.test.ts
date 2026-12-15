import { test } from "node:test";
import assert from "node:assert/strict";
import { validateSong } from "../src/validate.js";
import { clone, loadFixtures } from "./helpers.js";

const fixtures = loadFixtures();

test("fixtures exist for several meters, keys and tunings", () => {
  assert.ok(fixtures.length >= 4);
});

for (const f of fixtures) {
  test(`songs produced by the app's own core pass server validation: ${f.name}`, () => {
    const report = validateSong(f.song, f.request);
    assert.deepEqual(report.errors, []);
  });
}

test("rejects wrong bars, tempo and meter", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.bars = f.request.bars + 1;
  song.bpm = f.request.bpm + 10;
  song.timeSignature = { beats: 7, beatUnit: 8 };
  const { errors } = validateSong(song, f.request);
  assert.equal(errors.length, 3);
});

test("rejects pitches outside the playable range", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.notes[0].pitchMidi = f.request.playableRange.highestMidi + 5;
  song.notes[1].pitchMidi = f.request.playableRange.lowestMidi - 1;
  const { errors } = validateSong(song, f.request);
  assert.ok(errors.some((e) => e.startsWith("2 note(s): pitch outside")), errors.join("\n"));
});

test("rejects chords and overlaps (monophony)", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.notes.push({ ...song.notes[0], pitchMidi: song.notes[0].pitchMidi + 4 });
  song.notes[2].durationBeats += 8;
  const { errors } = validateSong(song, f.request);
  assert.ok(errors.some((e) => e.includes("same time")), errors.join("\n"));
  assert.ok(errors.some((e) => e.includes("overlaps")), errors.join("\n"));
});

test("rejects off-grid timing and notes past the end", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.notes[0].durationBeats = 0.3;
  const last = song.notes[song.notes.length - 1];
  last.durationBeats = 100;
  const { errors } = validateSong(song, f.request);
  assert.ok(errors.some((e) => e.includes("grid")));
  assert.ok(errors.some((e) => e.includes("past the end")));
});

test("accepts triplets written as decimals", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.notes = [
    { pitchMidi: 64, startBeat: 0, durationBeats: 0.3333333333, velocity: 90, technique: "normal" },
    { pitchMidi: 67, startBeat: 0.3333333333, durationBeats: 0.3333333333, velocity: 90, technique: "normal" },
    { pitchMidi: 69, startBeat: 0.6666666667, durationBeats: 0.3333333333, velocity: 90, technique: "normal" },
    { pitchMidi: 67, startBeat: 1, durationBeats: 1, velocity: 90, technique: "vibrato" },
  ];
  song.sections = [];
  assert.deepEqual(validateSong(song, f.request).errors, []);
});

test("checks technique rules: bends limited by guitar, legato direction, first note", () => {
  const acoustic = fixtures.find((f) => f.request.guitarType === "acousticSteel")!;
  const song = clone(acoustic.song);
  song.notes[0].technique = "slide";
  song.notes[1].technique = "bend";
  song.notes[1].bendSemitones = 2;
  song.notes[2].technique = "hammerOn";
  song.notes[2].pitchMidi = song.notes[1].pitchMidi - 2;
  const { errors } = validateSong(song, acoustic.request);
  assert.ok(errors.some((e) => e.includes("first note")), errors.join("\n"));
  assert.ok(errors.some((e) => e.includes("bendSemitones")), errors.join("\n"));
  assert.ok(errors.some((e) => e.includes("hammerOn must go up")), errors.join("\n"));
});

test("sections must fit the song in order", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.sections = [
    { name: "verse", startBar: 0, bars: 4 },
    { name: "chorus", startBar: 2, bars: 4 },
    { name: "outro", startBar: 6, bars: 10 },
  ];
  const { errors } = validateSong(song, f.request);
  assert.equal(errors.filter((e) => e.startsWith("section")).length, 2);
});

test("warns (not fails) when many notes are out of key", () => {
  const f = fixtures[0];
  const song = clone(f.song);
  song.notes = song.notes.map((n) => ({ ...n, pitchMidi: n.pitchMidi + 1, technique: "normal" as const }));
  const report = validateSong(song, f.request);
  assert.ok(report.warnings.some((w) => w.includes("outside")));
});
