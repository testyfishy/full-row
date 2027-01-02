"""SQLite storage. One file, WAL mode, one connection per request."""
import os
import re
import sqlite3
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

DATA = Path(os.environ.get("DATA_DIR", "/data"))
DB = DATA / "library.db"
COVERS = DATA / "covers"

# What a lookup can recognise, and the format each belongs to.
KINDS = {"manga": "print", "light_novel": "print", "art_book": "print", "book": "print",
         "game": "game", "mtg": "card", "pokemon": "card", "console": "hardware", "accessory": "hardware"}
FORMATS = ("print", "game", "card", "hardware")
VIEWS = ("series", "list", "covers")
# A starting point only: name, format, icon, view, kinds that are sorted here when scanned.
LIBRARIES = [("Manga", "print", "manga", "series", "manga"), ("Light Novels", "print", "novel", "series", "light_novel"),
             ("Art & Game Books", "print", "art", "covers", "art_book"), ("Books", "print", "book", "list", "book"),
             ("Video Games", "game", "game", "covers", "game"), ("Consoles", "hardware", "console", "covers", "console"),
             ("Accessories", "hardware", "cable", "covers", "accessory"), ("Magic Cards", "card", "card", "covers", "mtg"),
             ("Pokémon Cards", "card", "card", "covers", "pokemon")]
STATUSES = ("unread", "in_progress", "done", "paused", "dropped")
# Why there is more than one: not decided yet, on purpose, by accident, or not really the same thing.
DUPLICATE = ("", "wanted", "accident", "no")
COMPLETENESS = ("", "loose", "no_manual", "no_box", "complete", "sealed",
                "mint", "near_mint", "light", "moderate", "heavy", "damaged", "graded")

# A game on a disc or cartridge, a card that only unlocks a download, or the download itself.
MEDIA = ("", "physical", "key_card", "digital")
LEFT = ("sold", "traded", "given", "lost")

