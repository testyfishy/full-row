"""What is about to come out: every manga and light novel in English, and games for the consoles someone follows.

Nothing is asked for until the app wants to see it, and then once a day at most, from places that allow it:
- Books: Seven Seas and Yen Press by their own calendars, RanobeDB for light novels, and the list Anime News Network shows to everyone.
- Games: IGDB for the days. Whether there is a box comes from UPCitemdb, where a box on sale ahead of its day has a barcode, and for Switch 2
  from Nintendo Life, who keep count of which cards hold the game and which are only a key to a download. What nobody says stays unsaid."""

import hashlib
import html
import json
import re
import threading
import time
from datetime import date, datetime, timedelta, timezone

import httpx

from . import codes, db, lookup
from .lookup import SourceBusy, split_volume

BOOKS = ("manga", "light_novel")
PLATFORMS = {"Nintendo Switch 2": 508, "Nintendo Switch": 130, "PlayStation 5": 167, "PlayStation 4": 48, "Xbox Series X|S": 169, "PC": 6}
SWITCH_2 = "Nintendo Switch 2"
DAYS = 366  # how far ahead
BOXES = 35  # searches for a box in a day. There are 100 for everything, and scanning goes first
UA = {"User-Agent": "FullRow-bot (+https://github.com/testyfishy/full-row)"}
PICTURES = db.DATA / "soon"


def _get(client, url: str, **kw) -> httpx.Response:
    try:
        r = client.get(url, headers=UA, timeout=30, **kw)
    except httpx.HTTPError as e:
        raise SourceBusy(f"no answer from {httpx.URL(url).host}") from e
    if r.status_code != 200:
        raise SourceBusy(f"{httpx.URL(url).host} said {r.status_code}")
    return r


