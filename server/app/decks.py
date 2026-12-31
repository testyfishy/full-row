"""Decks sold ready to play. MTGJSON (free, MIT license) lists what is in every one, so cards can be sorted by the box they came in."""
import json
import re
import time
from collections import Counter
from datetime import datetime, timezone

from . import codes, db, lookup

URL = "https://mtgjson.com/api/v5/"
DIGITAL = re.compile(r"arena|mtgo|shandalar|historic brawl|duel of the planeswalkers|sample deck|enemy deck", re.I)
BASIC = {"Plains", "Island", "Swamp", "Mountain", "Forest", "Wastes"}


def _name(d: dict, set_name: str) -> tuple[str, str]:
    """A name that stands on its own, and a line about it: 'Revival Trance', 'Final Fantasy VI, Commander Deck, 2025'."""
    m = re.fullmatch(r"(.+?) \((.+)\)", d["name"])
    name, of = (m[1], " ".join(w if re.fullmatch("[IVX]+", w) else w.capitalize() for w in m[2].split())) if m else (d["name"], set_name)
    kind = d["type"]
    if kind in ("Starter Kit", "Welcome Deck", "Intro Pack"):  # these are called after their colors
        name, of, kind = f"{kind}: {name}", set_name, ""
    return name, ", ".join(filter(None, (of, kind, (d.get("releaseDate") or "")[:4])))


def listing(con, client) -> list[dict]:
    """Every deck, newest first, fetched at most once a week."""
    week = datetime.fromtimestamp(time.time() - 7 * 86400, timezone.utc).isoformat(timespec="seconds")
    if row := con.execute("SELECT body FROM lookup_cache WHERE code='decks' AND at>?", (week,)).fetchone():
        return json.loads(row["body"])
    sets = {s["id"].upper(): s["name"] for s in lookup.card_sets(con, "mtg")}
    out = []
    for d in sorted((lookup._get(client, URL + "DeckList.json") or {}).get("data", []), key=lambda d: d.get("releaseDate") or "", reverse=True):
        if not DIGITAL.search(d["type"]):
            name, about = _name(d, sets.get(d["code"], ""))
            out.append(dict(file=d["fileName"], name=name, about=about, set=d["code"].lower()))
    if out:
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES('decks',?,?)", (json.dumps(out), db.now()))
        con.commit()
    return out


def fetch(client, file: str) -> dict | None:
    """What is in a deck, and the card that stands for it: its commander, or its rarest."""
    d = (lookup._get(client, f"{URL}decks/{lookup.quote(file)}.json") or {}).get("data")
    if not d:
        return None
    inside = [c for part in ("commander", "mainBoard", "sideBoard") for c in d.get(part) or []]
    count, names = Counter(), {}
    for c in inside:
        if code := codes.normalize(f"mtg:{c['setCode']}:{c['number']}"):
            count[code] += c["count"]
            names[code] = c["name"]
    rank = {"mythic": 0, "rare": 1, "uncommon": 2}
    face = next(iter(d.get("commander") or sorted(inside, key=lambda c: ("Legendary" not in c.get("type", ""), rank.get(c.get("rarity"), 3)))), None)
    art = (face or {}).get("identifiers", {}).get("scryfallId", "")
    shiny = [c for c in inside if c["name"] not in BASIC]
    return dict(foil=sum(bool(c.get("isFoil")) for c in shiny) / (len(shiny) or 1), cards=[[code, names[code], n] for code, n in count.items()], credit=(face or {}).get("artist") or "",
                picture=f"https://cards.scryfall.io/art_crop/front/{art[0]}/{art[1]}/{art}.jpg" if art else "")


def owned(con, library_id: str, foil=False) -> Counter:
    """How many of each printing there are, whatever the finish, or only the shiny ones."""
    out = Counter()
    for r in con.execute("""SELECT b.code, (SELECT count(*) FROM copies c WHERE c.item_id=i.id) n FROM items i JOIN barcodes b ON b.item_id=i.id
                            WHERE i.library_id=? AND b.code LIKE 'mtg:%'""", (library_id,)):
        code = r["code"].split(":")
        if len(code) > 3 or not foil:
            out[":".join(code[:3])] += r["n"]
    return out


def share(cards: list, have: Counter) -> float:
    """How much of a deck is here, by exact printing. Basic lands say nothing, since every deck has them."""
    real = [(c, n) for c, name, n in cards if name not in BASIC]
    return sum(min(n, have[c]) for c, n in real) / (sum(n for _, n in real) or 1)


def kept(con) -> list[dict]:
    return [dict(r) | {"cards": json.loads(r["cards"])} for r in con.execute(
        "SELECT library_id, file, name, about, credit, cover, cards FROM decks WHERE gone=0 ORDER BY rowid")]
