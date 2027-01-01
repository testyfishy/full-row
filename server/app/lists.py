"""Which volumes of each series there are: what the sources say, and then what the person says, who has the last word.
Without the app: docker compose exec library python -m app.lists"""
import json
import re
import sys
from datetime import date, timedelta

from . import db

EMPTY = {"last": None, "ended": False, "never": [], "own": {}, "right": [], "on": ""}


def spoken(ns) -> str:
    """4 to 6 and 9"""
    runs: list[list[int]] = []
    for n in sorted(ns):
        runs[-1].append(n) if runs and n == runs[-1][-1] + 1 else runs.append([n])
    said = [p for r in runs for p in ([f"{r[0]} to {r[-1]}"] if len(r) > 2 else map(str, r))]
    return " and ".join(filter(None, (", ".join(said[:-1]), *said[-1:])))


def over(r: dict, n: int, released: str) -> bool:
    """Ruled out by the person: not a real book, or past the last one. What comes out after they said that counts again, unless the series has ended."""
    return n in r["never"] or bool(r["last"] and n > r["last"] and (r["ended"] or not released or released <= r["on"]))


def settled(found: list[dict], r: dict) -> list[dict]:
    blank = lambda n: {"volume": n, "released": "", "title": "", "isbn": ""}
    all_ = {v["volume"]: v for v in found}
    for n in range(1, (r["last"] or 0) + 1):
        all_.setdefault(n, blank(n))
    out = {n: v for n, v in all_.items() if not over(r, n, v["released"])}
    for n, mine in r["own"].items():
        out[int(n)] = (all_.get(int(n)) or blank(int(n))) | {k: v for k, v in mine.items() if v}
    return [out[n] for n in sorted(out)]


def doubts(now: list[dict], seen: dict, r: dict) -> list[dict]:
    """What doesn't add up, in words, with the volumes that would settle it. A list that stops early looks just like one that is complete."""
    today, old = date.today().isoformat(), (date.today() - timedelta(days=90)).isoformat()  # sources differ for a while about what is new
    here, by, out = {v["volume"] for v in now}, seen["by"], []
    more = [v for v in seen["other"] if v["released"] and v["released"] <= old and v["volume"] not in here and not over(r, v["volume"], v["released"])]
    if more:
        out.append({"say": f"{by} also lists {spoken({v['volume'] for v in more})}.", "add": more})
    if gone := [v for v in seen["gone"] if v["volume"] not in here | {m["volume"] for m in more} and not over(r, v["volume"], v["released"])]:
        ns = {v["volume"] for v in gone}
        out.append({"say": f"{spoken(ns)} {'was' if len(ns) == 1 else 'were'} listed before, and no longer {'is' if len(ns) == 1 else 'are'}.", "add": gone})
    last = max((v["volume"] for v in now if v["released"] and v["released"] <= today), default=0)
    if late := {v["volume"] for v in now if v["released"] > today and v["volume"] < last}:
        out.append({"say": f"{spoken(late)} is said to be still to come, but {last} is out."})
    books = [v["isbn"] for v in now if v["isbn"]]
    if twice := {v["volume"] for v in now if books.count(v["isbn"]) > 1}:
        out.append({"say": f"{spoken(twice)} are one and the same book."})
    if not by and not seen["from"] and not now and not r["last"]:
        out.append({"say": "No source knows this series, so there may be more volumes than you see here."})
    return [d for d in out if d["say"] not in r["right"]]


def alone(now: list[dict], seen: dict) -> set[int]:
    """Listed by one source only. Seldom wrong, since the other is often behind."""
    old, other = (date.today() - timedelta(days=90)).isoformat(), {v["volume"] for v in seen["other"]}
    return {v["volume"] for v in now if seen["by"] and v["released"] and v["released"] <= old and v["volume"] not in other}


def ruling(con, library_id: str, family: str) -> dict:
    row = con.execute("SELECT body FROM rulings WHERE library_id=? AND family=?", (library_id, family)).fetchone()
    return EMPTY | (json.loads(row["body"]) if row else {})


