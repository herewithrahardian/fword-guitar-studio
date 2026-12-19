import { test } from "node:test";
import assert from "node:assert/strict";
import Anthropic from "@anthropic-ai/sdk";
import type { BetaContentBlock, BetaMessageParam } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import { ComposeError, compose, mapClaudeError, normalise, type ClaudeReply } from "../src/composer.js";
import { userPrompt } from "../src/prompt.js";
import { clone, loadFixtures } from "./helpers.js";
import type { Song } from "../src/contract.js";

const [f] = loadFixtures();

const reply = (song: Song | null, extra: Partial<ClaudeReply> = {}): ClaudeReply => ({
  model: "claude-opus-5-5",
  stop_reason: "end_turn",
  parsed_output: song,
  content: [{ type: "text", text: JSON.stringify(song), citations: null } as unknown as BetaContentBlock],
  ...extra,
});

test("returns a valid song in contract form with the model that served it", async () => {
  const seen: BetaMessageParam[][] = [];
  const result = await compose(f.request, async (m) => {
    seen.push(clone(m));
    return reply(f.song, { model: "claude-opus-5" });
  });
  assert.equal(result.attempts, 1);
  assert.equal(result.response.contractVersion, 1);
  assert.equal(result.response.model, "claude-opus-5");
  assert.equal(result.response.song.notes.length, f.song.notes.length);
  assert.equal(seen.length, 1);
  assert.equal(seen[0][0].role, "user");
});

test("asks Claude to repair a song that breaks the rules, keeping the assistant turn", async () => {
  const broken = clone(f.song);
  broken.notes[0].pitchMidi = 20;
  const calls: BetaMessageParam[][] = [];
  const result = await compose(f.request, async (m) => {
    calls.push(clone(m));
    return reply(calls.length === 1 ? broken : f.song);
  });
  assert.equal(result.attempts, 2);
  assert.equal(calls[1].length, 3);
  assert.equal(calls[1][1].role, "assistant");
  assert.match(String(calls[1][2].content), /pitch outside the playable range/);
});

test("gives up after one failed repair", async () => {
  const broken = clone(f.song);
  broken.bpm = 999;
  await assert.rejects(compose(f.request, async () => reply(broken)), (e: unknown) => e instanceof ComposeError && e.code === "invalid_output");
});

test("handles refusals and truncated answers explicitly", async () => {
  await assert.rejects(
    compose(f.request, async () => reply(null, { stop_reason: "refusal", stop_details: { category: "general_harms" } })),
    (e: unknown) => e instanceof ComposeError && e.code === "refused" && e.httpStatus === 422,
  );
  await assert.rejects(
    compose(f.request, async () => reply(null, { stop_reason: "max_tokens" })),
    (e: unknown) => e instanceof ComposeError && e.code === "invalid_output",
  );
  await assert.rejects(compose(f.request, async () => reply(null)), (e: unknown) => e instanceof ComposeError && e.code === "invalid_output");
});

test("maps SDK errors to app-facing codes without leaking secrets", () => {
  const headers = new Headers();
  assert.equal(mapClaudeError(new Anthropic.AuthenticationError(401, { message: "invalid x-api-key" }, "invalid x-api-key", headers)).code, "server_misconfigured");
  assert.doesNotMatch(mapClaudeError(new Anthropic.AuthenticationError(401, {}, "invalid x-api-key", headers)).message, /x-api-key/);
  assert.equal(mapClaudeError(new Anthropic.RateLimitError(429, {}, "slow down", headers)).code, "rate_limited");
  assert.equal(mapClaudeError(new Anthropic.APIConnectionTimeoutError()).code, "timeout");
  assert.equal(mapClaudeError(new Error("boom")).code, "internal");
});

test("normalise sorts notes and snaps times to the 1/24-beat grid", () => {
  const song = clone(f.song);
  song.notes.reverse();
  song.notes[0].startBeat += 1e-9;
  song.title = "  ";
  const n = normalise(song);
  assert.equal(n.title, "Untitled Melody");
  for (let i = 1; i < n.notes.length; i++) assert.ok(n.notes[i].startBeat >= n.notes[i - 1].startBeat);
  for (const note of n.notes) assert.equal(Math.round(note.startBeat * 24), note.startBeat * 24);
});

test("prompt carries every request parameter and the originality rule lives in the system prompt", async () => {
  const p = userPrompt(f.request);
  for (const value of [f.request.genre, f.request.mood, f.request.style, f.request.scale, String(f.request.bpm), f.request.tuning.name]) {
    assert.ok(p.includes(value), value);
  }
  const { SYSTEM_PROMPT } = await import("../src/prompt.js");
  assert.match(SYSTEM_PROMPT, /Do not quote, reproduce or closely paraphrase any existing song/);
});

