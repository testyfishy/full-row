"""Nightly backups to a folder the cloud backup picks up: a small verified zip of the catalog, plus each cover once."""
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import threading
import time
import zipfile
from datetime import datetime, timedelta
from pathlib import Path

from . import db

DEST = Path(os.environ.get("BACKUP_DIR", "/backups"))
HOUR = int(os.environ.get("BACKUP_HOUR", "3"))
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
            for c in {p.name for p in db.COVERS.iterdir()} - {p.name for p in covers.iterdir()}:
                shutil.copyfile(db.COVERS / c, covers / c)
            prune()
            result = dict(ok=True, at=db.now(), file=out.name, bytes=out.stat().st_size, items=items)
        except Exception as e:  # recorded and shown in the app instead of failing silently
            result = dict(state(), ok=False, failed_at=db.now(), error=str(e))
        STATE.write_text(json.dumps(result))
        return result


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
    con = db.connect()
    con.execute("UPDATE meta SET value=? WHERE key='epoch'", (db.new_id(),))  # phones reload everything
    con.commit()
    con.close()
    db.COVERS.mkdir(exist_ok=True)
    for c in (zip_path.parent / "covers").glob("*.webp"):
        shutil.copyfile(c, db.COVERS / c.name)
    return n


def _loop() -> None:
    while True:
        now = datetime.now()
        last = state().get("at", "")
        overdue = not last or datetime.fromisoformat(last).timestamp() < time.time() - 26 * 3600
        if overdue and DEST.is_dir():
            run()  # catches up after the computer was off overnight
            now = datetime.now()
        nxt = now.replace(hour=HOUR, minute=0, second=0, microsecond=0)
        if nxt <= now:
            nxt += timedelta(days=1)
        time.sleep(min((nxt - now).total_seconds(), 3600))
        if datetime.now() >= nxt:
            run()


def start() -> None:
    threading.Thread(target=_loop, daemon=True, name="backup").start()


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "restore":
        print(f"Restored {restore(DEST / Path(sys.argv[2]).name)} items.")
    else:
        sys.exit("usage: python -m app.backup restore library-YYYY-MM-DD_HHMMSS.zip")
