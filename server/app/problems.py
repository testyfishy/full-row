"""What went wrong, kept for later. The phone sends what its camera read, what was corrected and any errors.
The server adds its own errors, and what each barcode turned out to be. Off unless PROBLEM_LOG is on, never leaves this machine, and is gone after 30 days.

Read it with: docker compose exec library python -m app.problems"""
import hashlib
import json
import logging
import os
import re
import sqlite3
import sys
import traceback
from contextlib import contextmanager
from statistics import median

from . import db

ON = os.environ.get("PROBLEM_LOG", "").strip().lower() in ("1", "on", "true", "yes")
FILE = db.DATA / "problems.db"  # kept apart, so it is never in a backup
DAYS, MOST, LONGEST = 30, 20_000, 12_000

# Most urgent first: kind, what it means.
KINDS = {"returned": "Cards came back", "refused": "Change refused", "signin": "Sign-in", "error": "App error", "server": "Server error",
         "camera": "Camera problem", "barcode": "Barcode belongs to another book", "fixed": "Read wrong, then corrected", "removed": "Scanned, then removed", "unread": "Could not read a card",
         "asked": "Had to ask which card", "not_found": "Barcode not found", "slow": "Slow", "offline": "Lost connection"}
SCHEMA = """
CREATE TABLE IF NOT EXISTS events(id TEXT PRIMARY KEY, at TEXT, kind TEXT, about TEXT, key TEXT, version TEXT, detail TEXT);
CREATE INDEX IF NOT EXISTS ix_events_key ON events(key, at);
CREATE TABLE IF NOT EXISTS handled(key TEXT PRIMARY KEY, at TEXT);
"""


@contextmanager
def session():
    con = sqlite3.connect(FILE, timeout=5)
    con.row_factory = sqlite3.Row
    try:
        con.executescript(SCHEMA)
        with con:
            yield con
    finally:
        con.close()


def clean(text: str) -> str:
    token = os.environ.get("API_TOKEN", "")
    return text.replace(token, "[key]") if token else text


def key(kind: str, about: str) -> str:
    """The same problem gets the same key, whatever the item, address or line number in it."""
    # Card numbers are what tells two misreadings apart.
    same = about if kind in ("fixed", "removed", "asked", "barcode") else re.sub(r"[0-9a-f]{12,}|\d+", "#", about)
    return hashlib.sha256(f"{kind}|{same}".encode()).hexdigest()[:8]