SCHEMA = """
CREATE TABLE IF NOT EXISTS libraries(
  id TEXT PRIMARY KEY, name TEXT NOT NULL, format TEXT NOT NULL, icon TEXT DEFAULT '', view TEXT DEFAULT 'list',
  sorts TEXT DEFAULT '', position INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS items(
  id TEXT PRIMARY KEY, library_id TEXT NOT NULL REFERENCES libraries(id), title TEXT NOT NULL, subtitle TEXT DEFAULT '',
  series TEXT DEFAULT '', volume REAL, creators TEXT DEFAULT '', publisher TEXT DEFAULT '',
  platform TEXT DEFAULT '', language TEXT DEFAULT '', released TEXT DEFAULT '', pages INTEGER,
  description TEXT DEFAULT '', cover TEXT DEFAULT '', cover_url TEXT DEFAULT '', source TEXT DEFAULT '',
  needs_review INTEGER DEFAULT 0, status TEXT DEFAULT 'unread', rating INTEGER,
  started_on TEXT, finished_on TEXT, notes TEXT DEFAULT '', tags TEXT DEFAULT '', duplicate TEXT DEFAULT '',
  number TEXT DEFAULT '', finish TEXT DEFAULT '', labels TEXT DEFAULT '',
  box TEXT DEFAULT '', holds TEXT DEFAULT '',  -- the box set a volume came in, and for a box set the volumes inside, as 1-5
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS copies(
  id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
  acquired_on TEXT, completeness TEXT DEFAULT '', region TEXT DEFAULT '',
  location TEXT DEFAULT '', note TEXT DEFAULT '', media TEXT DEFAULT '', collector INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS barcodes(
  code TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE);
CREATE TABLE IF NOT EXISTS gone(  -- what was sold, given away or lost: the whole item and its copy as they were, so it can come back
  id TEXT PRIMARY KEY, item TEXT NOT NULL, copy TEXT NOT NULL, how TEXT NOT NULL, left_on TEXT DEFAULT '', note TEXT DEFAULT '', at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS lookup_cache(code TEXT PRIMARY KEY, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS checks(
  item_id TEXT PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE, at TEXT DEFAULT '', about TEXT DEFAULT '', saw TEXT,
  cover TEXT DEFAULT '', fault TEXT DEFAULT '', did TEXT DEFAULT '', fine TEXT DEFAULT '');
CREATE TABLE IF NOT EXISTS wants(  -- volumes to buy, or ordered already
  library_id TEXT NOT NULL REFERENCES libraries(id) ON DELETE CASCADE, family TEXT NOT NULL, volume INTEGER NOT NULL,
  series TEXT NOT NULL, state TEXT NOT NULL, at TEXT NOT NULL,
  platform TEXT DEFAULT '', cover TEXT DEFAULT '', released TEXT DEFAULT '', due TEXT DEFAULT '', note TEXT DEFAULT '', PRIMARY KEY(library_id, family, volume));  -- a game has no volume, but a platform. Due is the day it should arrive, and the note says where from
CREATE TABLE IF NOT EXISTS rulings(  -- what the person says of a series' volumes, which goes before any source
  library_id TEXT NOT NULL REFERENCES libraries(id) ON DELETE CASCADE, family TEXT NOT NULL, series TEXT NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL,
  PRIMARY KEY(library_id, family));
CREATE TABLE IF NOT EXISTS previews(  -- covers of volumes that aren't here: on the shopping list, or about to come out
  library_id TEXT NOT NULL REFERENCES libraries(id) ON DELETE CASCADE, family TEXT NOT NULL, volume INTEGER NOT NULL,
  cover TEXT DEFAULT '', at TEXT NOT NULL, isbn TEXT DEFAULT '', PRIMARY KEY(library_id, family, volume));
CREATE TABLE IF NOT EXISTS places(name TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS steam(app INTEGER PRIMARY KEY);  -- games of a Steam library that were added, so that one taken out stays out
CREATE TABLE IF NOT EXISTS decks(  -- decks bought ready to play, with what is in them. One that was removed stays, so it isn't found again
  library_id TEXT NOT NULL REFERENCES libraries(id) ON DELETE CASCADE, file TEXT NOT NULL, name TEXT NOT NULL, about TEXT DEFAULT '',
  credit TEXT DEFAULT '', cover TEXT DEFAULT '', cards TEXT NOT NULL, gone INTEGER DEFAULT 0, PRIMARY KEY(library_id, file));
CREATE TABLE IF NOT EXISTS faces(  -- the picture of a card set: its logo, or art from one of its cards
  library_id TEXT NOT NULL REFERENCES libraries(id) ON DELETE CASCADE, family TEXT NOT NULL, cover TEXT DEFAULT '', PRIMARY KEY(library_id, family));
CREATE TABLE IF NOT EXISTS changes(item_id TEXT PRIMARY KEY, rev INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ix_changes_rev ON changes(rev);
CREATE INDEX IF NOT EXISTS ix_items_library ON items(library_id, series, volume);
CREATE INDEX IF NOT EXISTS ix_copies_item ON copies(item_id);
CREATE INDEX IF NOT EXISTS ix_barcodes_item ON barcodes(item_id);
"""

# Every edit bumps a counter for its item, so a phone can ask for "everything since 412".
for _table, _id in (("items", "id"), ("copies", "item_id"), ("barcodes", "item_id")):
    for _event, _row in (("INSERT", "NEW"), ("UPDATE", "NEW"), ("DELETE", "OLD")):
        SCHEMA += f"""CREATE TRIGGER IF NOT EXISTS log_{_table}_{_event} AFTER {_event} ON {_table} BEGIN
          INSERT INTO changes VALUES({_row}.{_id}, (SELECT coalesce(max(rev),0)+1 FROM changes))
          ON CONFLICT(item_id) DO UPDATE SET rev=excluded.rev; END;
"""


