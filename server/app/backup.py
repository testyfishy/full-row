"""Nightly backups to a folder the cloud backup picks up: a small verified zip of the catalog, plus each cover once."""
import json
import logging
import os
import shutil
import sqlite3
import sys
import tempfile
import threading
import time
import zipfile
from datetime import datetime
from pathlib import Path

from . import db, sheet

DEST = Path(os.environ.get("BACKUP_DIR", "/backups"))
HOUR = min(max(int(os.environ.get("BACKUP_HOUR") or 3), 0), 23)
log = logging.getLogger("uvicorn.error")
STATE = db.DATA / "backup_state.json"
_lock = threading.Lock()


def state() -> dict:
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def files() -> list[Path]:
    return sorted(DEST.glob("library-*.zip"), reverse=True) if DEST.is_dir() else []


def _count(path: Path) -> int:
    con = sqlite3.connect(path)
    try:
        if con.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
            raise RuntimeError("backup copy failed its integrity check")
        return con.execute("SELECT count(*) FROM items").fetchone()[0]
    finally:
        con.close()


def run() -> dict:
    with _lock:
        for left in DEST.glob(".library-*.partial"):  # from a run that was cut short
            left.unlink(missing_ok=True)
        try:
            if not DEST.is_dir():
                raise RuntimeError(f"backup folder {DEST} is not mounted")
            stamp = datetime.now().strftime("%Y-%m-%d_%H%M%S")
            with tempfile.TemporaryDirectory() as tmp:
                snap = Path(tmp) / "library.db"
                src, dst = db.connect(), sqlite3.connect(snap)
                try:
                    src.backup(dst)
                finally:
                    dst.close()
                    src.close()
                items = _count(snap)
                part = DEST / f".library-{stamp}.partial"
                with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED) as z:
                    z.write(snap, "library.db")
                with zipfile.ZipFile(part) as z:
                    if z.testzip():
                        raise RuntimeError("backup zip is damaged")
                out = DEST / f"library-{stamp}.zip"
                part.replace(out)
            covers = DEST / "covers"
            covers.mkdir(exist_ok=True)
            kept = {p.name: p.stat().st_size for p in covers.iterdir()}
            for c in db.COVERS.glob("*.webp"):
                if kept.get(c.name) != c.stat().st_size:  # missing, or cut short last time
                    shutil.copyfile(c, covers / f".{c.name}.partial")
                    (covers / f".{c.name}.partial").replace(covers / c.name)
            prune()
            sheet_beside()
            result = dict(ok=True, at=db.now(), file=out.name, bytes=out.stat().st_size, items=items)
        except Exception as e:  # recorded and shown in the app instead of failing silently
            result = dict(state(), ok=False, failed_at=db.now(), error=str(e))
            log.error("backup failed: %s", e)
        try:
            STATE.write_text(json.dumps(result))
        except OSError as e:
            log.error("could not note the backup result: %s", e)
        return result


def sheet_beside() -> None:
    """The collection as a spreadsheet too, for a day when there is nothing to open the backup with."""
    con = db.connect()
    try:
        part = DEST / ".collection.csv.partial"
        part.write_text(sheet.write(con), encoding="utf-8", newline="")
        part.replace(DEST / "collection.csv")
    finally:
        con.close()


def prune(today: datetime | None = None) -> None:
    """Keep 14 days of daily backups, then one a week for 8 weeks, then one a month for a year."""
    today = today or datetime.now()
    seen = set()
    for f in files():
        try:
            when = datetime.strptime(f.stem[8:18], "%Y-%m-%d")
        except ValueError:
            continue
        age = (today - when).days
        if age <= 14:
            continue
        slot = (("w", *when.isocalendar()[:2]) if age <= 70 else ("m", when.year, when.month)) if age <= 370 else None
        if slot is None or slot in seen:
            f.unlink()
        else:
            seen.add(slot)


def restore(zip_path: Path) -> int:
    """Replace the live library. The current one is kept beside it. Run with the server stopped."""
    with tempfile.TemporaryDirectory(dir=db.DATA) as tmp, zipfile.ZipFile(zip_path) as z:
        z.extract("library.db", tmp)
        n = _count(Path(tmp) / "library.db")
        old = db.DATA / f"before-restore-{datetime.now():%Y%m%d%H%M%S}"
        old.mkdir()
        for name in ("library.db", "library.db-wal", "library.db-shm"):
            if (db.DATA / name).exists():
                (db.DATA / name).replace(old / name)
        (Path(tmp) / "library.db").replace(db.DB)
    db.init()  # brings a backup from an older version up to date
    con = db.connect()
    con.execute("UPDATE meta SET value=? WHERE key='epoch'", (db.new_id(),))  # phones reload everything
    con.commit()
    con.close()
    db.COVERS.mkdir(exist_ok=True)
    for c in (zip_path.parent / "covers").glob("*.webp"):
        shutil.copyfile(c, db.COVERS / c.name)
    return n


def _loop() -> None:
    tried = 0.0  # a failing backup is tried again after six hours, not over and over
    while True:
        try:
            now = datetime.now()
            last = state().get("at", "")
            age = time.time() - datetime.fromisoformat(last).timestamp() if last else float("inf")
            due = now.hour == HOUR and age > 3 * 3600 or age > 26 * 3600  # or the computer was off overnight
            if due and time.time() - tried > 6 * 3600 and DEST.is_dir():
                tried = time.time()
                run()
        except Exception:
            log.exception("backup check failed, will try again")
        time.sleep(600)


def start() -> None:
    threading.Thread(target=_loop, daemon=True, name="backup").start()


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "restore":
        print(f"Restored {restore(DEST / Path(sys.argv[2]).name)} items.")
    elif sys.argv[1:] == ["now"]:
        r = run()
        print(f"Saved {r['items']} items in {r['file']}." if r["ok"] else r["error"])
        sys.exit(not r["ok"])
    else:
        sys.exit("usage: python -m app.backup now | restore library-YYYY-MM-DD_HHMMSS.zip")