def _words(text: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", text))).strip()


def _book(kind: str, name: str, released: str, source: str, url: str, **more) -> dict:
    series, volume = split_volume(re.sub(r"\s*\((?:manga|manhwa|manhua|comic|light novel|novel)\)", "", name, flags=re.I).strip())
    return {"kind": kind, "title": series, "volume": int(volume) if volume and volume == int(volume) else 0, "released": released, "source": source, "url": url,
            "publisher": "", "isbn": "", "platform": "", "media": "physical", "cover": "", "human": "", **more}


# Books -----------------------------------------------------------------------------------------------------------------------

def seven_seas(client) -> list[dict]:
    at = "https://sevenseasentertainment.com/release-dates/"
    out = []
    for row in re.findall(r"<tr[^>]*>(.*?)</tr>", _get(client, at).text, re.S):
        cells = re.findall(r"<td[^>]*>(.*?)</td>", row, re.S)
        if len(cells) < 4 or not re.fullmatch(r"\d{4}-\d\d-\d\d", day := _words(cells[0])) or "[ebook]" in cells[1].lower():
            continue
        kind = {"manga": "manga", "manhwa": "manga", "manhua": "manga", "light novel": "light_novel", "novel": "light_novel"}.get(_words(cells[2]).lower())
        isbn = codes.normalize(_words(cells[3]))
        if kind and codes.is_isbn(isbn):  # the ones without a number are files
            link = re.search(r'href="([^"]+)"', cells[1])
            out.append(_book(kind, _words(cells[1]), day, "Seven Seas", link[1] if link else at, publisher="Seven Seas", isbn=isbn))
    return out


YEN_BOOK = re.compile(r'<a href="(/titles/(\d{13})-[^"]*)">(.*?)</a>', re.S)


def yen(client, months=7, pause=1.0) -> list[dict]:
    out, first = [], date.today().replace(day=1)
    for n in range(months):
        y, m = divmod(first.month - 1 + n, 12)
        text = _get(client, f"https://yenpress.com/calendar?year={first.year + y}&month={m + 1}").text
        for path, isbn, body in YEN_BOOK.findall(text[max(text.find("releases-box"), 0):]):
            label, day, name = (re.search(p, body, re.S) for p in (r'white-label[^>]*>(.*?)<', r'label-date[^>]*>\s*(\d{1,2})', r"<h3[^>]*>(.*?)</h3>"))
            kind = {"manga": "manga", "comics": "manga", "novels": "light_novel"}.get(label and label[1].strip().lower())
            if kind and day and name:
                picture = re.search(r'src="(https://images\.yenpress\.com/[^"]+)"', body)
                out.append(_book(kind, _words(name[1]), f"{first.year + y}-{m + 1:02}-{int(day[1]):02}", "Yen Press", f"https://yenpress.com{path}", publisher="Yen Press",
                                 isbn=isbn, cover=html.unescape(picture[1]) if picture else ""))
        time.sleep(pause)
    return out


def ranobe(client, pause=1.0) -> list[dict]:
    """Light novels from every publisher, kept by readers. Open data, under the Open Database License."""
    out, page, pages = [], 1, 1
    while page <= min(pages, 6):
        r = _get(client, "https://ranobedb.org/api/v0/releases", params={"rl": "en", "rf": "print", "limit": 100, "page": page, "sort": "Release date asc",
                 "minDate": date.today().isoformat(), "maxDate": (date.today() + timedelta(DAYS)).isoformat()}).json()
        pages, page = int(r.get("totalPages") or 1), page + 1
        for b in r["releases"]:
            n = str(b["release_date"])
            day = f"{n[:4]}-{n[4:6]}-{n[6:8]}" if len(n) == 8 else ""
            if not re.fullmatch(r"20\d\d-(0[1-9]|1[0-2])-\d\d", day):
                continue
            picture = b.get("image") or {}
            out.append(_book("light_novel", b["title"], day[:7] if day.endswith(("-00", "-99")) else day, "RanobeDB", f"https://ranobedb.org/release/{b['id']}", isbn=b.get("isbn13") or "",
                             cover=f"https://images.ranobedb.org/{picture['filename']}" if picture.get("filename") and not picture.get("nsfw") else ""))
        time.sleep(pause)
    return out


ANN_ROW = re.compile(r'releases\.php\?id=(\d+)"><font[^>]*><b>(.*?)</b>.*?title="([^"]*)".*?(\d{4}-\d\d-\d\d)', re.S)


def news(client) -> list[dict]:
    """Every publisher's, but only what is on the one page they let programs read."""
    out = []
    for id_, name, who, day in ANN_ROW.findall(_get(client, "https://www.animenewsnetwork.com/encyclopedia/releases.php").text):
        name = _words(name)
        if m := re.search(r"\s*(?:(?:- )?\[[^\]]*\] )?\((GN|Novel)(?: (\d+(?:-\d+)?)(?: of \d+)?)?\)$", name):
            out.append(_book("manga" if m[1] == "GN" else "light_novel", name[:m.start()] + (f", Vol. {m[2]}" if m[2] else ""), day, "Anime News Network",
                             f"https://www.animenewsnetwork.com/encyclopedia/releases.php?id={id_}", publisher=_words(who)))
    return out


# Games -----------------------------------------------------------------------------------------------------------------------

def name_of(title: str) -> str:
    """A game's name without the console and the edition around it."""
    t = re.sub(r"[™®©]", "", title)
    t = re.sub(r"\s*[-–—:(]*\s*(?:for )?(?:the )?nintendo switch ?(?:™)? ?2(?: edition)?\)?(?=\s*(?:$|[-+–]))", "", t, flags=re.I)
    return db.family(t)


LIFE = "https://www.nintendolife.com/"
LIFE_GAME = re.compile(r'<li[^>]*>\s*<a href="(games/[^"]+)">([^<]+)</a>\s*\(Switch 2\)\s*(?:<br\s*/?>)?\s*<em>([^<]*)</em>')
MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]


def _when(text: str) -> tuple[str, str]:
    """A day, a month or a year out of words, and the words for anything between."""
    if m := re.match(r"(\d{1,2})(?:st|nd|rd|th) ([A-Z][a-z]{2})[a-z]* (\d{4})", text):
        return f"{m[3]}-{MONTHS.index(m[2].lower()) + 1:02}-{int(m[1]):02}", ""
    if m := re.match(r"Q([1-4]) (\d{4})", text):
        return f"{m[2]}-{int(m[1]) * 3:02}", m[0]
    if m := re.match(r"([A-Z][a-z]{2})[a-z]* (\d{4})", text):
        return (f"{m[2]}-{MONTHS.index(m[1].lower()) + 1:02}", "") if m[1].lower() in MONTHS else ("", "")
    m = re.match(r"(20\d\d)\b", text)
    return (m[1], "") if m else ("", "")


