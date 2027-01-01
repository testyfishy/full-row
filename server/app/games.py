"""Which game this is. Every way into the collection asks here: a scan, a typed title, a list from another app, and the check.
Shops, collectors and databases all write a name differently, so the other names of a game count too, and the console has to be right."""
import difflib
import re
import unicodedata

from . import db, lookup

THEIR = {"PlayStation Portable": "PSP", "PlayStation Vita": "PS Vita", "Nintendo Entertainment System": "NES", "Family Computer": "NES", "Super Famicom": "Super Nintendo",
         "Nintendo DSi": "Nintendo DS", "PlayStation VR": "PlayStation 4", "PlayStation VR2": "PlayStation 5", "DOS": "PC"}
EDITION = re.compile(r"[\s:,–-]+(?:(?:the|a|digital|day|one|first|launch|limited|special|standard|deluxe|premium|collector['’]?s|steelbook|ultimate|complete|gold|definitive|anniversary|\d+th)\s+)+edition\b.*$", re.I)
ROMAN = ("I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV", "XVI")
WHOLE = re.compile(r"(?:the)?(?:trilogy|complete|full)?(?:pack|collection|bundle|trilogy|compilation)")  # what a database adds to the name of several games in one box


def names(title: str) -> list[str]:
    """A game's name, then without what a shop adds to it."""
    bare = re.sub(r"\s*[\[(][^\])]*[\])]", "", re.sub(r"^(?:nintendo|sony|microsoft|sega)[™®]\s+", "", title, flags=re.I)).strip()
    short = EDITION.sub("", bare)
    return list(dict.fromkeys(filter(None, (title, bare, short, _digits(short)))))


def _digits(t: str) -> str:
    return re.sub(r"\b[IVX]+\b", lambda m: str(ROMAN.index(m[0]) + 1) if m[0] in ROMAN[1:9] + ROMAN[10:] or m[0] == "I" and t[m.end():m.end() + 2] == ".5" else m[0], t)


def with_edition(name: str, shop: str) -> str:
    """The proper name of a game, and the edition that a shop says it is."""
    said = EDITION.search(re.sub(r"[\[(]", ": ", re.sub(r"[\])]", "", shop)))
    said = said[0].strip(" :,–-") if said else ""
    return f"{name} [{said}]" if said and db.plain(said) not in db.plain(name) else name


def key(title: str) -> str:
    """A name without accents, articles and marks, and with its numbers written one way."""
    t = "".join(c for c in unicodedata.normalize("NFD", re.sub("[™®©]", "", title)) if not unicodedata.combining(c))
    t = re.sub(r"\b(?:the|a|an)\b", "", re.sub(r"\bdot hack\b", ".hack", t, flags=re.I), flags=re.I)
    return db.plain(_digits(t))


def console(name: str) -> str:
    return THEIR.get(name) or lookup.guess_platform(name)


def find(client, title: str, platform: str = "") -> tuple[dict | None, str]:
    """(the game, "") when there is no doubt which one it is, or else (None, the name that comes closest)."""
    seen: dict[str, dict] = {}
    def ask(name: str, exact=False) -> None:
        for g in lookup.igdb_search(client, name, exact=exact):
            seen.setdefault(f"{g['title']}|{g.get('platforms')}", g)
    here = lambda g: not platform or platform in map(console, g.get("platforms") or [])
    called = lambda g: [key(g["title"]), *map(key, g.get("names") or [])]
    best = lambda found, k: min(found, key=lambda g: (key(g["title"]) != k, not g.get("cover_url"), -len(g.get("platforms") or [])), default=None)
    tried = names(title)
    for name in tried:
        ask(name, exact=True)
        if not any(here(g) and key(name) in called(g) for g in seen.values()):
            ask(name)
        k = key(name)
        if hit := best([g for g in seen.values() if here(g) and k in called(g)], k):
            namesakes = [g["cover_url"] for g in seen.values() if k in called(g) and g.get("cover_url") and g["cover_url"] != hit.get("cover_url")]
            return hit | {"namesakes": namesakes}, ""
        whole = [g for g in seen.values() if here(g) and len(k) > 12 and any(c.startswith(k) and WHOLE.fullmatch(c[len(k):]) for c in called(g))]
        if len(whole) == 1:
            return whole[0], ""
        longer = [g for g in seen.values() if here(g) and len(k) > 12 and any(c.startswith(k) or c.endswith(k) for c in called(g))]
        if len(longer) == 1:
            return longer[0], ""
    k = key(tried[-1])
    elsewhere = [g for g in seen.values() if k in called(g)]
    if len(elsewhere) == 1 and not (elsewhere[0].get("platforms") and platform in ("", "PC")):  # the list of consoles has gaps, but two of one name are two games
        return elsewhere[0], ""
    words = tried[-1].split()
    while not any(map(here, seen.values())) and len(words) > 2:  # nothing like it: ask for less of the name
        words.pop()
        ask(" ".join(words))
    near = lambda g: max(difflib.SequenceMatcher(None, k, c).ratio() for c in called(g))
    close = max(filter(here, seen.values()), key=near, default=None)
    return None, close["title"] if close and near(close) > .55 else ""
