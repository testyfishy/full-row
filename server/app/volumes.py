"""Which volumes of a series are out, or announced, after the last one here.
A publisher's own list comes first, found by the number of a volume the person owns, so it can only be the right series. Google Books covers the rest."""
import html
import re
import time
import unicodedata
from datetime import date, datetime

import httpx

from . import codes, lookup
from .db import family
from .lookup import UA, SourceBusy, split_volume

BIG = re.compile(r"\bomnibus\b|\b\d-in-\d\b|\bdeluxe\b|\bcollector['’]?s\b|\bperfect\b|\blegendary\b|\bvizbig\b|\bcolossal\b|\bmaster['’]?s edition\b", re.I)
MARK = re.compile(r"\((?:the )?(light novel|novel|manga|comic|manhwa|graphic novel)\)", re.I)
NOVELS = re.compile(r"\byen on\b|\bj-novel|\bairship\b", re.I)
NOBODY = ("national", "penguin", "random", "hachette", "simon", "diamond", "unknown")  # who sends it to shops, not who makes it
REPRINTS = re.compile(r"forgotten books|hardpress|independently|createspace|lightning source|classic reprint", re.I)
HOUSES = {"wattpad": "webtoon", "little": "yen", "ize": "yen", "jy": "yen", "vertical": "kodansha"}


def core(name: str) -> str:
    """A series' name without what tells its editions apart."""
    name = "".join(c for c in unicodedata.normalize("NFKD", name) if not unicodedata.combining(c))
    return family(re.sub(r"\b(?:the )?manga\b|\bedition\b|\bcollection\b", " ", BIG.sub(" ", MARK.sub(" ", name)), flags=re.I))


def house(publisher: str, name="") -> str:
    """Who makes it, or '' when that isn't known. A source that repeats the title as the publisher knows nothing."""
    first = next(iter(re.findall(r"[^\W_]+", (publisher or "").lower())), "")
    return "" if not first or first in NOBODY or (name and family(publisher)[:14] == family(name)[:14]) else HOUSES.get(first, first)


def kind_of(d: dict) -> str:
    """Novel or comic when that is certain, else ''. Google calls nearly everything from these publishers a comic."""
    if m := MARK.search(f"{d['title']} {d.get('subtitle') or ''}"):
        return "light_novel" if m[1].lower() in ("novel", "light novel") else "manga"
    return "light_novel" if NOVELS.search(d.get("publisher") or "") else ""


def _page(client, url: str) -> str:
    try:
        r = client.get(url, headers=UA, timeout=30)
    except httpx.HTTPError as e:
        raise SourceBusy(f"no answer from {httpx.URL(url).host}") from e
    if r.status_code in (403, 429) or r.status_code >= 500:
        raise SourceBusy(f"{httpx.URL(url).host} said {r.status_code}")
    return r.text if r.status_code == 200 else ""


_lists: dict[str, tuple[float, object]] = {}


def _kept(name: str, make):
    """A publisher's list of everything, asked for once in two days."""
    at, got = _lists.get(name, (0.0, None))
    if time.time() - at > 2 * 86400:
        got = make()
        _lists[name] = (time.time(), got)
    return got


def _day(text: str) -> str:
    for shape in ("%b %d, %Y", "%B %d, %Y"):
        try:
            return datetime.strptime(text.strip(), shape).date().isoformat()
        except ValueError:
            pass
    return ""


# Yen Press, with Yen On and Ize Press -------------------------------------------------------------------------------------------

YEN = "https://yenpress.com"
SLUG = re.compile(r"(\d{13})-(.+?)-vol-(\d{1,3})(?:-(.*))?$")


def _yen_titles(client) -> dict[str, str]:
    return _kept("yen", lambda: {t[:13]: t for t in re.findall(r"<loc>https://yenpress\.com/titles/(\d{13}-[^<\s]+)</loc>", _page(client, f"{YEN}/sitemap.xml"))})