def cards(client, pause=6.0) -> dict[str, dict]:
    """For Switch 2: which games are on their card, and which cards are only a key. Just what was confirmed, and not the lists for Japan."""
    out = {}
    for page, media in (("every-nintendo-switch-2-game-key-card-release", "key_card"), ("every-nintendo-switch-2-physical-release-with-the-full-game-on-the-cart", "physical")):
        text = _get(client, f"{LIFE}guides/{page}").text
        end = min((m.start() for m in re.finditer(r"<h2[^>]*>\s*(?:Rumoured|Confirmed Switch 2 Game-Key Cards \(Japan)", text)), default=len(text))
        for path, title, about in LIFE_GAME.findall(text[:end]):
            bits = [b.strip() for b in _words(about).split(" / ")]
            released, human = _when(bits[0])
            out[name_of(_words(title))] = {"title": _words(title), "media": media, "released": released, "human": human, "publisher": bits[1] if len(bits) > 1 else "",
                                           "url": LIFE + path.lstrip("/")}
        time.sleep(pause)
    if len(out) < 20:
        raise SourceBusy("Nintendo Life's lists look different now")
    return out


NOT_GAMES = {"DLC", "Expansion", "Mod", "Episode", "Season", "Pack", "Update", "DLC / Addon", "DLC/Addon", "Pack / Addon", "Mod / Hack"}


def games(client, platform: str) -> list[dict]:
    """A year of days for one console, in North America or everywhere."""
    now, out, seen = int(time.time()), [], {}
    popular = " & game.hypes > 4" if platform == "PC" else ""  # thousands come out for a PC
    for skip in (0, 500):
        rows = lookup.igdb(client, "release_dates", f"""where platform = {PLATFORMS[platform]} & date > {now - 92 * 86400} & date < {now + DAYS * 86400}{popular};
            sort date asc; limit 500; offset {skip}; fields date,date_format,human,release_region.region,game.name,game.hypes,game.game_type.type,game.cover.image_id,
            game.url,game.involved_companies.company.name,game.involved_companies.publisher;""")
        for r in rows:
            g, where = r.get("game") or {}, (r.get("release_region") or {}).get("region", "worldwide")
            if not g.get("name") or where not in ("worldwide", "north_america") or (g.get("game_type") or {}).get("type") in NOT_GAMES:
                continue
            day = datetime.fromtimestamp(r["date"], timezone.utc).date().isoformat()
            shape = r.get("date_format") or 0  # a day, a month, a year, then the four quarters
            it = {"kind": "game", "title": g["name"], "volume": 0, "released": day if shape == 0 else day[:4] if shape == 2 else day[:7], "human": r.get("human", "") if shape > 2 else "",
                  "publisher": next((c["company"]["name"] for c in g.get("involved_companies", []) if c.get("publisher")), ""), "isbn": "", "platform": platform, "media": "",
                  "cover": f"https://images.igdb.com/igdb/image/upload/t_cover_big_2x/{g['cover']['image_id']}.jpg" if g.get("cover") else "",
                  "hypes": g.get("hypes") or 0, "url": g.get("url", ""), "source": "IGDB"}
            if g["id"] not in seen or where == "north_america":  # the day here goes before the day elsewhere
                seen[g["id"]] = it
        if len(rows) < 500:
            break
    out += seen.values()
    return out


AFTER = "edition|deluxe|standard|launch|collector|dayone|special|limited|ultimate|gold|premium|complete|steelbook|physical|video|for|xbox|playstation|ps[45]|nintendo"


