// F WORD AI server. Endpoints:
//   GET  /health         -> { status, model, contractVersion, features }
//   POST /v1/generate    -> { song, model, contractVersion }  (body: contract Request)
//   POST /v1/link-info   -> style suggestion from a link's public metadata (body: { url, description? })
//   POST /v1/transcribe  -> raw notes from a full song (body: the audio file; ?stem=auto|guitar|vocals|other|mix)
// Errors are always { error: { code, message } }.
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { pathToFileURL } from "node:url";
import { CONTRACT_VERSION, GenerateRequestSchema, type ErrorBody } from "./contract.js";
import { ComposeError, anthropicCall, compose, defaultComposerOptions, type ClaudeCall } from "./composer.js";
import { LinkInfoRequestSchema, anthropicLinkCall, linkInfo, type Fetcher, type LinkCall, type LinkEnv } from "./linkinfo.js";
import { AUDIO_CONTENT_TYPES, STEMS, forwardToTranscriber, type Fetch, type TranscriberConfig } from "./transcribe.js";

export interface ServerConfig {
  /** Shared secret the app sends as "Authorization: Bearer <token>". Empty = no auth (local dev only). */
  accessToken: string;
  /** Generations per client IP per window. */
  rateLimit: number;
  rateWindowMs: number;
  model: string;
  call: ClaudeCall;
  log: (line: string) => void;
  /** Link lookups per client per window (each costs one small Claude call). */
  linkRateLimit: number;
  linkCall: LinkCall;
  linkEnv: LinkEnv;
  /** Used for oEmbed lookups (fixed platform endpoints only). */
  fetcher: Fetcher;
  /** Full-song transcriptions per client per window (CPU heavy). */
  transcribeRateLimit: number;
  transcriber: TranscriberConfig;
  transcriberFetch: Fetch;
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
    linkRateLimit: Number(env.FWORD_LINK_RATE_LIMIT) || 60,
    linkCall: anthropicLinkCall(opts),
    linkEnv: { metaOEmbedToken: env.FWORD_META_OEMBED_TOKEN || undefined },
    fetcher: (url, init) => fetch(url, init),
    transcribeRateLimit: Number(env.FWORD_TRANSCRIBE_RATE_LIMIT) || 10,
    transcriber: {
      url: env.FWORD_TRANSCRIBER_URL ?? "",
      token: env.FWORD_TRANSCRIBER_TOKEN ?? "",
      maxBytes: (Number(env.FWORD_TRANSCRIBE_MAX_MB) || 25) * 1024 * 1024,
      timeoutMs: Number(env.FWORD_TRANSCRIBE_TIMEOUT_MS) || 600_000,
    },
    transcriberFetch: fetch,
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

async function readBody(req: IncomingMessage, maxBytes: number, tooLarge = "Request body too large."): Promise<Buffer> {
  const declared = Number(req.headers["content-length"]);
  if (Number.isFinite(declared) && declared > maxBytes) {
    req.resume();
    throw new ComposeError("too_large", 413, tooLarge);
  }
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > maxBytes) throw new ComposeError("too_large", 413, tooLarge);
    chunks.push(chunk as Buffer);
  }
  return Buffer.concat(chunks);
}

async function readJSON(req: IncomingMessage): Promise<unknown> {
  const body = await readBody(req, MAX_BODY_BYTES);
  try {
    return JSON.parse(body.toString("utf8"));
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
  const linkLimiter = new RateLimiter(config.linkRateLimit, config.rateWindowMs);
  const transcribeLimiter = new RateLimiter(config.transcribeRateLimit, config.rateWindowMs);
  const routes = new Set(["/v1/generate", "/v1/link-info", "/v1/transcribe"]);
  return createServer(async (req, res) => {
    const started = Date.now();
    const url = new URL(req.url ?? "/", "http://localhost");
    try {
      if (req.method === "GET" && url.pathname === "/health") {
        if (!authorized(req, config.accessToken)) return fail(res, 401, "unauthorized", "Missing or wrong access token.");
        return send(res, 200, {
          status: "ok",
          model: config.model,
          contractVersion: CONTRACT_VERSION,
          features: { generate: true, linkInfo: true, transcription: Boolean(config.transcriber.url), maxUploadMB: Math.floor(config.transcriber.maxBytes / (1024 * 1024)) },
        });
      }
      if (!routes.has(url.pathname)) return fail(res, 404, "not_found", "Unknown endpoint.");
      if (req.method !== "POST") return fail(res, 405, "method_not_allowed", "Use POST.");
      if (!authorized(req, config.accessToken)) return fail(res, 401, "unauthorized", "Missing or wrong access token.");
      const client = req.socket.remoteAddress ?? "unknown";

      if (url.pathname === "/v1/link-info") {
        if (!linkLimiter.allow(client)) return fail(res, 429, "rate_limited", "Too many link lookups. Try again later.");
        const parsed = LinkInfoRequestSchema.safeParse(await readJSON(req));
        if (!parsed.success) return fail(res, 400, "invalid_request", "Send { \"url\": \"https://…\" } with an optional short description.");
        const result = await linkInfo(parsed.data, config.linkEnv, config.fetcher, config.linkCall);
        config.log(`link-info ok platform=${result.metadata.platform} metadata=${result.metadataFound} ms=${Date.now() - started}`);
        return send(res, 200, result);
      }

      if (url.pathname === "/v1/transcribe") {
        const stem = url.searchParams.get("stem") ?? "auto";
        if (!(STEMS as readonly string[]).includes(stem)) return fail(res, 400, "invalid_request", "stem must be auto, guitar, vocals, other or mix.");
        const type = (req.headers["content-type"] ?? "application/octet-stream").split(";")[0]!.trim().toLowerCase();
        if (!AUDIO_CONTENT_TYPES.includes(type)) return fail(res, 415, "unsupported_format", "Send the audio file itself (MP3, M4A, WAV, FLAC or OGG) as the request body.");
        if (!config.transcriber.url) {
          req.resume();
          return fail(res, 503, "transcriber_not_configured", "Full-song transcription is not set up on this server. Use on-device transcription for solo guitar or voice.");
        }
        if (!transcribeLimiter.allow(client)) {
          req.resume();
          return fail(res, 429, "rate_limited", "Too many transcriptions. Try again later.");
        }
        const mb = Math.floor(config.transcriber.maxBytes / (1024 * 1024));
        const audio = await readBody(req, config.transcriber.maxBytes, `Audio files can be at most ${mb} MB.`);
        if (audio.length === 0) return fail(res, 400, "empty_audio", "Send the audio file as the request body.");
        const result = await forwardToTranscriber(audio, stem, config.transcriber, config.transcriberFetch);
        config.log(`transcribe ok bytes=${audio.length} notes=${result.notes.length} separation=${result.separation} ms=${Date.now() - started}`);
        return send(res, 200, result);
      }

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
