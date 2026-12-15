// F WORD AI server. Endpoints:
//   GET  /health        -> { status, model, contractVersion }
//   POST /v1/generate   -> { song, model, contractVersion }  (body: contract Request)
// Errors are always { error: { code, message } }.
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { pathToFileURL } from "node:url";
import { CONTRACT_VERSION, GenerateRequestSchema, type ErrorBody } from "./contract.js";
import { ComposeError, anthropicCall, compose, defaultComposerOptions, type ClaudeCall } from "./composer.js";

export interface ServerConfig {
  /** Shared secret the app sends as "Authorization: Bearer <token>". Empty = no auth (local dev only). */
  accessToken: string;
  /** Generations per client IP per window. */
  rateLimit: number;
  rateWindowMs: number;
  model: string;
  call: ClaudeCall;
  log: (line: string) => void;
}

const MAX_BODY_BYTES = 16 * 1024;

export function configFromEnv(env: NodeJS.ProcessEnv = process.env): ServerConfig {
  const opts = defaultComposerOptions(env);
  return {
    accessToken: env.FWORD_ACCESS_TOKEN ?? "",
    rateLimit: Number(env.FWORD_RATE_LIMIT) || 20,
    rateWindowMs: 60 * 60 * 1000,
    model: opts.model,
    call: anthropicCall(opts),
    log: (line) => console.log(line),
  };
}

function send(res: ServerResponse, status: number, body: unknown) {
  const data = JSON.stringify(body);
  res.writeHead(status, { "Content-Type": "application/json; charset=utf-8", "Content-Length": Buffer.byteLength(data), "Cache-Control": "no-store" });
  res.end(data);
}

function fail(res: ServerResponse, status: number, code: string, message: string) {
  const body: ErrorBody = { error: { code, message } };
  send(res, status, body);
}

function authorized(req: IncomingMessage, token: string): boolean {
  if (!token) return true;
  const header = req.headers.authorization ?? "";
  const given = Buffer.from(header.startsWith("Bearer ") ? header.slice(7) : "");
  const expected = Buffer.from(token);
  return given.length === expected.length && timingSafeEqual(given, expected);
}

async function readJSON(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > MAX_BODY_BYTES) throw new ComposeError("too_large", 413, "Request body too large.");
    chunks.push(chunk as Buffer);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new ComposeError("bad_json", 400, "Request body is not valid JSON.");
  }
}

/** Fixed-window rate limiter per client address. */
export class RateLimiter {
  private hits = new Map<string, { count: number; resetAt: number }>();
  constructor(
    private limit: number,
    private windowMs: number,
    private now: () => number = Date.now,
  ) {}
  allow(key: string): boolean {
    const t = this.now();
    const entry = this.hits.get(key);
    if (!entry || entry.resetAt <= t) {
      this.hits.set(key, { count: 1, resetAt: t + this.windowMs });
      if (this.hits.size > 10_000) for (const [k, v] of this.hits) if (v.resetAt <= t) this.hits.delete(k);
      return true;
    }
    if (entry.count >= this.limit) return false;
    entry.count++;
    return true;
  }
}

export function buildServer(config: ServerConfig): Server {
  const limiter = new RateLimiter(config.rateLimit, config.rateWindowMs);
  return createServer(async (req, res) => {
    const started = Date.now();
    const url = new URL(req.url ?? "/", "http://localhost");
    try {
      if (req.method === "GET" && url.pathname === "/health") {
        if (!authorized(req, config.accessToken)) return fail(res, 401, "unauthorized", "Missing or wrong access token.");
        return send(res, 200, { status: "ok", model: config.model, contractVersion: CONTRACT_VERSION });
      }
      if (url.pathname !== "/v1/generate") return fail(res, 404, "not_found", "Unknown endpoint.");
      if (req.method !== "POST") return fail(res, 405, "method_not_allowed", "Use POST.");
      if (!authorized(req, config.accessToken)) return fail(res, 401, "unauthorized", "Missing or wrong access token.");
      const client = req.socket.remoteAddress ?? "unknown";
      if (!limiter.allow(client)) return fail(res, 429, "rate_limited", "Too many generations. Try again later.");

      const parsed = GenerateRequestSchema.safeParse(await readJSON(req));
      if (!parsed.success) {
        const detail = parsed.error.issues.slice(0, 5).map((i) => `${i.path.join(".") || "body"}: ${i.message}`).join("; ");
        return fail(res, 400, "invalid_request", `Invalid generation request — ${detail}`);
      }
      const request = parsed.data;
      if (request.playableRange.highestMidi - request.playableRange.lowestMidi < 12) {
        return fail(res, 400, "invalid_request", "The playable range must span at least one octave.");
      }
      const result = await compose(request, config.call);
      config.log(
        `generate ok model=${result.response.model} bars=${request.bars} notes=${result.response.song.notes.length} attempts=${result.attempts} ms=${Date.now() - started}`,
      );
      return send(res, 200, result.response);
    } catch (error) {
      const e = error instanceof ComposeError ? error : new ComposeError("internal", 500, "Unexpected server error.");
      config.log(`error ${e.code} ${req.method} ${url.pathname} ms=${Date.now() - started}${error instanceof ComposeError ? "" : ` ${String(error)}`}`);
      if (!res.headersSent) fail(res, e.httpStatus, e.code, e.message);
    }
  });
}

// Run directly: node dist/src/server.js
if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const config = configFromEnv();
  if (!config.accessToken) {
    console.warn("WARNING: FWORD_ACCESS_TOKEN is not set — anyone who can reach this server can spend your Anthropic credits. Set it for any deployment beyond your own machine.");
  }
  const port = Number(process.env.PORT) || 8787;
  const host = process.env.HOST || "127.0.0.1";
  buildServer(config).listen(port, host, () => console.log(`F WORD AI server on http://${host}:${port} (model ${config.model})`));
}
