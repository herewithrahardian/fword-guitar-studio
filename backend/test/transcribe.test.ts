import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer, type IncomingMessage } from "node:http";
import type { AddressInfo } from "node:net";
import type { ClaudeCall } from "../src/composer.js";
import { baseConfig, serve } from "./helpers.js";

const notes = [
  { pitch: 64, onset: 0.01, offset: 0.58, confidence: 0.9, velocity: 0.8 },
  { pitch: 67, onset: 0.59, offset: 1.2, confidence: 0.85, velocity: 0.75 },
];
const okResult = { notes, separation: "demucs", stem: "vocals", durationSeconds: 7.3, noteEventsDetected: 30, warnings: [], bleedNotesRemoved: 2 };

interface Seen { path: string; token: string | undefined; bytes: number }

/** A stand-in for the Python transcriber. */
async function fakeTranscriber(respond: (req: IncomingMessage, body: Buffer) => [number, unknown], run: (url: string, seen: Seen[]) => Promise<void>) {
  const seen: Seen[] = [];
  const server = createServer(async (req, res) => {
    const chunks: Buffer[] = [];
    for await (const c of req) chunks.push(c as Buffer);
    const body = Buffer.concat(chunks);
    seen.push({ path: req.url ?? "", token: req.headers["x-transcriber-token"] as string | undefined, bytes: body.length });
    const [status, json] = respond(req, body);
    res.writeHead(status, { "Content-Type": "application/json" });
    res.end(typeof json === "string" ? json : JSON.stringify(json));
  });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address() as AddressInfo;
  try {
    await run(`http://127.0.0.1:${port}`, seen);
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}

const noClaude: ClaudeCall = async () => { throw new Error("no"); };

function withBackend(transcriberURL: string, run: (post: (body: Buffer, opts?: { stem?: string; type?: string; token?: string }) => Promise<Response>) => Promise<void>, extra: { maxBytes?: number; rate?: number } = {}) {
  const config = {
    ...baseConfig(noClaude),
    transcriber: { url: transcriberURL, token: "secret-tx", maxBytes: extra.maxBytes ?? 1024 * 1024, timeoutMs: 5000 },
    transcriberFetch: fetch,
    transcribeRateLimit: extra.rate ?? 100,
  };
  return serve(config, (base) =>
    run((body, opts = {}) =>
      fetch(`${base}/v1/transcribe${opts.stem ? `?stem=${opts.stem}` : ""}`, {
        method: "POST",
        headers: { "Content-Type": opts.type ?? "audio/mpeg", Authorization: `Bearer ${opts.token ?? "t0ken"}` },
        body: new Uint8Array(body),
      }),
    ),
  );
}

const audio = Buffer.alloc(5000, 7);

test("forwards the audio with the shared token and returns the notes", () =>
  fakeTranscriber(() => [200, okResult], (url, seen) =>
    withBackend(url, async (post) => {
      const res = await post(audio, { stem: "vocals" });
      assert.equal(res.status, 200);
      assert.deepEqual(await res.json(), okResult);
      assert.deepEqual(seen, [{ path: "/transcribe?stem=vocals", token: "secret-tx", bytes: 5000 }]);
    })));

test("passes the transcriber's warnings on; an older transcriber without them gives none", () => {
  let calls = 0;
  return fakeTranscriber(
    () => ++calls === 1
      ? [200, { ...okResult, stem: "harmonic", separation: "hpss", warnings: ["Demucs is not installed on this server, so vocals stay in."] }]
      : [200, { notes, separation: "demucs", stem: "guitar", durationSeconds: 7.3, noteEventsDetected: 30 }],
    (url) =>
      withBackend(url, async (post) => {
        const first = await (await post(audio, { stem: "guitar" })).json();
        assert.deepEqual(first.warnings, ["Demucs is not installed on this server, so vocals stay in."]);
        const second = await (await post(audio, { stem: "guitar" })).json();
        assert.deepEqual([second.warnings, second.bleedNotesRemoved], [[], 0]);
      }));
});

test("no guitar in the song is the user's 422 with the transcriber's message", () =>
  fakeTranscriber(
    () => [422, { error: { code: "no_guitar", message: "No guitar was found in this recording. To transcribe the sung melody instead, choose Vocals." } }],
    (url) =>
      withBackend(url, async (post) => {
        const res = await post(audio, { stem: "guitar" });
        assert.equal(res.status, 422);
        assert.equal((await res.json()).error.code, "no_guitar");
      })));

test("checks auth, stem, content type, size and empty bodies before forwarding", () =>
  fakeTranscriber(() => [200, okResult], (url, seen) =>
    withBackend(url, async (post) => {
      assert.equal((await post(audio, { token: "x" })).status, 401);
      assert.equal((await post(audio, { stem: "drums" })).status, 400);
      const wrongType = await post(audio, { type: "text/html" });
      assert.equal(wrongType.status, 415);
      assert.equal((await post(Buffer.alloc(0))).status, 400);
      const big = await post(Buffer.alloc(2 * 1024 * 1024));
      assert.equal(big.status, 413);
      assert.match((await big.json()).error.message, /at most 1 MB/);
      assert.equal(seen.length, 0);
      // The lead-guitar stem is passed through to the transcriber.
      assert.equal((await post(audio, { stem: "guitar" })).status, 200);
      assert.equal(seen.length, 1);
      assert.match(seen[0].path, /stem=guitar$/);
    })));

test("passes the transcriber's own errors on", () =>
  fakeTranscriber(() => [422, { error: { code: "no_melody", message: "No clear melody was found in this audio." } }], (url) =>
    withBackend(url, async (post) => {
      const res = await post(audio);
      assert.equal(res.status, 422);
      assert.deepEqual(await res.json(), { error: { code: "no_melody", message: "No clear melody was found in this audio." } });
    })));

test("busy, token mismatch, crashes and bad answers are mapped", async () => {
  const cases: [number, unknown, number, string][] = [
    [503, { error: { code: "busy", message: "busy" } }, 503, "transcriber_busy"],
    [401, { error: { code: "unauthorized", message: "x" } }, 502, "server_misconfigured"],
    [500, { error: { code: "transcriber_error", message: "Traceback ..." } }, 502, "transcriber_error"],
    [200, "not json", 502, "transcriber_error"],
    [200, { notes: [{ pitch: 500 }] }, 502, "transcriber_error"],
  ];
  for (const [status, body, expected, code] of cases) {
    await fakeTranscriber(() => [status, body], (url) =>
      withBackend(url, async (post) => {
        const res = await post(audio);
        assert.equal(res.status, expected, code);
        const json = await res.json();
        assert.equal(json.error.code, code);
        assert.doesNotMatch(json.error.message, /Traceback/);
      }));
  }
});

test("not configured or unreachable transcriber", async () => {
  await withBackend("", async (post) => {
    const res = await post(audio);
    assert.equal(res.status, 503);
    assert.equal((await res.json()).error.code, "transcriber_not_configured");
  });
  await withBackend("http://127.0.0.1:1", async (post) => {
    const res = await post(audio);
    assert.equal(res.status, 503);
    assert.equal((await res.json()).error.code, "transcriber_unavailable");
  });
});

test("rate limits transcriptions separately", () =>
  fakeTranscriber(() => [200, okResult], (url) =>
    withBackend(url, async (post) => {
      assert.equal((await post(audio)).status, 200);
      assert.equal((await post(audio)).status, 429);
    }, { rate: 1 })));
