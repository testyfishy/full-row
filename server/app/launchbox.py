"""The fronts of boxes from the LaunchBox Games Database, which players keep and any program may use. It comes as one large file, without an account.

The file is read piece by piece, in a process of its own, and only the names and addresses of fronts stay: about 40 MB out of half a gigabyte."""
import os
import sqlite3
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
import zipfile

import httpx

from . import db, games, lookup

ALL = "https://gamesdb.launchbox-app.com/Metadata.zip"
PICTURES = "https://images.launchbox-app.com/"
DAYS = 7
THEIRS = {
    "Nintendo Switch 2": "Nintendo Switch 2", "Nintendo Switch": "Nintendo Switch", "Nintendo Wii U": "Wii U", "Nintendo Wii": "Wii", "Nintendo GameCube": "GameCube", "Nintendo 64": "Nintendo 64",
    "Super Nintendo Entertainment System": "SNES", "Nintendo Entertainment System": "NES", "Nintendo 3DS": "Nintendo 3DS", "Nintendo DS": "Nintendo DS", "Nintendo Game Boy Advance": "Game Boy Advance",
    "Nintendo Game Boy Color": "Game Boy Color", "Nintendo Game Boy": "Game Boy", "Sony Playstation 5": "PlayStation 5", "Sony Playstation 4": "PlayStation 4", "Sony Playstation 3": "PlayStation 3",
    "Sony Playstation 2": "PlayStation 2", "Sony Playstation": "PlayStation", "Sony Playstation Vita": "PS Vita", "Sony PSP": "PSP", "Microsoft Xbox Series X/S": "Xbox Series X", "Microsoft Xbox One": "Xbox One",
    "Microsoft Xbox 360": "Xbox 360", "Microsoft Xbox": "Xbox", "Sega Dreamcast": "Dreamcast", "Sega Saturn": "Saturn", "Sega Genesis": "Genesis"}
PLACES = {"North America": 0, "United States": 0, "Canada": 0, "World": 1, "": 2, "Europe": 3, "United Kingdom": 3, "Oceania": 3, "Australia": 3}  # anything else is abroad
ABROAD = 9


def _file():
    return db.DATA / "boxes.db"


def ready() -> bool:
    return _file().exists()


def fronts(title: str, platform: str, anywhere=False) -> list[str]:
    """Addresses, the best first. Of several games with one name on one console it has to be the only one sold in North America, or there is none."""
    if not ready():
        return []
    con = sqlite3.connect(f"file:{_file()}?mode=ro", uri=True)
    try:
        for name in games.names(title):
            rows = con.execute("SELECT game, place, file FROM fronts JOIN names USING(game) WHERE name=? AND platform=? ORDER BY place", (games.key(name), platform)).fetchall()
            which = {r[0] for r in rows}
            if len(which) > 1:
                which = {r[0] for r in rows if r[1] == 0}
            if len(which) == 1 and (found := [PICTURES + file for game, place, file in rows if game in which and (anywhere or place < ABROAD)]):
                return found[:3]
    except sqlite3.Error:
        pass
    finally:
        con.close()
    return []


def build(source, to) -> int:
    """Keep what is needed of the file at [source]."""
    to.unlink(missing_ok=True)
    con = sqlite3.connect(to)
    con.executescript("PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; CREATE TABLE names(name TEXT, platform TEXT, game INTEGER); CREATE TABLE fronts(game INTEGER, place INTEGER, file TEXT);")
    here: dict[str, str] = {}
    with zipfile.ZipFile(source) as z, z.open("Metadata.xml") as f:
        parts = ET.iterparse(f, events=("start", "end"))
        root = next(parts)[1]
        for event, e in parts:
            if event == "start" or e.tag not in ("Game", "GameImage", "GameAlternateName"):
                continue
            game = e.findtext("DatabaseID") or ""
            if e.tag == "Game" and (platform := THEIRS.get(e.findtext("Platform") or "")):
                here[game] = platform
            name = e.findtext("Name" if e.tag == "Game" else "AlternateName")
            if game in here and e.tag == "GameImage":
                if e.findtext("Type") == "Box - Front" and (file := e.findtext("FileName")):
                    con.execute("INSERT INTO fronts VALUES(?,?,?)", (int(game), PLACES.get(e.findtext("Region") or "", ABROAD), file))
            elif game in here and name:
                con.execute("INSERT INTO names VALUES(?,?,?)", (games.key(name), here[game], int(game)))
            root.clear()
    con.executescript("DELETE FROM names WHERE game NOT IN (SELECT game FROM fronts); CREATE TABLE n AS SELECT DISTINCT * FROM names; DROP TABLE names; ALTER TABLE n RENAME TO names;"
                      "CREATE INDEX by_name ON names(name, platform); CREATE INDEX by_game ON fronts(game); VACUUM;")
    n = con.execute("SELECT count(*) FROM fronts").fetchone()[0]
    con.close()
    return n


def fetch(least=10_000) -> None:
    """Runs in a process of its own. What was there stays until the new one is complete."""
    big, new = db.DATA / "boxes.zip", db.DATA / "boxes.new"
    try:
        with httpx.stream("GET", ALL, headers=lookup.UA, timeout=60, follow_redirects=True) as r, open(big, "wb") as f:
            r.raise_for_status()
            for piece in r.iter_bytes(1 << 20):
                f.write(piece)
        if build(big, new) < least:
            raise ValueError("the file looks different now")
        os.replace(new, _file())
    finally:
        big.unlink(missing_ok=True)
        new.unlink(missing_ok=True)


def refresh() -> bool:
    """Once a week, for whoever has games. True when there is a new one."""
    tried = db.DATA / "boxes.tried"
    if _file().exists() and _file().stat().st_mtime > time.time() - DAYS * 86400 or tried.exists() and tried.stat().st_mtime > time.time() - 86400:
        return False
    with db.session() as con:
        if not con.execute("SELECT 1 FROM items i JOIN libraries l ON l.id=i.library_id WHERE l.format='game' LIMIT 1").fetchone():
            return False
    tried.touch()
    done = subprocess.run([sys.executable, "-m", "app.launchbox"], capture_output=True, text=True, timeout=1800, preexec_fn=lambda: os.nice(15))
    if done.returncode:
        raise lookup.SourceBusy(f"LaunchBox: {done.stderr.strip().splitlines()[-1][:200] if done.stderr.strip() else done.returncode}")
    return True


if __name__ == "__main__":
    fetch()
