"""Every printed card of each game in one small file. It lets a phone name a card from what its camera reads,
with no signal, and lets a list of cards be added without looking each one up."""
import csv
import gzip
import io
import json
import logging
import re
import sqlite3
import threading
import time
from functools import cache

import httpx

from . import codes, db, lookup

log = logging.getLogger("uvicorn.error")
FILE = db.DATA / "cards.db"
GAMES = {"mtg": "mtg", "pkm": "pokemon"}  # how a code starts, and the kind a library collects
WEEK = 7 * 86400
SCHEMA = """
CREATE TABLE IF NOT EXISTS sets(game TEXT, id TEXT, name TEXT, printed TEXT, year TEXT, size INTEGER, PRIMARY KEY(game, id));
CREATE TABLE IF NOT EXISTS cards(code TEXT PRIMARY KEY, game TEXT, set_id TEXT, number TEXT, name TEXT, alias TEXT, finishes TEXT, image TEXT);
CREATE INDEX IF NOT EXISTS ix_cards_set ON cards(game, set_id);
"""
_one = threading.Lock()


def open_db() -> sqlite3.Connection:
    con = sqlite3.connect(FILE, timeout=30)
    con.row_factory = sqlite3.Row
    con.executescript(SCHEMA)
    return con


def index_file(game: str):
    return db.DATA / f"cards-{game}.txt.gz"


def version(game: str) -> str:
    f = index_file(game)
    return str(int(f.stat().st_mtime)) if f.exists() else ""


def _magic(client) -> tuple[list, list]:
    """Scryfall publishes the whole catalog once a day as one file, so nothing is asked for card by card."""
    sets = [("mtg", s["code"], s["name"], s["code"].upper(), s.get("released_at", "")[:4], s.get("printed_size") or 0)
            for s in lookup._get(client, "https://api.scryfall.com/sets")["data"] if not s["digital"]]
    bulk = next(b for b in lookup._get(client, "https://api.scryfall.com/bulk-data")["data"] if b["type"] == "default_cards")
    cards = []
    with client.stream("GET", bulk["jsonl_download_uri"], timeout=120) as r:
        r.raise_for_status()
        with gzip.open(_Stream(r.iter_raw(1 << 16)), "rt", encoding="utf-8") as lines:
            for line in lines:
                c = json.loads(line)
                if c["digital"] or "paper" not in c["games"] or c["layout"] == "art_series":
                    continue
                finishes = "".join(f for f, name in (("n", "nonfoil"), ("f", "foil"), ("e", "etched")) if name in c["finishes"])
                alias = c.get("flavor_name") or (c["lang"] == "en" and c.get("printed_name")) or ""  # printed on the card in place of its name
                cards.append(("mtg", c["set"], c["collector_number"], c["name"], alias, finishes, c["id"]))
    return sets, cards


class _Stream(io.RawIOBase):
    """A download as a file, so 500 MB of cards is never held in memory."""

    def __init__(self, chunks):
        self.chunks, self.left = chunks, b""

    def readable(self):
        return True

    def readinto(self, b):
        if not self.left:
            self.left = next(self.chunks, b"")
        n = min(len(b), len(self.left))
        b[:n], self.left = self.left[:n], self.left[n:]
        return n


def _pokemon(client) -> tuple[list, list]:
    sets, cards = [], []
    for brief in lookup._get(client, "https://api.tcgdex.net/v2/en/sets"):
        if not brief["id"].islower():
            continue  # capitals mark the phone game, which has no real cards
        s = lookup._get(client, f"https://api.tcgdex.net/v2/en/sets/{lookup.quote(brief['id'])}")
        if not s:
            continue
        printed = (s.get("abbreviation") or {}).get("official") or ""
        sets.append(("pkm", s["id"], s["name"], printed, s.get("releaseDate", "")[:4], s["cardCount"]["official"]))
        cards += [("pkm", s["id"], c["localId"], c["name"], "", "", c.get("image", "")) for c in s["cards"]]
        time.sleep(0.1)
    return sets, cards


def refresh(game: str, older_than=WEEK) -> bool:
    """Fetch a game's cards again if the copy here is old. Everything stays usable until the new one is complete."""
    if not _one.acquire(blocking=False):
        return False
    try:
        if (v := version(game)) and time.time() - int(v) < older_than:
            return False
        with httpx.Client(timeout=30, headers=lookup.UA | {"Accept": "*/*"}, follow_redirects=True) as client:
            sets, cards = (_magic if game == "mtg" else _pokemon)(client)
        if len(cards) < 1000:
            raise ValueError(f"only {len(cards)} cards came back")
        con = open_db()
        with con:
            con.execute("DELETE FROM sets WHERE game=?", (game,))
            con.execute("DELETE FROM cards WHERE game=?", (game,))
            con.executemany("INSERT OR REPLACE INTO sets VALUES(?,?,?,?,?,?)", sets)
            con.executemany("INSERT OR IGNORE INTO cards VALUES(?,?,?,?,?,?,?,?)",
                            ((code, *c) for c in cards if (code := codes.normalize(f"{game}:{c[1]}:{c[2]}"))))
        _write_index(con, game)
        con.close()
        log.info("card list: %s %s cards", len(cards), game)
        return True
    finally:
        _one.release()


