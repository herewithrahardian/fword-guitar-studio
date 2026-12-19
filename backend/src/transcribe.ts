// POST /v1/transcribe: full-song melody extraction. The app sends the audio file as the raw request
// body; this server forwards it to the Python transcriber (transcriber/ in this repository), which
// separates the stems and detects notes, and returns its raw notes. The app then quantises them
// into a composition with the same code it uses on the device.
import { z } from "zod";
import { ComposeError } from "./composer.js";

// "auto" (older apps) means guitar: the transcriber never switches a guitar request to the vocals.
export const STEMS = ["auto", "guitar", "vocals", "other", "mix"] as const;

export interface TranscriberConfig {
  /** Base URL of the Python transcriber, e.g. http://127.0.0.1:8790. Empty = not available. */
  url: string;
  token: string;
  maxBytes: number;
  timeoutMs: number;
}

const RawNoteSchema = z.object({
  pitch: z.number().int().min(0).max(127),
  onset: z.number().min(0),
  offset: z.number().min(0),
  confidence: z.number().min(0).max(1),
  velocity: z.number().min(0).max(1),
});

export const TranscriberResultSchema = z.object({
  notes: z.array(RawNoteSchema).max(20_000),
  separation: z.string().max(20),
  stem: z.string().max(20),
  durationSeconds: z.number(),
  noteEventsDetected: z.number().int(),
  /** What the user should know, e.g. that vocals were not removed (no Demucs on the transcriber). */
  warnings: z.array(z.string().max(400)).max(10).default([]),
  /** Notes dropped because they leaked in from another stem (Demucs only). */
  bleedNotesRemoved: z.number().int().min(0).default(0),
});
export type TranscriberResult = z.infer<typeof TranscriberResultSchema>;

export type Fetch = typeof fetch;

/** Audio types the app may send; anything else is refused before it is forwarded. */
export const AUDIO_CONTENT_TYPES = [
  "audio/mpeg", "audio/mp3", "audio/mp4", "audio/m4a", "audio/x-m4a", "audio/aac", "audio/wav", "audio/x-wav",
  "audio/wave", "audio/flac", "audio/x-flac", "audio/ogg", "application/octet-stream",
];

export async function forwardToTranscriber(audio: Buffer, stem: string, config: TranscriberConfig, fetcher: Fetch = fetch): Promise<TranscriberResult> {
  if (!config.url) {
    throw new ComposeError("transcriber_not_configured", 503, "Full-song transcription is not set up on this server. Use on-device transcription for solo guitar or voice.");
  }
  let res: Response;
  try {
    res = await fetcher(`${config.url.replace(/\/+$/, "")}/transcribe?stem=${encodeURIComponent(stem)}`, {
      method: "POST",
      headers: { "Content-Type": "application/octet-stream", ...(config.token ? { "X-Transcriber-Token": config.token } : {}) },
      body: new Uint8Array(audio),
      signal: AbortSignal.timeout(config.timeoutMs),
    });
  } catch (error) {
    if (error instanceof Error && (error.name === "TimeoutError" || error.name === "AbortError")) {
      throw new ComposeError("timeout", 504, "The transcription took too long. Try a shorter clip.");
    }
    throw new ComposeError("transcriber_unavailable", 503, "The transcription service is not reachable right now.");
  }
  let body: unknown;
  try {
    body = await res.json();
  } catch {
    throw new ComposeError("transcriber_error", 502, "The transcription service sent an unreadable answer.");
  }
  if (!res.ok) {
    const err = (body as { error?: { code?: unknown; message?: unknown } })?.error;
    const code = typeof err?.code === "string" ? err.code.slice(0, 40) : "transcriber_error";
    const message = typeof err?.message === "string" ? err.message.slice(0, 300) : "The transcription failed.";
    if (res.status === 401) {
      // The Node server and the transcriber disagree on the shared token: a server setup problem, not the user's.
      throw new ComposeError("server_misconfigured", 502, "The transcription service rejected this server. Check FWORD_TRANSCRIBER_TOKEN on both.");
    }
    if (res.status === 503) throw new ComposeError("transcriber_busy", 503, "The transcriber is busy with another song. Try again in a minute.");
    if (res.status >= 400 && res.status < 500) throw new ComposeError(code, res.status === 413 ? 413 : res.status === 415 ? 415 : 422, message);
    throw new ComposeError("transcriber_error", 502, "The transcription failed on the server.");
  }
  const parsed = TranscriberResultSchema.safeParse(body);
  if (!parsed.success) throw new ComposeError("transcriber_error", 502, "The transcription service sent notes in an unexpected format.");
  return parsed.data;
}