# Without its box, there is nothing left of what was in it. Made last, since a library from before has no such columns until they are added.
BOXES = "CREATE TRIGGER IF NOT EXISTS empty_box AFTER DELETE ON items WHEN OLD.holds<>'' BEGIN DELETE FROM items WHERE box=OLD.id; END"


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def new_id() -> str:
    return uuid.uuid4().hex


def plain(title: str | None) -> str:
    """Titles compared without case, spaces or punctuation, which every source writes differently."""
    return re.sub(r"[\W_]+", "", (title or "").casefold().replace("&", "and"))


def family(series: str | None) -> str:
    """What a series is called once the differences between sources are set aside: punctuation, "The", a format such
    as (Manga), and the original title written beside the English one. The app has the same rule in model.dart."""
    s = (series or "").casefold().replace("×", " x ").strip()
    if (m := re.match(r"(.+?)(?: / |\s*\[)(.+?)\]?$", s)) and re.search(r"[\u3040-\u9fff\uac00-\ud7af]", m[1]) and re.search("[a-z]", m[2]):
        s = m[2]
    s = re.sub(r"^the\s+|,\s*the$", "", s)
    s = re.sub(r"\s*\((?:the )?(?:manga|manhwa|manhua|comics?|novels?|light novels?)\)$|[\s:]+(?:manga|light novels?)$", "", s)
    return plain(s) or plain(series)


def connect(path: Path | None = None) -> sqlite3.Connection:
    con = sqlite3.connect(path or DB, timeout=15, check_same_thread=False)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA foreign_keys=ON")
    con.create_function("plain", 1, plain, deterministic=True)
    con.create_function("family", 1, family, deterministic=True)
    return con


def init() -> None:
    COVERS.mkdir(parents=True, exist_ok=True)
    with session() as con:
        con.execute("PRAGMA journal_mode=WAL")
        upgrade(con)
        con.executescript(SCHEMA)
        for table, column, kind in (*(("items", c, "TEXT DEFAULT ''") for c in ("duplicate", "number", "finish", "labels", "box", "holds", "front")), ("copies", "media", "TEXT DEFAULT ''"),
                                    ("copies", "collector", "INTEGER DEFAULT 0"), ("previews", "isbn", "TEXT DEFAULT ''"),
                                    *(("wants", c, "TEXT DEFAULT ''") for c in ("platform", "cover", "released", "due", "note"))):  # added since the first version
            if column not in {r["name"] for r in con.execute(f"PRAGMA table_info({table})")}:
                con.execute(f"ALTER TABLE {table} ADD COLUMN {column} {kind}")
        con.execute(BOXES)
        con.execute("INSERT OR IGNORE INTO meta VALUES('epoch',?)", (new_id(),))
        if not con.execute("SELECT 1 FROM libraries").fetchone():
            con.executemany("INSERT INTO libraries VALUES(?,?,?,?,?,?,?)",
                            [(new_id(), *lib, n) for n, lib in enumerate(LIBRARIES)])


def upgrade(con) -> None:
    """The first version had fixed kinds in place of libraries. Also runs on backups from then."""
    if "kind" not in {r["name"] for r in con.execute("PRAGMA table_info(items)")}:
        return
    con.execute("PRAGMA foreign_keys=OFF")
    con.executescript("DROP INDEX ix_items_kind; ALTER TABLE copies DROP COLUMN price_cents;"
                      "ALTER TABLE items ADD COLUMN library_id TEXT NOT NULL DEFAULT '';" + SCHEMA)
    for n, lib in enumerate(LIBRARIES):
        library_id = new_id()
        con.execute("INSERT INTO libraries VALUES(?,?,?,?,?,?,?)", (library_id, *lib, n))
        con.execute("UPDATE items SET library_id=? WHERE kind=?", (library_id, lib[4]))
    con.execute("ALTER TABLE items DROP COLUMN kind")


@contextmanager
def session():
    con = connect()
    try:
        yield con
        con.commit()
    except BaseException:
        con.rollback()
        raise
    finally:
        con.close()