def _write_index(con, game: str) -> None:
    """What the phone keeps: a line for each set, then a line for each of its cards."""
    part = index_file(game).with_suffix(".part")
    with gzip.open(part, "wt", encoding="utf-8", newline="\n") as out:
        for s in con.execute("SELECT * FROM sets WHERE game=? ORDER BY year DESC, id", (game,)):
            rows = con.execute("SELECT number,name,alias,finishes FROM cards WHERE game=? AND set_id=? ORDER BY CAST(number AS INTEGER)=0, CAST(number AS INTEGER), rowid", (game, s["id"])).fetchall()
            if rows:
                out.write("\t".join(("=" + s["id"], s["name"], s["printed"], s["year"], str(s["size"]))) + "\n")
                out.writelines("\t".join(r).rstrip("\t") + "\n" for r in rows)
    part.replace(index_file(game))


def find(con, code: str) -> dict | None:
    """What is known about a card without asking anyone."""
    game, set_id, number, finish = codes.split_card(code)
    row = con.execute("SELECT c.*, s.name AS set_name, s.size FROM cards c JOIN sets s ON s.game=c.game AND s.id=c.set_id WHERE code=?",
                      (f"{game}:{set_id}:{number}",)).fetchone()
    if not row:
        return None
    shown = f"{set_id.upper()} {row['number']}" if game == "mtg" else f"{row['number']}/{row['size']}" if row["size"] else row["number"]
    return dict(kind=GAMES[game], title=row["name"], series=row["set_name"], number=shown, finish=finish, source="")


def picture(code: str) -> str:
    game, set_id, number, _ = codes.split_card(code)
    con = open_db()
    row = con.execute("SELECT image FROM cards WHERE code=?", (f"{game}:{set_id}:{number}",)).fetchone()
    con.close()
    if not row or not row["image"]:
        return ""
    i = row["image"]
    return f"https://cards.scryfall.io/small/front/{i[0]}/{i[1]}/{i}.jpg" if game == "mtg" else f"{i}/low.webp"


# Lists exported by other apps. Each names its columns differently, most specific first.
COLUMNS = {"name": ("card name", "name", "card", "product name", "title"),
           "set": ("set code", "set id", "edition code", "setcode", "edition", "set", "expansion"),
           "set_name": ("set name", "edition name", "edition", "set", "expansion"),
           "number": ("collector number", "card number", "collector #", "collectornumber", "number", "cn"),
           "count": ("quantity", "count", "qty", "amount", "owned"),
           "finish": ("foil", "finish", "printing", "variant", "foil/etched"),
           "condition": ("condition", "card condition")}
CONDITIONS = (("damaged", r"damag|poor|\bdmg?\b|\bpo\b"), ("moderate", r"moderate|\bmp\b|^good|\bgd\b"),
              ("light", r"light|slight|\blp\b|\bsp\b|excellent|\bex\b"), ("heavy", r"heav|\bhp\b|\bpl(ayed)?$"), ("near_mint", r"near|\bnm\b"), ("graded", r"graded|\bpsa\b|\bbgs\b"), ("mint", r"mint|\bm\b"))
LINE = re.compile(r"(?:(\d+)\s*x?\s+)?(.+?)(?:\s+[(\[]([\w.-]+)[)\]](?:\s+#?([^\s*]+))?)?(?:\s+\*?([FE])\*)?$", re.I)


def _finish(text: str, game: str) -> str:
    t = text.lower().strip("* ")
    if "etched" in t or t == "e":
        return "etched"
    if game == "pkm":
        return "reverse" if "reverse" in t else "holo" if "holo" in t or t == "foil" else ""
    return "foil" if t in ("f", "true", "yes", "1", "x") or "foil" in t and not t.startswith("non") else ""


