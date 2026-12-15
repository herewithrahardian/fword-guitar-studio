import { test } from "node:test";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { buildServer, RateLimiter, type ServerConfig } from "../src/server.js";

import { ComposeError, type ClaudeCall } from "../src/composer.js";
import { baseConfig, loadFixtures } from "./helpers.js";

const [f] = loadFixtures();

async function withServer(overrides: Partial<ServerConfig>, run: (base: string) => Promise<void>) {
  const call: ClaudeCall = async () => ({ model: "claude-opus-5-5", stop_reason: "end_turn", parsed_output: f.song, content: [] });
  const server = buildServer({ ...baseConfig(call), ...overrides });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address() as AddressInfo;
  try {
    await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}

const post = (base: string, body: unknown, token = "t0ken") =>
  fetch(`${base}/v1/generate`, { method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` }, body: JSON.stringify(body) });

test("health reports model and contract version", () =>
  withServer({}, async (base) => {
    const res = await fetch(`${base}/health`, { headers: { Authorization: "Bearer t0ken" } });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), {
      status: "ok",
      model: "claude-opus-5-5",
      contractVersion: 1,
      features: { generate: true, linkInfo: true, transcription: false, maxUploadMB: 25 },
    });
  }));

test("generate returns the contract response", () =>
  withServer({}, async (base) => {
    const res = await post(base, f.request);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.contractVersion, 1);
    assert.equal(body.model, "claude-opus-5-5");
    assert.equal(body.song.notes.length, f.song.notes.length);
  }));

test("rejects missing or wrong access token", () =>
  withServer({}, async (base) => {
    assert.equal((await post(base, f.request, "nope")).status, 401);
    assert.equal((await fetch(`${base}/health`)).status, 401);
  }));

test("rejects invalid requests before calling Claude", () => {
  let called = false;
  return withServer({ call: async () => { called = true; throw new Error("should not be called"); } }, async (base) => {
    const bad = { ...f.request, bpm: 400 };
    const res = await post(base, bad);
    assert.equal(res.status, 400);
    const body = await res.json();
    assert.equal(body.error.code, "invalid_request");
    assert.match(body.error.message, /bpm/);
    const notJSON = await fetch(`${base}/v1/generate`, { method: "POST", headers: { Authorization: "Bearer t0ken" }, body: "{" });
    assert.equal(notJSON.status, 400);
    const huge = await post(base, { pad: "x".repeat(40_000) });
    assert.equal(huge.status, 413);
    assert.equal(called, false);
  });
});

test("passes Claude errors on as JSON error bodies", () =>
  withServer({ call: async () => { throw new ComposeError("refused", 422, "declined"); } }, async (base) => {
    const res = await post(base, f.request);
    assert.equal(res.status, 422);
    assert.deepEqual(await res.json(), { error: { code: "refused", message: "declined" } });
  }));

test("rate limits per client", () =>
  withServer({ rateLimit: 2 }, async (base) => {
    assert.equal((await post(base, f.request)).status, 200);
    assert.equal((await post(base, f.request)).status, 200);
    const third = await post(base, f.request);
    assert.equal(third.status, 429);
    assert.equal((await third.json()).error.code, "rate_limited");
  }));

test("rate limiter window resets", () => {
  let now = 0;
  const limiter = new RateLimiter(1, 1000, () => now);
  assert.equal(limiter.allow("a"), true);
  assert.equal(limiter.allow("a"), false);
  assert.equal(limiter.allow("b"), true);
  now = 1001;
  assert.equal(limiter.allow("a"), true);
});

test("unknown routes and methods", () =>
  withServer({}, async (base) => {
    assert.equal((await fetch(`${base}/nope`)).status, 404);
    assert.equal((await fetch(`${base}/v1/generate`, { headers: { Authorization: "Bearer t0ken" } })).status, 405);
  }));