def has_box(client, title: str, platform: str) -> str:
    """'physical' when a shop has the box under a barcode, 'digital' when the box holds only a code, and nothing when there is none to be found."""
    try:
        r = client.get("https://api.upcitemdb.com/prod/trial/search", params={"s": f"{title} {platform}", "match_mode": 0, "type": "product"}, timeout=20)
        d = r.json()
    except (httpx.HTTPError, ValueError) as e:
        raise SourceBusy("no answer from UPCitemdb") from e
    if r.status_code == 429 or d.get("code") in ("TOO_FAST", "EXCEED_LIMIT"):
        raise SourceBusy("UPCitemdb has had enough questions for now")
    want = name_of(title)
    for i in d.get("items", []):
        it = i.get("title", "")
        on, got = lookup.guess_platform(it), name_of(lookup.tidy_retail_title(it, platform))
        if (on == platform or on == "Xbox Series X" and platform.startswith(on)) and re.match(rf"{re.escape(want)}($|{AFTER})", got):
            return "digital" if re.search(r"code in (?:a )?box|digital (?:code|download)|download code", it, re.I) else "physical"
    return ""


# Kept ----------------------------------------------------------------------------------------------------------------------

def _read(con, code: str):
    row = con.execute("SELECT body, at FROM lookup_cache WHERE code=?", (code,)).fetchone()
    return (json.loads(row["body"]), row["at"]) if row else (None, "")


def _keep(code: str, body, at: str | None = None) -> None:
    with db.session() as con:
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (code, json.dumps(body), at or db.now()))
        con.commit()


def _id(i: dict) -> str:
    return hashlib.sha1(f"{i['kind']}|{db.family(i['title'])}|{i['volume']}|{i['platform']}".encode()).hexdigest()[:14]


def one_of_each(found: list[dict]) -> list[dict]:
    """The same book from several places is one. The first place counts, and the others fill in what it lacks."""
    out: dict[str, dict] = {}
    numbers: dict[str, str] = {}
    for i in found:
        k = numbers.get(i["isbn"]) if i["isbn"] else None
        k = k or _id(i)
        if k in out:
            out[k] |= {f: i[f] for f in ("isbn", "cover", "publisher") if i[f] and not out[k][f]}
        else:
            out[k] = {**i, "id": k}
        if i["isbn"]:
            numbers[i["isbn"]] = k
    return sorted(out.values(), key=lambda i: (i["released"], i["title"]))


def look_books(client) -> None:
    found, missed = [], []
    for ask in (seven_seas, yen, ranobe, news):
        try:
            got = ask(client)
            _keep(f"soon:from:{ask.__name__}", got)
        except (SourceBusy, ValueError, KeyError) as e:  # one that is away, or looks different now, keeps what it said last
            missed.append(f"{ask.__name__}: {e}")
            with db.session() as con:
                got = _read(con, f"soon:from:{ask.__name__}")[0] or []
        found += got
    for kind in BOOKS:
        _keep(f"soon:{kind}", one_of_each([i for i in found if i["kind"] == kind]))
    if len(missed) == 4:
        raise SourceBusy("; ".join(missed))


def look_games(client, platform: str) -> None:
    found = games(client, platform)
    if platform == SWITCH_2:
        try:
            _keep("soon:from:cards", known := cards(client))
        except SourceBusy:
            with db.session() as con:
                known = _read(con, "soon:from:cards")[0] or {}
        for i in found:
            if c := known.pop(name_of(i["title"]), None):
                i |= {"media": c["media"], "url": c["url"], "source": "IGDB, Nintendo Life"}
                if len(c["released"]) > len(i["released"]):  # a quarter says more than a year
                    i |= {"released": c["released"], "human": c["human"]}
        today = (date.today() - timedelta(92)).isoformat()
        found += [{"kind": "game", "volume": 0, "isbn": "", "platform": platform, "cover": "", "hypes": 0, "source": "Nintendo Life", **c}
                  for c in known.values() if c["released"] >= today[:len(c["released"])] and c["released"]]
    _keep(f"soon:{platform}", one_of_each(found))


