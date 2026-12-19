"""Small HTTP service around the pipeline. It is meant to sit behind the F WORD Node server
(which does authentication and rate limiting), so it listens on 127.0.0.1 by default.

    GET  /health                -> {"status": "ok", "demucs": bool, "openunmix": bool, "version": "..."}
    POST /transcribe?stem=guitar|vocals|other|mix  -> body: raw audio bytes (MP3, WAV, FLAC, OGG; M4A with ffmpeg)
                                   ("auto", sent by older apps, means guitar)
                                   200 {"notes": [...], "separation": "...", ...}
                                   4xx/5xx {"error": {"code": "...", "message": "..."}}

Environment: FWORD_TRANSCRIBER_HOST (127.0.0.1), FWORD_TRANSCRIBER_PORT (8790),
FWORD_TRANSCRIBER_TOKEN (optional shared secret, sent by the Node server as
X-Transcriber-Token), FWORD_TRANSCRIBER_MAX_MB (25), FWORD_DISABLE_DEMUCS=1.
"""

from __future__ import annotations

import hmac
import json
import logging
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

from . import __version__
from . import openunmix
from .pipeline import STEMS, TranscriptionError, demucs_available, transcribe

log = logging.getLogger("fword.transcriber")

# One transcription at a time: separation and the model are CPU heavy.
_work = threading.Semaphore(1)


def make_handler(token: str | None, max_bytes: int, run=transcribe):
    class Handler(BaseHTTPRequestHandler):
        server_version = "FWordTranscriber/" + __version__

        def log_message(self, fmt, *args):  # quieter default logging
            log.info("%s - %s", self.address_string(), fmt % args)

        def _json(self, status: int, body: dict):
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _error(self, status: int, code: str, message: str):
            self._json(status, {"error": {"code": code, "message": message}})

        def _authorised(self) -> bool:
            if not token:
                return True
            got = self.headers.get("X-Transcriber-Token", "")
            return hmac.compare_digest(got.encode(), token.encode())

        def do_GET(self):
            if urlparse(self.path).path != "/health":
                return self._error(404, "not_found", "Not found.")
            self._json(200, {"status": "ok", "demucs": demucs_available(), "openunmix": openunmix.available(),
                             "version": __version__})

        def do_POST(self):
            url = urlparse(self.path)
            if url.path != "/transcribe":
                return self._error(404, "not_found", "Not found.")
            if not self._authorised():
                return self._error(401, "unauthorized", "Missing or wrong transcriber token.")
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = 0
            if length <= 0:
                return self._error(400, "empty_audio", "Send the audio file as the request body.")
            if length > max_bytes:
                return self._error(413, "too_large", f"Audio files can be at most {max_bytes // (1024 * 1024)} MB.")
            data = self.rfile.read(length)
            stem = parse_qs(url.query).get("stem", ["auto"])[0]
            if stem not in STEMS:
                return self._error(400, "bad_stem", "stem must be auto, guitar, vocals, other or mix.")
            if not _work.acquire(timeout=300):
                return self._error(503, "busy", "The transcriber is busy. Try again in a minute.")
            try:
                result = run(data, stem=stem)
            except TranscriptionError as e:
                status = 422 if e.code in ("no_melody", "silent_audio", "no_guitar") else 415 if e.code == "unsupported_format" else 400
                return self._error(status, e.code, e.message)
            except Exception:
                log.exception("transcription failed")
                return self._error(500, "transcriber_error", "The transcription failed on the server.")
            finally:
                _work.release()
            self._json(200, result)

    return Handler


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    host = os.environ.get("FWORD_TRANSCRIBER_HOST", "127.0.0.1")
    port = int(os.environ.get("FWORD_TRANSCRIBER_PORT", "8790"))
    token = os.environ.get("FWORD_TRANSCRIBER_TOKEN") or None
    max_mb = int(os.environ.get("FWORD_TRANSCRIBER_MAX_MB", "25"))
    httpd = ThreadingHTTPServer((host, port), make_handler(token, max_mb * 1024 * 1024))
    log.info("F WORD transcriber %s on http://%s:%d (Demucs: %s)", __version__, host, port,
             "yes" if demucs_available() else
             "no, taking only the singer out with Open-Unmix" if openunmix.available() else
             "no, transcribing the whole mix")
    httpd.serve_forever()


if __name__ == "__main__":
    main()
