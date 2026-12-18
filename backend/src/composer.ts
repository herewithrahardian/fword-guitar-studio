// Asks Claude for a melody, validates it, and asks once for a repair if it breaks the rules.
import Anthropic from "@anthropic-ai/sdk";
import { betaZodOutputFormat } from "@anthropic-ai/sdk/helpers/beta/zod";
import type { BetaContentBlock, BetaMessageParam } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import { CHORD_SYMBOL, CONTRACT_VERSION, SongSchema, beatsPerBar, type GenerateRequest, type GenerateResponse, type Song } from "./contract.js";
import { SYSTEM_PROMPT, repairPrompt, userPrompt } from "./prompt.js";
import { validateSong } from "./validate.js";

export type Effort = "low" | "medium" | "high" | "xhigh" | "max";

/** The parts of a Claude response the composer needs (lets tests use a fake). */
export interface ClaudeReply {
  model: string;
  stop_reason: string | null;
  stop_details?: { category?: string | null } | null;
  parsed_output: Song | null;
  content: BetaContentBlock[];
}

export type ClaudeCall = (messages: BetaMessageParam[]) => Promise<ClaudeReply>;

export class ComposeError extends Error {
  constructor(
    readonly code: string,
    readonly httpStatus: number,
    message: string,
  ) {
    super(message);
  }
}

export interface ComposerOptions {
  model: string;
  effort: Effort;
  /** Server-side refusal fallback (beta). On by default. */
  fallbacks: boolean;
  maxTokens: number;
  timeoutMs: number;
}

export const defaultComposerOptions = (env: NodeJS.ProcessEnv = process.env): ComposerOptions => ({
  model: env.FWORD_MODEL || "claude-opus-5-5",
  effort: (["low", "medium", "high", "xhigh", "max"].includes(env.FWORD_EFFORT ?? "") ? env.FWORD_EFFORT : "high") as Effort,
  fallbacks: env.FWORD_FALLBACKS !== "off",
  maxTokens: 32000,
  timeoutMs: Number(env.FWORD_CLAUDE_TIMEOUT_MS) || 240_000,
});

/**
 * Real Claude call. Credentials come from the server environment (ANTHROPIC_API_KEY, or an
 * `ant auth login` profile on a developer machine) — never from the app.
 * Streams (long outputs) and returns the final parsed message.
 */
export function anthropicCall(opts: ComposerOptions, client: Anthropic = new Anthropic()): ClaudeCall {
  return async (messages) => {
    const stream = client.beta.messages.stream(
      {
        model: opts.model,
        max_tokens: opts.maxTokens,
        system: SYSTEM_PROMPT,
        messages,
        thinking: { type: "adaptive" },
        output_config: { effort: opts.effort, format: betaZodOutputFormat(SongSchema) },
        ...(opts.fallbacks ? { betas: ["server-side-fallback-2026-07-01"], fallbacks: "default" as const } : {}),
      },
      { timeout: opts.timeoutMs },
    );
    const message = await stream.finalMessage();
    return {
      model: message.model,
      stop_reason: message.stop_reason,
      stop_details: message.stop_details,
      parsed_output: (message.parsed_output as Song | null) ?? null,
      content: message.content,
    };
  };
}

