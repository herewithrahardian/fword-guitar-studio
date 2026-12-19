import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

from fword_transcriber.pipeline import TranscriptionError
from fword_transcriber.server import make_handler


@pytest.fixture
def server():
    calls = []

    def fake_run(data, stem="auto"):
        calls.append((data, stem))
        if data == b"silence":
            raise TranscriptionError("no_melody", "No clear melody was found in this audio.")
        if data == b"boom":
            raise RuntimeError("secret internal detail")
        return {"notes": [{"pitch": 64, "onset": 0.0, "offset": 0.5, "confidence": 0.9, "velocity": 0.8, "technique": "normal"}],
                "separation": "none", "stem": stem, "durationSeconds": 1.0, "noteEventsDetected": 1}

    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler("s3cret", 1024, run=fake_run))
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}", calls
    httpd.shutdown()


def call(url, data=None, token="s3cret", method=None):
    req = urllib.request.Request(url, data=data, method=method or ("POST" if data is not None else "GET"))
    if token:
        req.add_header("X-Transcriber-Token", token)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read())


def test_health(server):
    base, _ = server
    status, body = call(base + "/health")
    assert status == 200 and body["status"] == "ok" and "demucs" in body and "openunmix" in body


def test_transcribe_ok(server):
    base, calls = server
    status, body = call(base + "/transcribe?stem=vocals", b"audio")
    assert status == 200
    assert body["notes"][0]["pitch"] == 64
    assert calls == [(b"audio", "vocals")]


def test_auth_size_and_validation(server):
    base, calls = server
    assert call(base + "/transcribe", b"audio", token="wrong")[0] == 401
    assert call(base + "/transcribe", b"audio", token=None)[0] == 401
    status, body = call(base + "/transcribe", b"x" * 2048)
    assert status == 413 and body["error"]["code"] == "too_large"
    status, body = call(base + "/transcribe?stem=drums", b"audio")
    assert status == 400 and body["error"]["code"] == "bad_stem"
    assert call(base + "/nope", b"audio")[0] == 404
    assert calls == []
    status, body = call(base + "/transcribe?stem=guitar", b"audio")
    assert status == 200 and body["stem"] == "guitar"
    assert calls == [(b"audio", "guitar")]


def test_errors_are_json_and_hide_internals(server):
    base, _ = server
    status, body = call(base + "/transcribe", b"silence")
    assert status == 422 and body["error"]["code"] == "no_melody"
    status, body = call(base + "/transcribe", b"boom")
    assert status == 500 and "secret" not in json.dumps(body)