def add(events: list[dict], version: str = "") -> None:
    with session() as con:
        for e in events:
            detail = clean(json.dumps(e.get("detail") or {}, ensure_ascii=False))
            if len(detail) > LONGEST:
                detail = json.dumps({"cut": detail[:LONGEST // 2]}, ensure_ascii=False)
            about = clean(e["about"])[:300]
            con.execute("INSERT OR IGNORE INTO events VALUES(?,?,?,?,?,?,?)",
                        (e["id"], e["at"], e["kind"], about, key(e["kind"], about), version[:60], detail))
        con.execute("DELETE FROM events WHERE at < strftime('%Y-%m-%dT%H:%M:%S','now',?)", (f"-{DAYS} days",))
        con.execute("DELETE FROM events WHERE id IN (SELECT id FROM events ORDER BY at DESC LIMIT -1 OFFSET ?)", (MOST,))


def note(kind: str, about: str, detail: dict) -> None:
    """One line from the server itself. Never the thing that breaks."""
    if ON:
        try:
            add([dict(id=db.new_id(), at=db.now(), kind=kind, about=about, detail=detail)], "server")
        except sqlite3.Error:
            pass


def triage() -> dict:
    """Repeats counted once, the most urgent first. Handled ones stay away unless they happen again."""
    with session() as con:
        groups = []
        for g in con.execute("SELECT e.key, kind, count(*) AS times, sum(coalesce(json_extract(detail,'$.times'),1)) AS total, min(e.at) AS first, max(e.at) AS last, h.at AS handled "
                             "FROM events e LEFT JOIN handled h ON h.key=e.key WHERE kind NOT IN ('card','scan') AND (h.at IS NULL OR e.at>h.at) GROUP BY e.key"):
            newest = con.execute("SELECT * FROM events WHERE key=? ORDER BY at DESC LIMIT 1", (g["key"],)).fetchone()
            detail = json.loads(newest["detail"])
            if scan := detail.get("scan"):  # what the camera saw when it got this one wrong
                row = con.execute("SELECT detail FROM events WHERE id=?", (scan,)).fetchone()
                detail["saw"] = json.loads(row[0]) if row else None
            groups.append(dict(key=g["key"], kind=g["kind"], means=KINDS.get(g["kind"], g["kind"]), about=newest["about"], times=g["total"],
                               first=g["first"], last=g["last"], back=bool(g["handled"]), version=newest["version"], detail=detail))
        reads = [json.loads(r[0]) for r in con.execute("SELECT detail FROM events WHERE kind='card'")]
        barcodes = [{"at": r["at"]} | {k: v for k, v in json.loads(r["detail"]).items() if v not in ("", None, False, [])}
                    for r in con.execute("SELECT at, detail FROM events WHERE kind='scan' ORDER BY at DESC, rowid DESC LIMIT 200")]
        asked, fixed, removed = (con.execute(f"SELECT count(DISTINCT coalesce(json_extract(detail,'$.scan'),id)) FROM events WHERE kind='{k}'").fetchone()[0]
                                 for k in ("asked", "fixed", "removed"))
    order = list(KINDS)
    groups.sort(key=lambda g: g["last"], reverse=True)
    groups.sort(key=lambda g: (order.index(g["kind"]) if g["kind"] in order else 99, -g["times"]))
    took = [r["ms"] for r in reads if isinstance(r.get("ms"), (int, float))]
    return dict(problems=groups, barcodes=barcodes, scans=dict(named=len(reads), asked=asked, corrected=fixed, removed=removed, typical_ms=round(median(took)) if took else None))


def volume_lists() -> dict:
    """How well the lists of newer volumes hold up against another source, so that one that stops early is noticed here first."""
    with session() as con:
        fine = {r["key"]: r["at"] or "" for r in con.execute("SELECT * FROM handled")}
    with db.session() as con:
        seen = [json.loads(r["body"]) | {"since": r["at"][:10], "key": (k := key("volumes", r["code"])), "fine": fine.get(k, "") >= r["at"]} for r in con.execute(
            "SELECT code, body, at FROM lookup_cache s WHERE code LIKE 'seen:%' AND EXISTS(SELECT 1 FROM lookup_cache n WHERE n.code='newer:'||substr(s.code,6)) ORDER BY at DESC")]
    sure = [s for s in seen if s["by"] and not s["doubts"] and not s["alone"]]
    pick = lambda *names: lambda s: {n: s[n] for n in names}
    return dict(looked_at=len(seen), confirmed=len(sure), in_doubt=[*map(pick("key", "series", "doubts", "since"), (s for s in seen if s["doubts"] and not s["fine"]))],
                only_here=[*map(pick("key", "series", "by", "alone"), (s for s in seen if s["alone"] and not s["doubts"] and not s["fine"]))],
                unconfirmed=sorted(s["series"] for s in seen if not s["by"] and not s["doubts"]))


def handle(k: str) -> None:
    with session() as con:
        con.execute("INSERT OR REPLACE INTO handled VALUES(?, coalesce((SELECT max(at) FROM events WHERE key=?), ?))", (k, k, db.now()))


class Catch(logging.Handler):
    """Keeps the server's own errors too."""

    def emit(self, record: logging.LogRecord) -> None:
        try:
            about, detail = record.getMessage(), {}
            if record.exc_info and record.exc_info[0]:
                last = traceback.extract_tb(record.exc_info[2])[-1:]
                about = f"{record.exc_info[0].__name__}: {record.exc_info[1]}" + "".join(f" ({os.path.basename(f.filename)}, {f.name})" for f in last)
                detail = {"said": record.getMessage()[:300], "trace": "".join(traceback.format_exception(*record.exc_info))[-5000:]}
            add([dict(id=db.new_id(), at=db.now(), kind="server", about=about, detail=detail)], "server")
        except Exception:  # keeping a log must never be the thing that breaks
            pass


def start() -> None:
    if ON:
        logger = logging.getLogger("uvicorn.error")
        if not any(isinstance(h, Catch) for h in logger.handlers):
            logger.addHandler(Catch(logging.ERROR))


if __name__ == "__main__":
    if len(sys.argv) > 2 and sys.argv[1] == "handled":
        for k in sys.argv[2:]:
            handle(k)
    else:
        print(json.dumps(triage() | {"volumes": volume_lists()}, indent=1, ensure_ascii=False))