/** Translates SDK errors into error codes the app can show. Never leaks credentials. */
export function mapClaudeError(error: unknown): ComposeError {
  if (error instanceof ComposeError) return error;
  if (error instanceof Anthropic.AuthenticationError || error instanceof Anthropic.PermissionDeniedError) {
    return new ComposeError("server_misconfigured", 502, "The AI server's Anthropic credentials were rejected. Check the server configuration.");
  }
  if (error instanceof Anthropic.RateLimitError) return new ComposeError("rate_limited", 503, "The AI is busy (rate limited). Try again in a minute.");
  if (error instanceof Anthropic.APIConnectionTimeoutError) return new ComposeError("timeout", 504, "The AI took too long to answer.");
  if (error instanceof Anthropic.APIConnectionError) return new ComposeError("upstream_unreachable", 502, "The AI server could not reach Anthropic.");
  if (error instanceof Anthropic.BadRequestError) return new ComposeError("upstream_rejected", 502, `Anthropic rejected the request: ${error.message}`);
  if (error instanceof Anthropic.InternalServerError) return new ComposeError("overloaded", 503, "The AI service is temporarily unavailable.");
  if (error instanceof Anthropic.APIError) return new ComposeError("upstream_error", 502, `Anthropic API error ${error.status ?? ""}`.trim());
  return new ComposeError("internal", 500, "Unexpected server error while composing.");
}

export interface ComposeResult {
  response: GenerateResponse;
  warnings: string[];
  attempts: number;
}

/** Composes one song: initial attempt plus up to `maxRepairs` repair rounds. */
export async function compose(req: GenerateRequest, call: ClaudeCall, maxRepairs = 1): Promise<ComposeResult> {
  const messages: BetaMessageParam[] = [{ role: "user", content: userPrompt(req) }];
  let lastErrors: string[] = [];
  for (let attempt = 1; attempt <= maxRepairs + 1; attempt++) {
    let reply: ClaudeReply;
    try {
      reply = await call(messages);
    } catch (error) {
      throw mapClaudeError(error);
    }
    if (reply.stop_reason === "refusal") {
      throw new ComposeError("refused", 422, "The AI declined this request. Try different settings, or use the Local Generator.");
    }
    if (reply.stop_reason === "max_tokens") {
      throw new ComposeError("invalid_output", 502, "The AI's answer was too long and was cut off. Try fewer bars.");
    }
    const song = reply.parsed_output;
    if (!song) {
      throw new ComposeError("invalid_output", 502, "The AI did not return a song in the expected format.");
    }
    const report = validateSong(song, req);
    if (report.errors.length === 0) {
      return {
        response: { song: normalise(song, req), model: reply.model, contractVersion: CONTRACT_VERSION },
        warnings: report.warnings,
        attempts: attempt,
      };
    }
    lastErrors = report.errors;
    // Keep the whole assistant turn (thinking blocks included) and ask for a fix.
    messages.push({ role: "assistant", content: reply.content });
    messages.push({ role: "user", content: repairPrompt(report.errors) });
  }
  throw new ComposeError("invalid_output", 502, `The AI's melody broke the rules after a repair attempt: ${lastErrors.slice(0, 3).join("; ")}`);
}

/**
 * Sorts notes and rounds times to the 1/24-beat grid so the app gets clean numbers. Chords the
 * user chose replace whatever the model wrote; chords the model chose are kept when readable.
 */
export function normalise(song: Song, req?: GenerateRequest): Song {
  const snap = (x: number) => Math.round(x * 24) / 24;
  const total = req ? req.bars * beatsPerBar(req.timeSignature) : Infinity;
  const chords =
    req?.chords && req.chords.length > 0
      ? req.chords.map((c) => ({ ...c }))
      : (song.chords ?? [])
          .filter((c) => CHORD_SYMBOL.test(c.symbol.trim()) && c.startBeat >= 0 && c.durationBeats > 0 && c.startBeat < total)
          .map((c) => ({ symbol: c.symbol.trim(), startBeat: snap(c.startBeat), durationBeats: snap(Math.min(c.durationBeats, total - c.startBeat)) }))
          .filter((c) => c.durationBeats > 0)
          .sort((a, b) => a.startBeat - b.startBeat);
  return {
    ...song,
    chords,
    title: song.title.trim().slice(0, 60) || "Untitled Melody",
    notes: [...song.notes]
      .sort((a, b) => a.startBeat - b.startBeat)
      .map((n) => ({ ...n, startBeat: snap(n.startBeat), durationBeats: snap(n.durationBeats) })),
  };
}