def _yen_kind(rest: str | None) -> str:
    return next((k for k in ("manga", "comic", "novel") if (rest or "").endswith(k)), "")


def _yen_same(client, isbns: list[str]) -> tuple[dict[int, list[str]], list[int]] | None:
    """Every edition of each volume in the series these belong to, and which volumes these are. None when they aren't Yen's."""
    titles = _yen_titles(client)
    mine = [m for i in isbns if i in titles and (m := SLUG.match(titles[i]))]
    if not mine:
        return ({}, []) if any(i in titles for i in isbns) else None
    keys, out = {(m[2], _yen_kind(m[4])) for m in mine}, {}
    for t in titles.values():
        if (m := SLUG.match(t)) and (m[2], _yen_kind(m[4])) in keys:
            out.setdefault(int(m[3]), []).append(t)
    return out, [int(m[3]) for m in mine]


def yen(client, isbns: list[str], after: float, pause=0.4) -> list[dict] | None:
    """None when none of these are theirs."""
    same = _yen_same(client, isbns)
    if same is None:
        return None
    out = []
    for n, editions in sorted(same[0].items()):
        best = None
        for t in editions if n > after else ():
            text = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", _page(client, f"{YEN}/titles/{t}"))))
            time.sleep(pause)
            when = re.search(r"Release Date ([A-Z][a-z]{2,8} \d{1,2}, \d{4})", text)
            if when and ("Trim Size" in text or best is None):  # only a printed book has a size. The others are ebooks and audiobooks
                best = {"volume": n, "released": _day(when[1]), "title": "", "isbn": t[:13]}
            if "Trim Size" in text:
                break
        if best:
            out.append(best)
    return out


# Seven Seas, with Airship and the rest -------------------------------------------------------------------------------------------

SEAS = "https://sevenseasentertainment.com"
VOLUME = re.compile(r'<a class="series-volume" href="[^"]*">.*?<h3>(.*?)</h3>(.*?)</a>', re.S)


def seas_page(text: str) -> list[dict]:
    """The volumes on a series' page, in its order."""
    out = []
    for title, rest in VOLUME.findall(text):
        said = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", rest))
        when, isbn = re.search(r"Release Date ?: ?([A-Z][a-z]{2} \d{1,2}, \d{4})", said), re.search(r"ISBN: ?([\d-]{13,17})", said)
        out.append({"title": html.unescape(title), "released": _day(when[1]) if when else "", "isbn": isbn[1].replace("-", "") if isbn else ""})
    return out


def _seas_same(client, names: set[str], isbns: set[str], pause=0.4) -> list[dict] | None:
    """The page with one of these books on it. The name only says where to look."""
    slugs = _kept("seas", lambda: [s for n in ("", "2") for s in re.findall(r"/series/([^/<]+)/?</loc>", _page(client, f"{SEAS}/series-sitemap{n}.xml"))])
    spelled = {s: s.replace("-", " ") for s in slugs}
    for slug in sorted((s for s, t in spelled.items() if core(t) in names or any(family(t).startswith(n) for n in names)), key=len)[:6]:
        found = seas_page(_page(client, f"{SEAS}/series/{slug}/"))
        time.sleep(pause)
        if any(v["isbn"] in isbns for v in found):
            return found
    return None


def seven_seas(client, mine: list[dict], pause=0.4) -> list[dict] | None:
    """None when no page of theirs has a volume the person owns. They number by hand, some in Roman numerals, so the order counts."""
    owned = {i["isbn"]: i["volume"] for i in mine if i.get("isbn")}
    found = _seas_same(client, {core(n) for i in mine for n in (i["series"], split_volume(i["title"])[0]) if n}, set(owned), pause)
    if found is None:
        return None
    k = max(k for k, v in enumerate(found) if v["isbn"] in owned)
    return [{**v, "volume": int(owned[found[k]["isbn"]]) + j} for j, v in enumerate(found[k + 1:], 1) if v["released"]]