def rule(con, library_id: str, series: str, new: dict) -> None:
    """Keep what the person says. Saying the same twice changes nothing, and saying nothing takes it back."""
    f = db.family(series)
    was, new = ruling(con, library_id, f), EMPTY | new
    new["on"] = (was["on"] if new["last"] == was["last"] else date.today().isoformat()) if new["last"] else ""
    con.execute("DELETE FROM rulings WHERE library_id=? AND family=?", (library_id, f))
    if new != EMPTY:
        con.execute("INSERT INTO rulings VALUES(?,?,?,?,?)", (library_id, f, series, json.dumps(new, ensure_ascii=False), db.now()))


def newer(con) -> dict[tuple[str, str], list[dict]]:
    """By library and family, every list as it stands."""
    said = {(r["library_id"], r["family"]): EMPTY | json.loads(r["body"]) for r in con.execute("SELECT * FROM rulings")}
    found = {tuple(r["code"].split(":", 2)[1:]): json.loads(r["body"]) for r in con.execute("SELECT code, body FROM lookup_cache WHERE code LIKE 'newer:%'")}
    return {k: settled(found.get(k, []), said.get(k, EMPTY)) for k in found.keys() | said.keys()}


def series(con, library_id="", name="") -> list[dict]:
    """Everything about each numbered series, the ones to look at first."""
    groups: dict[tuple[str, str], list] = {}
    for r in con.execute("""SELECT i.library_id, i.series, i.volume, i.cover FROM items i JOIN libraries l ON l.id=i.library_id
                            WHERE l.format='print' AND i.holds='' AND i.volume IS NOT NULL AND i.series<>'' AND i.volume<1000 ORDER BY i.volume"""):
        groups.setdefault((r["library_id"], db.family(r["series"])), []).append(r)
    if name:
        groups = {k: g for k, g in groups.items() if k == (library_id, db.family(name))}
    lists, out = newer(con), []
    for (home, f), g in groups.items():
        row = con.execute("SELECT body, at FROM lookup_cache WHERE code=?", (f"seen:{home}:{f}",)).fetchone()
        seen = json.loads(row["body"]) if row else {}
        known = "other" in seen  # one from before this was kept says nothing yet
        seen = {"from": "", "by": "", "url": "", "other": [], "gone": []} | (seen if known else {})
        r, have = ruling(con, home, f), sorted({int(i["volume"]) for i in g})
        now = [v for v in lists.get((home, f), []) if v["volume"] > have[-1]]
        seen["other"] = [v for v in seen["other"] if v["volume"] > have[-1]]
        out.append(dict(library_id=home, family=f, series=g[0]["series"], have=have, missing=[n for n in range(1, have[-1]) if n not in {*have, *r["never"]}], later=now,
                        cover=next((i["cover"] for i in g if i["cover"]), ""), source=seen["from"], by=seen["by"], url=seen["url"], at=row["at"] if known else "",
                        alone=sorted(alone(now, seen)), doubts=doubts(now, seen, r) if known else [], ruling=r))
    return sorted(out, key=lambda s: (not s["doubts"], db.family(s["series"])))


def main(args: list[str]) -> None:
    """Nothing: what to look at. right <series>: it is as it should be. set <series> <json>: what the app would save. Add the library's name when two have the series."""
    with db.session() as con:
        if not args:
            todo = [{k: s[k] for k in ("series", "have", "later", "alone", "ruling")} | {"doubts": [d["say"] for d in s["doubts"]]} for s in series(con) if s["doubts"]]
            print(json.dumps(todo, indent=1, ensure_ascii=False))
            return
        what, name, *rest = args
        new = json.loads(rest.pop(0)) if what == "set" else {}
        homes = {r["id"]: r["name"] for r in con.execute("SELECT id, name FROM libraries")}
        hits = [s for s in series(con) if s["family"] == db.family(name) and (not rest or homes[s["library_id"]] == rest[0])]
        if what not in ("right", "set") or len(hits) != 1 or new.keys() - EMPTY.keys():
            sys.exit(f"{len(hits)} series called that. " + main.__doc__)
        s = hits[0]
        if what == "right":
            new = {"right": s["ruling"]["right"] + [d["say"] for d in s["doubts"]]}
        rule(con, s["library_id"], s["series"], s["ruling"] | new)
        print(json.dumps(series(con, s["library_id"], name)[0], ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1:])