def _rows(text: str) -> list[dict]:
    lines = [ln for ln in text.lstrip("\ufeff").splitlines() if ln.strip()]
    if lines and lines[0].lower().startswith("sep="):
        lines.pop(0)
    if not lines:
        return []
    mark = max(",;\t", key=lines[0].count)
    heads = [h.strip().lower() for h in next(csv.reader([lines[0]], delimiter=mark))]
    at = {k: next((heads.index(n) for n in names if n in heads), None) for k, names in COLUMNS.items()}
    if len(heads) > 1 and at["name"] is not None:
        out = []
        for cells in csv.reader(io.StringIO("\n".join(lines[1:])), delimiter=mark):
            row = {k: cells[i].strip() if i is not None and i < len(cells) else "" for k, i in at.items()}
            out.append(row | {"line": mark.join(cells)})
        return out
    out = []
    for ln in lines:
        if ln.startswith(("//", "#")) or re.fullmatch(r"(deck|sideboard|commander|companion|maybeboard|pok[eé]mon|trainer|energy)\W*\d*", ln.strip(), re.I):
            continue
        count, name, set_id, number, finish = LINE.fullmatch(ln.strip()).groups()
        out.append(dict(name=name, set=set_id or "", set_name="", number=number or "", count=count or "1", finish=finish or "", condition="", line=ln.strip()))
    return out


def read_list(text: str, game: str) -> dict:
    """Match a pasted or exported list to real cards. A line whose printing is unclear names its choices, which are
    listed once for all lines alike. Lines that match nothing come back as missed."""
    con = open_db()
    con.create_function("plain", 1, db.plain, deterministic=True)
    con.execute("CREATE TEMP TABLE named AS SELECT plain(name) AS k, code FROM cards WHERE game=? UNION ALL "
                "SELECT plain(substr(name,1,instr(name,' // ')-1)), code FROM cards WHERE game=? AND instr(name,' // ') UNION ALL "
                "SELECT plain(alias), code FROM cards WHERE game=? AND alias<>''", (game, game, game))
    con.execute("CREATE INDEX temp.ix_named ON named(k)")
    sets: dict[str, list] = {}  # a code such as G1 can mean more than one set
    for s in con.execute("SELECT * FROM sets WHERE game=? ORDER BY year DESC", (game,)):
        for k in {s["id"].lower(), db.plain(s["name"]), s["printed"].lower()} - {""}:
            sets.setdefault(k, []).append(s["id"])

    def is_named(code: str, name: str) -> bool:
        k = db.plain(name)
        return not k or any(k in n[0] or n[0] in k for n in con.execute("SELECT k FROM named WHERE code=?", (code,)))

    def choice(code: str, finish: str) -> dict:
        made = con.execute("SELECT finishes FROM cards WHERE code=?", (code,)).fetchone()[0]
        use = finish or {"f": "foil", "e": "etched"}.get(made[:1], "")  # some are only made in foil
        full = f"{code}:{use}" if use else code
        return {"code": full, **{k: v for k, v in find(con, full).items() if k in ("title", "series", "number", "finish")}}

    @cache  # basic lands come up on hundreds of lines
    def by_name(name: str, places: tuple) -> list[str]:
        hits = [h[0] for h in con.execute("SELECT DISTINCT n.code FROM named n JOIN cards c ON c.code=n.code JOIN sets s ON s.game=c.game AND s.id=c.set_id "
                                          "WHERE k=? ORDER BY s.year DESC", (name,))]
        return ([h for h in hits if h.split(":")[1] in places] if places else hits)[:60]

    rows, missed, choices = [], [], {}
    for r in _rows(text):
        count = int(m[0]) if (m := re.match(r"\d{1,4}", r["count"] or "1")) else 1
        if not count:
            continue
        places = sets.get(r["set"].lower()) or sets.get(db.plain(r["set_name"])) or sets.get(db.plain(r["set"])) or []
        finish = _finish(r["finish"], game)
        hits = [c for p in places if r["number"] and (c := codes.normalize(f"{game}:{p}:{r['number'].split('/')[0]}"))
                and con.execute("SELECT 1 FROM cards WHERE code=?", (c,)).fetchone() and is_named(c, r["name"])][:1]
        if not hits:  # no number, or it belongs to another card, so go by the name
            hits = by_name(db.plain(r["name"]), tuple(places))
        if not hits:
            missed.append(r["line"][:300])
            continue
        condition = next((c for c, p in CONDITIONS if re.search(p, r["condition"], re.I)), "") if r["condition"] else ""
        row = {**choice(hits[0], finish), "count": min(count, 500), "condition": condition, "pick": ""}
        if len(hits) > 1:
            row["pick"] = f"{db.plain(r['name'])}|{','.join(places)}|{finish}"
            if row["pick"] not in choices:
                choices[row["pick"]] = [choice(h, finish) for h in hits]
        rows.append(row)
    con.close()
    return {"rows": rows, "missed": missed, "choices": choices}