def place_of(client, title: str, publisher: str, isbn: str) -> tuple[str, int] | None:
    """The series and number of a book whose title names neither, as with many a first volume."""
    def named(want: str) -> str:
        words = title.split()  # as many words of its own title as spell the series' name
        return next((n for k in range(1, len(words) + 1) if family(n := " ".join(words[:k]).rstrip(" ,:-–")) == want), "")
    same = _yen_same(client, [isbn])
    if same is not None:
        if len(same[0]) < 2:
            return None
        name = named(family(SLUG.match(same[0][same[1][0]][0])[2].replace("-", " ")))
        return (name, same[1][0]) if name else None
    if house(publisher) in ("seven", "airship"):
        found = _seas_same(client, {core(title)}, {isbn})
        if found and len(found) > 1:
            return title, 1 + next(k for k, v in enumerate(found) if v["isbn"] == isbn)
    return None


# Kodansha --------------------------------------------------------------------------------------------------------------------------

KODANSHA = "https://kodansha.us"


def _kodansha_volume(client, slug: str, n: int) -> dict:
    """When a volume comes out in print, and every number it is sold under."""
    text = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", _page(client, f"{KODANSHA}/series/{slug}/volume-{n}/")))
    when = re.search(r"Print Release (\d\d)\.(\d\d)\.(\d{4})(?: ISBN (\d{13}))?", text)
    return {"volume": n, "released": f"{when[3]}-{when[1]}-{when[2]}" if when else "", "title": "", "isbn": (when[4] or "") if when else "",
            "all": set(re.findall(r"ISBN (\d{13})", text))}


def _kodansha_series(client, mine: list[dict], pause=0.4) -> tuple[str, list[int]] | None:
    """Where the series is on their site, and the volumes it has. None when the last volume here isn't one of theirs."""
    last = max((i for i in mine if i.get("isbn")), key=lambda i: i["volume"], default=None)
    if last is None:
        return None
    slugs = _kept("kodansha", lambda: re.findall(r"/series/([^/<]+)/</loc>", _page(client, f"{KODANSHA}/wp-sitemap-catalog-series-1.xml")))
    names = {core(n) for i in mine for n in (i["series"], split_volume(i["title"])[0]) if n}
    for slug in [s for s in slugs if core(s.replace("-", " ")) in names][:4]:
        there = sorted({int(n) for n in re.findall(rf"{re.escape(slug)}\\?/volume-(\d{{1,3}})\\?/", _page(client, f"{KODANSHA}/series/{slug}/"))})
        time.sleep(pause)
        if int(last["volume"]) not in there or last["isbn"] not in _kodansha_volume(client, slug, int(last["volume"]))["all"]:
            continue
        return slug, there
    return None


def kodansha(client, mine: list[dict], pause=0.4) -> list[dict] | None:
    """None when it isn't theirs. Only volumes in print count, since some are sold as files alone."""
    if not (found := _kodansha_series(client, mine, pause)):
        return None
    out = []
    for n in found[1]:
        if n > max(i["volume"] for i in mine):
            time.sleep(pause)
            v = _kodansha_volume(client, found[0], n)
            if v.pop("all") and v["released"]:
                out.append(v)
    return out


# Everybody else --------------------------------------------------------------------------------------------------------------------