def look_boxes(client, platforms: list[str], pause=17.0) -> None:
    """Search for the boxes nobody has looked for, the most awaited games first. No box yet is asked again in two weeks."""
    today = date.today().isoformat()
    with db.session() as con:
        spent = (_read(con, "soon:searched")[0] or {}).get(today, 0)
        known = {r["code"]: (json.loads(r["body"]), r["at"]) for r in con.execute("SELECT code, body, at FROM lookup_cache WHERE code LIKE 'soon:box:%'")}
        due = [i for p in platforms if p in PLATFORMS and p != "PC" for i in _read(con, f"soon:{p}")[0] or []]
    old = (datetime.now(timezone.utc) - timedelta(14)).isoformat()
    due = [i for i in due if not i["media"] and ((k := known.get(f"soon:box:{i['id']}")) is None or not k[0] and k[1] < old)]
    for i in sorted(due, key=lambda i: -i.get("hypes", 0))[:max(0, BOXES - spent)]:
        try:
            box = has_box(client, i["title"], i["platform"])
        except SourceBusy:
            return
        spent += 1
        _keep(f"soon:box:{i['id']}", box)
        _keep("soon:searched", {today: spent})
        time.sleep(pause)


_at_work = threading.Lock()


def look(what: list[str] | None = None) -> None:
    """Bring up to date what someone follows. Without [what], everything the app asked for in the last two months."""
    if not _at_work.acquire(blocking=False):
        return
    try:
        with db.session() as con:
            asked = _read(con, "soon:asked")[0] or {}
            since = (date.today() - timedelta(60)).isoformat()
            what = what or [w for w, day in asked.items() if day >= since]
            old = (datetime.now(timezone.utc) - timedelta(hours=22)).isoformat()
            due = [w for w in what if _read(con, f"soon:{w}")[1] < old]
        if not what:
            return
        with httpx.Client(timeout=30, follow_redirects=True) as client:
            try:
                if any(w in BOOKS for w in due):
                    look_books(client)
                for p in due:
                    if p in PLATFORMS:
                        look_games(client, p)
                look_boxes(client, what)
            except SourceBusy:
                pass  # tomorrow again. What is known stays
        tidy()
    finally:
        _at_work.release()


def ask(what: list[str]) -> dict:
    """What is known of these, and note that somebody wants them kept up to date."""
    what, today = [w for w in what if w in BOOKS or w in PLATFORMS], date.today().isoformat()
    with db.session() as con:
        asked = _read(con, "soon:asked")[0] or {}
        kept = {w: _read(con, f"soon:{w}") for w in what}
        boxes = {r["code"][9:]: json.loads(r["body"]) for r in con.execute("SELECT code, body FROM lookup_cache WHERE code LIKE 'soon:box:%'")}
    if any(asked.get(w) != today for w in what):
        _keep("soon:asked", {d: day for d, day in asked.items() if day >= (date.today() - timedelta(90)).isoformat()} | {w: today for w in what})
    old = (datetime.now(timezone.utc) - timedelta(hours=22)).isoformat()
    stale = [w for w in what if kept[w][1] < old]
    since, out = (date.today() - timedelta(92)).isoformat(), []
    for w in what:
        for i in kept[w][0] or []:
            if i["released"][:10] < since[:len(i["released"])]:
                continue
            if not i["media"] and (box := boxes.get(i["id"])):
                # A box for Switch 2 may hold only a key, and nobody has said which it is.
                i["media"] = "box" if box == "physical" and i["platform"] == SWITCH_2 else box
            if i["kind"] == "game" and not i["media"] and not i.get("hypes"):
                continue  # one of hundreds of small downloads that nobody waits for
            out.append({k: i[k] for k in ("id", "kind", "title", "volume", "released", "human", "publisher", "platform", "media", "isbn", "url", "source")}
                       | {"cover": f"up-{i['id']}.jpg" if i["cover"] or i["isbn"] else "", "checked": i["id"] in boxes or bool(i["media"])})
    return {"items": sorted(out, key=lambda i: (i["released"], i["title"])), "stale": stale, "first": [w for w in what if not kept[w][1]]}


def about(id_: str) -> dict | None:
    with db.session() as con:
        for w in (*BOOKS, *PLATFORMS):
            for i in _read(con, f"soon:{w}")[0] or []:
                if i["id"] == id_:
                    return i
    return None


def tidy() -> None:
    """Pictures of what came out long ago, unless it is still on the shopping list."""
    if PICTURES.is_dir():
        with db.session() as con:
            wanted = {r[0] for r in con.execute("SELECT cover FROM wants")}
        for f in PICTURES.iterdir():
            if f.stat().st_mtime < time.time() - 200 * 86400 and f.name not in wanted:
                f.unlink(missing_ok=True)