test("an influence adds its generic traits to the prompt, never a player's name", async () => {
  const { INFLUENCE_TRAITS } = await import("../src/prompt.js");
  const { GenerateRequestSchema, INFLUENCES } = await import("../src/contract.js");
  assert.ok(!userPrompt(f.request).includes("Phrasing:"));
  const names = ["Mayer", "Asato", "Johnson", "Petrucci", "Jezzro", "Hendrix", "Bonamassa", "Clapton"];
  for (const influence of INFLUENCES) {
    const req = GenerateRequestSchema.parse({ ...f.request, influence });
    const p = userPrompt(req);
    assert.ok(p.includes(INFLUENCE_TRAITS[influence]), influence);
    for (const name of names) assert.ok(!p.includes(name), `${influence} prompt names ${name}`);
  }
  assert.throws(() => GenerateRequestSchema.parse({ ...f.request, influence: "someGuitarist" }));
});

test("influence traits match the ones the apps show (FWordCore PlayerInfluence)", async (t) => {
  const { INFLUENCE_TRAITS } = await import("../src/prompt.js");
  const { existsSync, readFileSync } = await import("node:fs");
  const { fileURLToPath } = await import("node:url");
  const { join } = await import("node:path");
  // Compiled tests run from backend/dist/test; the Swift core sits at the repository root.
  const path = join(fileURLToPath(new URL(".", import.meta.url)), "..", "..", "..", "Packages", "FWordCore", "Sources", "FWordCore", "Generator", "PlayerInfluence.swift");
  if (!existsSync(path)) return t.skip("FWordCore sources are not in this checkout");
  const swift = readFileSync(path, "utf8");
  const block = swift.split("public var traits")[1].split("public var suggested")[0];
  const found = Object.fromEntries([...block.matchAll(/case \.(\w+):\n\s+"([^"]+)"/g)].map((m) => [m[1], m[2]]));
  assert.deepEqual(found, INFLUENCE_TRAITS);
});

test("dangdut is accepted and its genre idioms go into the prompt", async () => {
  const { GENRE_NOTES } = await import("../src/prompt.js");
  const { GenerateRequestSchema } = await import("../src/contract.js");
  const req = GenerateRequestSchema.parse({ ...f.request, genre: "dangdut" });
  const p = userPrompt(req);
  assert.ok(p.includes("Genre: dangdut"));
  assert.ok(p.includes(GENRE_NOTES.dangdut!));
  assert.match(p, /general traits of the genre only; the melody itself must be new/);
  // Other genres get no extra line.
  assert.ok(!userPrompt(f.request).includes("general traits of the genre"));
});

test("the server's genres are the apps' genres (FWordCore Genre)", async (t) => {
  const { GENRES } = await import("../src/contract.js");
  const { existsSync, readFileSync } = await import("node:fs");
  const { fileURLToPath } = await import("node:url");
  const { join } = await import("node:path");
  const path = join(fileURLToPath(new URL(".", import.meta.url)), "..", "..", "..", "Packages", "FWordCore", "Sources", "FWordCore", "Model", "Parameters.swift");
  if (!existsSync(path)) return t.skip("FWordCore sources are not in this checkout");
  const swift = readFileSync(path, "utf8");
  const cases = swift.split("public enum Genre")[1].split("\n").find((l) => l.trim().startsWith("case "))!;
  assert.deepEqual(cases.trim().slice(5).split(",").map((c) => c.trim()), [...GENRES]);
});

test("the user's chords win over the model's, and the model's chords are cleaned", () => {
  const chordCase = loadFixtures().find((x) => x.request.chords && x.request.chords.length > 0);
  assert.ok(chordCase, "a fixture with a chord progression");
  const song = clone(chordCase.song);
  song.chords = [{ symbol: "Bb", startBeat: 0, durationBeats: 32 }];
  assert.deepEqual(normalise(song, chordCase.request).chords, chordCase.request.chords);

  const free = clone(f.song);
  free.chords = [
    { symbol: " Am7 ", startBeat: 4.01, durationBeats: 4 },
    { symbol: "not a chord", startBeat: 0, durationBeats: 4 },
    { symbol: "E7", startBeat: 0, durationBeats: 4 },
    { symbol: "C", startBeat: 1000, durationBeats: 4 },
  ];
  const n = normalise(free, f.request);
  assert.deepEqual(n.chords.map((c) => c.symbol), ["E7", "Am7"]);
  assert.equal(n.chords[1].startBeat, 4);
});

test("the prompt lists fixed chords, or asks the model to choose them", () => {
  const chordCase = loadFixtures().find((x) => x.request.chords && x.request.chords.length > 0)!;
  const fixed = userPrompt(chordCase.request);
  assert.match(fixed, /fixed by the user/);
  assert.match(fixed, /Am7 at beat 8 for 4 beats/);
  assert.match(userPrompt(f.request), /Choose a chord progression/);
});
