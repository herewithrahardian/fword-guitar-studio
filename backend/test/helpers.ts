import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { GenerateRequestSchema, SongSchema, type GenerateRequest, type Song } from "../src/contract.js";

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