def google(client, mine: list[dict], kinds: list[str], most=40, pause=0.4, after: int | None = None, sure=False, tries=2) -> list[dict]:
    """Looks one number at a time, and stops after two in a row that nobody lists. With `sure`, for a series whose publisher was asked and
    didn't name these: one that is said to be out has to have a maker, since shops keep volumes that were announced and never made."""
    last = max(mine, key=lambda i: i["volume"])
    said = [n for i in mine for n in (i["series"], split_volume(i["title"])[0]) if n]
    names, big = {core(n) for n in said}, any(BIG.search(f"{i['title']} {i['series']}") for i in mine)
    houses = {h for i in mine if (h := house(i["publisher"], i["series"]))}
    own_kind = {k for i in mine if (k := kind_of({**i, "publisher": ""}))} | ({"light_novel"} if any(re.search(r"\bnovels?\b", n, re.I) for n in said) else set())
    number = re.compile(rf"(?<!\d)0*{last['volume']:g}(?!\d)")

    def fits(g: dict, n: int) -> bool:
        maker, kind = house(g["publisher"], g["series"]), kind_of(g)
        return bool(g["volume"] == n and core(g["series"]) in names and bool(BIG.search(f"{g['title']} {g['subtitle']}")) == big
                    and g["released"] and g["isbn"] and not codes.edition(g["isbn"]) and g["language"] in ("", "en")
                    and not REPRINTS.search(f"{g['publisher']} {g['title']}") and (not houses or not maker or maker in houses)
                    # Where both exist only one of them says what it is, so a title that doesn't is like the one here only if that doesn't either.
                    and (kind in kinds if kind else g["kind"] in kinds or not own_kind) and g["kind"] != "art_book"
                    and (not sure or maker or g["released"] > date.today().isoformat()))
    out, misses, n = [], 0, int(last["volume"]) if after is None else after
    while misses < tries and len(out) < most:
        n += 1
        width = len(m[0]) if (m := number.search(last["title"])) else 1
        plain = re.sub(r"\s*\((?:volume )?\d+\)|\s*\([^()]*, #?\d+\)", "", last["title"], flags=re.I)  # 'Vol. 1 (Volume 1) (Lord of Mysteries, 1)'
        asks = [number.sub(f"{n:0{width}d}", plain, count=1)] if number.search(plain) else []
        hit = None
        for q in dict.fromkeys([*asks, f"{last['series']} Vol. {n}", f"{split_volume(last['title'])[0]} Vol. {n}"]):
            for g in lookup.google_feed(client, q):
                if fits(g, n) and (hit is None or g["released"] < hit["released"]):
                    hit = g
            time.sleep(pause)
            if hit:
                break
        misses = 0 if hit else misses + 1
        if hit:
            out.append({"volume": n, "released": hit["released"], "title": hit["title"], "isbn": hit["isbn"]})
    return out


def numbers(client, mine: list[dict], kinds: list[str], n: int) -> list[str]:
    """What one volume that isn't here is sold under, best first, to find its cover by."""
    out: list[str] = []
    try:
        if same := _yen_same(client, [i["isbn"] for i in mine if i.get("isbn")]):
            out += [t[:13] for t in same[0].get(n, [])]
        elif (found := _kodansha_series(client, mine)) and n in found[1]:
            out += filter(None, [_kodansha_volume(client, found[0], n)["isbn"]])
    except SourceBusy:
        pass
    return out or [v["isbn"] for v in google(client, mine, kinds, most=1, after=n - 1, tries=1)]


def later(client, mine: list[dict], kinds: list[str], pause=0.4) -> list[dict]:
    """Each of `mine` has title, series, volume, publisher and isbn."""
    top = max(i["volume"] for i in mine)
    isbns = [i["isbn"] for i in mine if i.get("isbn")]
    out = None
    try:
        # Asked whatever the publisher says, since shops get that wrong. Each only answers for a book it made.
        out = yen(client, isbns, top, pause)
        if out is None:
            out = seven_seas(client, mine, pause)
        if out is None:
            out = kodansha(client, mine, pause)
    except SourceBusy:
        pass  # Google knows most of it too
    asked, out = out is not None, out or []
    # Shops know of some volumes before the publisher's own site does.
    try:
        out += google(client, mine, kinds, pause=pause, after=max((v["volume"] for v in out), default=None), sure=asked)
    except SourceBusy:
        if not asked:
            raise
    # One nobody lists, before one that is out, is out as well.
    have = {v["volume"] for v in out}
    shown = max((v["volume"] for v in out if v["released"] <= date.today().isoformat()), default=0)
    out += [{"volume": n, "released": "", "title": "", "isbn": ""} for n in range(int(top) + 1, shown) if n not in have]
    return sorted(out, key=lambda v: v["volume"])
