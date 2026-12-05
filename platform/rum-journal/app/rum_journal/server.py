"""Tiny HTTP server for the 24 Days of Rum tasting journal.

Serves the single-page journal and a JSON API that stores tasting notes per
day, so every device sees the same journal. Standard library only.

    GET  /                 the journal page
    GET  /api/journal      {"days": [...], "updated": "<iso time or null>"}
    PUT  /api/journal      {"days": [{"day": 1, ...}, ...]}  merge by day number
    GET  /healthz          "ok"
"""

from __future__ import annotations

import json
import logging
import os
import shutil
import tempfile
import threading
from datetime import datetime, timezone
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

STATIC_DIR = Path(__file__).parent / "static"
DAYS = 24
MAX_BODY_BYTES = 20 * 1024 * 1024  # photos are stored inline as small JPEG data URLs
MAX_DAY_BYTES = 2 * 1024 * 1024
KEEP_BACKUPS = 50

log = logging.getLogger("rum_journal")


class ValidationError(ValueError):
    pass


class JournalStore:
    """One JSON file on a volume, written atomically, with rolling backups."""

    def __init__(self, data_dir: Path) -> None:
        self.data_dir = data_dir
        self.path = data_dir / "journal.json"
        self.backup_dir = data_dir / "backups"
        self._lock = threading.Lock()
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.backup_dir.mkdir(parents=True, exist_ok=True)

    def _read(self) -> dict:
        if not self.path.exists():
            return {"days": {}, "updated": None}
        with self.path.open(encoding="utf-8") as fh:
            return json.load(fh)

    def load(self) -> dict:
        with self._lock:
            data = self._read()
        days = [data["days"][k] for k in sorted(data["days"], key=int)]
        return {"days": days, "updated": data.get("updated")}

    def save_days(self, days: list[dict]) -> dict:
        with self._lock:
            data = self._read()
            for entry in days:
                data["days"][str(entry["day"])] = entry
            data["updated"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
            self._backup()
            fd, tmp = tempfile.mkstemp(dir=self.data_dir, prefix=".journal-", suffix=".json")
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                json.dump(data, fh, ensure_ascii=False)
                fh.flush()
                os.fsync(fh.fileno())
            os.replace(tmp, self.path)
            return {"updated": data["updated"], "saved": sorted(int(d["day"]) for d in days)}

    def _backup(self) -> None:
        if not self.path.exists():
            return
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        shutil.copy2(self.path, self.backup_dir / f"journal-{stamp}.json")
        backups = sorted(self.backup_dir.glob("journal-*.json"))
        for old in backups[:-KEEP_BACKUPS]:
            old.unlink(missing_ok=True)


def validate_days(payload: object) -> list[dict]:
    if not isinstance(payload, dict) or not isinstance(payload.get("days"), list):
        raise ValidationError('expected {"days": [...]}')
    days = payload["days"]
    if not 1 <= len(days) <= DAYS:
        raise ValidationError(f"expected 1 to {DAYS} days")
    seen = set()
    for entry in days:
        if not isinstance(entry, dict):
            raise ValidationError("each day must be an object")
        day = entry.get("day")
        if isinstance(day, bool) or not isinstance(day, int) or not 1 <= day <= DAYS:
            raise ValidationError(f"day must be an integer from 1 to {DAYS}")
        if day in seen:
            raise ValidationError(f"day {day} appears twice")
        seen.add(day)
        if len(json.dumps(entry)) > MAX_DAY_BYTES:
            raise ValidationError(f"day {day} is too large")
    return days


def make_handler(store: JournalStore) -> type[BaseHTTPRequestHandler]:
    class Handler(BaseHTTPRequestHandler):
        server_version = "rum-journal"

        def log_message(self, fmt: str, *args: object) -> None:  # noqa: D401
            if self.path != "/healthz":
                log.info("%s %s", self.address_string(), fmt % args)

        def _send(self, status: int, body: bytes, content_type: str) -> None:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        def _json(self, status: int, obj: object) -> None:
            self._send(status, json.dumps(obj, ensure_ascii=False).encode(), "application/json")

        def do_HEAD(self) -> None:  # noqa: N802
            self.do_GET()

        def do_GET(self) -> None:  # noqa: N802
            path = self.path.split("?", 1)[0]
            if path in ("/", "/index.html"):
                body = (STATIC_DIR / "index.html").read_bytes()
                self._send(HTTPStatus.OK, body, "text/html; charset=utf-8")
            elif path == "/api/journal":
                self._json(HTTPStatus.OK, store.load())
            elif path == "/healthz":
                self._send(HTTPStatus.OK, b"ok", "text/plain")
            else:
                self._json(HTTPStatus.NOT_FOUND, {"error": "not found"})

        def do_PUT(self) -> None:  # noqa: N802
            if self.path.split("?", 1)[0] != "/api/journal":
                self._json(HTTPStatus.NOT_FOUND, {"error": "not found"})
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = -1
            if length <= 0 or length > MAX_BODY_BYTES:
                self._json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE if length > 0 else HTTPStatus.BAD_REQUEST,
                           {"error": "bad body size"})
                return
            try:
                payload = json.loads(self.rfile.read(length))
                days = validate_days(payload)
            except (json.JSONDecodeError, UnicodeDecodeError):
                self._json(HTTPStatus.BAD_REQUEST, {"error": "body is not JSON"})
                return
            except ValidationError as err:
                self._json(HTTPStatus.BAD_REQUEST, {"error": str(err)})
                return
            self._json(HTTPStatus.OK, store.save_days(days))

    return Handler


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    data_dir = Path(os.environ.get("DATA_DIR", "/data"))
    port = int(os.environ.get("PORT", "8080"))
    store = JournalStore(data_dir)
    server = ThreadingHTTPServer(("0.0.0.0", port), make_handler(store))
    log.info("rum-journal listening on :%d, data in %s", port, data_dir)
    server.serve_forever()


if __name__ == "__main__":
    main()
