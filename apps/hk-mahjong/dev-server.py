#!/usr/bin/env python3
"""Serve the last pushed HK Mahjong web build and accept authenticated uploads.

The Mac and Cursor cloud agents POST a gzip tarball of index.html,
mahjong.wasm, and wasm_exec.js to /__dev/push. A successful publish swaps
the live directory in one rename, and open pages reload when /__dev/version
changes.
"""

import hashlib
import hmac
import io
import os
import shutil
import tarfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

ROOT = os.environ.get("DEV_ROOT", "/data")
TOKEN = os.environ.get("DEV_TOKEN", "")
LIVE = os.path.join(ROOT, "live")
MAX_BODY = 48 * 1024 * 1024
ALLOWED = {"index.html", "mahjong.wasm", "wasm_exec.js"}
TYPES = {
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".wasm": "application/wasm",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".css": "text/css; charset=utf-8",
    ".json": "application/json",
}
RELOAD = """<script>
(function () {
  var seen = null;
  function tick() {
    fetch("/__dev/version", {cache: "no-store"}).then(function (r) {
      return r.ok ? r.text() : "";
    }).then(function (v) {
      if (!v) return;
      if (seen === null) seen = v;
      else if (v !== seen) location.reload();
    }).catch(function () {});
  }
  setInterval(tick, 1000);
  tick();
})();
</script>
"""
LOCK = threading.Lock()


def version_text():
    path = os.path.join(LIVE, "version")
    try:
        with open(path, "r", encoding="utf-8") as fh:
            return fh.read().strip()
    except OSError:
        return "empty"


def safe_live_path(url_path):
    rel = unquote(url_path).lstrip("/")
    if rel == "" or rel.endswith("/"):
        rel = rel + "index.html"
    full = os.path.normpath(os.path.join(LIVE, rel))
    if full != LIVE and not full.startswith(LIVE + os.sep):
        return None
    return full


def publish(blob):
    staging = os.path.join(ROOT, "staging-%d" % time.time_ns())
    os.makedirs(staging, exist_ok=True)
    try:
        with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tar:
            names = []
            for member in tar.getmembers():
                name = os.path.basename(member.name)
                # macOS tar stores AppleDouble metadata as ._filename.
                if name.startswith("._") or member.isdir():
                    continue
                if not member.isfile() or name not in ALLOWED or name != member.name:
                    raise ValueError("unexpected archive member")
                names.append(name)
                src = tar.extractfile(member)
                if src is None:
                    raise ValueError("unreadable archive member")
                data = src.read()
                if name == "index.html":
                    text = data.decode("utf-8")
                    if "</body>" not in text:
                        raise ValueError("index.html has no body")
                    if "/__dev/version" not in text:
                        text = text.replace("</body>", RELOAD + "</body>", 1)
                    data = text.encode("utf-8")
                with open(os.path.join(staging, name), "wb") as out:
                    out.write(data)
            if set(names) != ALLOWED or len(names) != len(ALLOWED):
                raise ValueError("archive must contain index.html, mahjong.wasm, and wasm_exec.js")
        digest = hashlib.sha256()
        with open(os.path.join(staging, "mahjong.wasm"), "rb") as fh:
            for chunk in iter(lambda: fh.read(1024 * 1024), b""):
                digest.update(chunk)
        version = "%s-%d" % (digest.hexdigest()[:12], int(time.time()))
        with open(os.path.join(staging, "version"), "w", encoding="utf-8") as fh:
            fh.write(version + "\n")
        previous = os.path.join(ROOT, "previous")
        with LOCK:
            if os.path.isdir(previous):
                shutil.rmtree(previous)
            if os.path.isdir(LIVE):
                os.rename(LIVE, previous)
            os.rename(staging, LIVE)
            staging = None
        return version
    finally:
        if staging and os.path.isdir(staging):
            shutil.rmtree(staging, ignore_errors=True)


class Handler(BaseHTTPRequestHandler):
    server_version = "hk-mahjong-dev"

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)

    def send_bytes(self, code, body, content_type, extra=None):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-HK-Mahjong-Dev", "1")
        if extra:
            for key, value in extra.items():
                self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def authorized(self):
        if not TOKEN:
            return False
        header = self.headers.get("Authorization", "")
        got = ""
        if header.startswith("Bearer "):
            got = header[len("Bearer "):].strip()
        if not got:
            got = self.headers.get("X-HK-Mahjong-Dev-Token", "").strip()
        return hmac.compare_digest(got, TOKEN)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = urlparse(self.path).path
        if path == "/healthz":
            self.send_bytes(200, "ok\n", "text/plain; charset=utf-8")
            return
        if path == "/__dev/version":
            self.send_bytes(200, version_text() + "\n", "text/plain; charset=utf-8")
            return
        if path.startswith("/__dev/"):
            self.send_bytes(404, "not found\n", "text/plain; charset=utf-8")
            return
        full = safe_live_path(path)
        if full is None or not os.path.isfile(full) or os.path.basename(full) == "version":
            if path in ("/", "/index.html"):
                self.send_bytes(
                    200,
                    "<!doctype html><title>HK Mahjong dev</title><p>Waiting for the first dev push.</p>"
                    + RELOAD,
                    "text/html; charset=utf-8",
                )
                return
            self.send_bytes(404, "not found\n", "text/plain; charset=utf-8")
            return
        ext = os.path.splitext(full)[1]
        with LOCK:
            with open(full, "rb") as fh:
                body = fh.read()
        self.send_bytes(200, body, TYPES.get(ext, "application/octet-stream"))

    def do_POST(self):
        path = urlparse(self.path).path
        if path != "/__dev/push":
            self.send_bytes(404, "not found\n", "text/plain; charset=utf-8")
            return
        if not self.authorized():
            self.send_bytes(401, "unauthorized\n", "text/plain; charset=utf-8")
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if length <= 0 or length > MAX_BODY:
            self.send_bytes(413, "upload too large or empty\n", "text/plain; charset=utf-8")
            return
        blob = self.rfile.read(length)
        try:
            version = publish(blob)
        except (ValueError, tarfile.TarError, OSError, UnicodeError) as err:
            self.send_bytes(400, "rejected: %s\n" % err, "text/plain; charset=utf-8")
            return
        self.send_bytes(200, version + "\n", "text/plain; charset=utf-8")


def main():
    os.makedirs(ROOT, exist_ok=True)
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()


if __name__ == "__main__":
    main()
