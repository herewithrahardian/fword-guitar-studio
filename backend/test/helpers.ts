import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import type { AddressInfo } from "node:net";
import { GenerateRequestSchema, SongSchema, type GenerateRequest, type Song } from "../src/contract.js";
import type { ClaudeCall } from "../src/composer.js";
import { buildServer, type ServerConfig } from "../src/server.js";

// Fixtures are written by tools/contract-fixtures from the Swift core used by the iOS app.
const fixtureDir = join(fileURLToPath(new URL(".", import.meta.url)), "..", "..", "test", "fixtures");

export interface Fixture {
  name: string;
  request: GenerateRequest;
  song: Song;
}

export function loadFixtures(): Fixture[] {
  return readdirSync(fixtureDir)
    .filter((f) => f.endsWith(".json"))
    .map((f) => {
      const raw = JSON.parse(readFileSync(join(fixtureDir, f), "utf8"));
      return { name: f, request: GenerateRequestSchema.parse(raw.request), song: SongSchema.parse(raw.song) };
    });
}

export const clone = <T>(x: T): T => structuredClone(x);

/** A server config with fakes everywhere: nothing reaches Claude, the network or a transcriber. */
export function baseConfig(call: ClaudeCall): ServerConfig {
  return {
    accessToken: "t0ken",
    rateLimit: 100,
    rateWindowMs: 60_000,
    model: "claude-opus-5-5",
    call,
    log: () => {},
    linkRateLimit: 100,
    linkCall: async () => { throw new Error("link call not expected"); },
    linkEnv: {},
    fetcher: async () => { throw new Error("network not expected"); },
    transcribeRateLimit: 100,
    transcriber: { url: "", token: "", maxBytes: 25 * 1024 * 1024, timeoutMs: 5000 },
    transcriberFetch: async () => { throw new Error("transcriber not expected"); },
  };
}

export async function serve(config: ServerConfig, run: (base: string) => Promise<void>) {
  const server = buildServer(config);
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address() as AddressInfo;
  try {
    await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((r) => server.close(() => r()));
  }
}
