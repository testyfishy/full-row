"""Turn a barcode or title into catalog details, using free sources in order."""
import hashlib
import html
import json
import re
import time
from datetime import date
from io import BytesIO
from urllib.parse import quote
from xml.etree import ElementTree

import httpx
from PIL import Image

from . import codes, keys
from .db import family, plain

UA = {"User-Agent": "PersonalLibrary/1.0 (+https://github.com/testyfishy/personal-library)"}
_igdb = {"token": "", "until": 0.0}


def forget_session() -> None:
    """After a key change, sign in to IGDB again."""
    _igdb.update(token="", until=0.0)


class SourceBusy(Exception):
    """A source refused because of its rate limit, so 'not found' would be wrong."""


VOLUME = re.compile(
    r"[\s,:(\-–]*(?:\b(?:vol(?:ume)?s?|v|book|part|tome)\b\.?|第)\s*#?(\d+(?:\.\d+)?)(?!\d|\s*[-–]\s*\d)\s*(?:巻)?\)?", re.I)
OMNIBUS = re.compile(r"\bomnibus\s+(\d+)\b", re.I)
TRAILING = re.compile(r"[\s,#]+(\d{1,3})$")
PLATFORMS = [  # longest names first so 'Switch 2' wins over 'Switch'
    ("Nintendo Switch 2", r"switch 2"), ("Nintendo Switch", r"switch"),
    ("Nintendo 3DS", r"3ds"), ("Nintendo DS", r"(?:nintendo ds|\bnds\b|\bds\b)"),
    ("Wii U", r"wii ?u"), ("Wii", r"\bwii\b"), ("GameCube", r"game ?cube"),
    ("Nintendo 64", r"(?:nintendo 64|\bn64\b)"), ("Super Nintendo", r"(?:super nintendo|\bsnes\b)"),
    ("Game Boy Advance", r"(?:game ?boy advance|\bgba\b)"), ("Game Boy Color", r"game ?boy color"),
    ("Game Boy", r"game ?boy"), ("NES", r"\bnes\b"),
    ("PlayStation 5", r"(?:play ?station ?5|\bps5\b)"), ("PlayStation 4", r"(?:play ?station ?4|\bps4\b)"),
    ("PlayStation 3", r"(?:play ?station ?3|\bps3\b)"), ("PlayStation 2", r"(?:play ?station ?2|\bps2\b)"),
    ("PS Vita", r"vita"), ("PSP", r"\bpsp\b"), ("PlayStation", r"(?:play ?station|\bpsx?1?\b)"),
    ("Xbox Series X", r"xbox series"), ("Xbox One", r"xbox one"), ("Xbox 360", r"xbox 360"), ("Xbox", r"xbox"),
    ("Dreamcast", r"dreamcast"), ("Sega Saturn", r"saturn"), ("Sega Genesis", r"genesis"), ("PC", r"\bpc\b"),
]


def split_volume(title: str, subtitle: str = "") -> tuple[str, float | None]:
    """'Demon Slayer' + 'Kimetsu no Yaiba, Vol. 1' -> ('Demon Slayer', 1)."""
    if m := OMNIBUS.search(title):  # "Initial D Omnibus 3 (Vol. 5-6)" is the third book
        return title[: m.start(1)].strip(), float(m.group(1))
    for i, text in enumerate((title, subtitle)):
        m = VOLUME.search(text or "")
        if m:
            series = title[: m.start()] if i == 0 else title
            return series.strip(" ,:-–(") or title, float(m.group(1))
    if re.fullmatch(r"\d{1,3}", subtitle or ""):
        return title, float(subtitle)
    m = TRAILING.search(re.sub(r"\s*\((?:light novel|novel|manga|comic)\)$", "", title, flags=re.I))
    if m:
        return title[: m.start()].strip(" ,:-–"), float(m.group(1))
    return title, None


def guess_platform(text: str) -> str:
    for name, pattern in PLATFORMS:
        if re.search(pattern, text, re.I):
            return name
    return ""


ART = re.compile(r"\bart ?books?\b|\bartworks?\b|(?<!with )\billustrations\b(?! by)|\billustration (?:book|collection|works)\b|\bvisual (?:book|works)\b|"
                 r"\b(?:official|concept|character|design|complete) art\b|\bdesign works\b|\bart (?:&|and) (?:artifacts|design)\b|画集|設定資料|原画集", re.I)


def book_kind(title: str, cats: str = "", publisher: str = "", hint: str = "") -> str:
    """Manga and light novels share publishers, so category words decide, then the hint."""
    t = f"{title} {cats}".lower()
    if ART.search(title) or re.search(r"\bthe art of\b", t) and re.search(r"game|comic|manga|anime|design|film|animation", t):
        return "art_book"
    if re.search(r"light novel|ライトノベル", t):
        return "light_novel"
    if re.search(r"manga|comic|graphic novel|コミック|漫画|マンガ", t):
        return "manga"
    if hint in ("manga", "light_novel", "art_book", "book"):
        return hint
    if re.search(r"\bj-novel|yen on|airship", publisher.lower()):
        return "light_novel"
    return "book"


def _clean(s) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^<>]{0,500}>", " ", str(s or "")[:6000]))).strip()


def _get(client: httpx.Client, url: str, xml=False, **kw):
    for attempt in (1, 2):
        try:
            r = client.get(url, **kw)
            break
        except httpx.HTTPError as e:
            if attempt == 2:
                raise SourceBusy(f"no answer from {httpx.URL(url).host}") from e
    if r.status_code in (403, 429) or r.status_code >= 500:
        raise SourceBusy(f"{httpx.URL(url).host} said {r.status_code}")
    if r.status_code != 200:
        return None
    try:
        return ElementTree.fromstring(r.content) if xml else r.json()
    except (ValueError, ElementTree.ParseError):
        return None


def _book(title, subtitle="", creators="", publisher="", released="", pages=None, description="",
          cover_url="", language="", cats="", source="", hint=""):
    publisher = "" if (publisher or "").strip().lower() in ("unknown", "n/a") else publisher
    title, subtitle = re.sub(r"\s*\(\d+x\d+[^()]*\)", "", _clean(title))[:300], _clean(subtitle)[:300]  # '(6x9 Trade Paperback)' is its size
    series, vol = split_volume(title, subtitle)
    kind = book_kind(f"{title} {subtitle}", cats, publisher, hint)
    return dict(kind=kind, title=title, subtitle=subtitle, series=series if vol is not None else "",
                volume=vol, creators=_clean(creators), publisher=_clean(publisher), released=_clean(released),
                pages=pages, description=_clean(description), cover_url=cover_url, language=language,
                platform="", source=source)


DC, ATOM = "{http://purl.org/dc/terms}", "{http://www.w3.org/2005/Atom}"


def google_feed(client, q: str, hint="") -> list[dict]:
    """Google Books' older feed. It says less than the newer service, but takes no key."""
    feed = _get(client, "https://www.google.com/books/feeds/volumes", xml=True, params={"q": q, "max-results": 10})
    out = []
    for e in feed.iter(f"{ATOM}entry") if feed is not None else ():
        said = lambda name: [t.text or "" for t in e.findall(DC + name)]
        titles, isbns = said("title"), [t[5:] for t in said("identifier") if t.startswith("ISBN:")]
        if not titles or not isbns:
            continue
        pages = next((int(m.group(1)) for t in said("format") if (m := re.fullmatch(r"(\d+) pages", t))), 0)
        out.append(_book(titles[0], ": ".join(titles[1:]), ", ".join(said("creator")), "".join(said("publisher")[:1]), "".join(said("date")[:1]), pages or None,
                         "".join(said("description")[:1]), "", "".join(said("language")[:1]), " ".join(said("subject")), "Google Books", hint)
                   | {"isbn": next((c for t in isbns if (c := codes.normalize(t))), "")})
    return out


def google(client, q: str, hint="") -> list[dict]:
    """With a key the full service first, and the feed when that has nothing or is out of answers for the day."""
    try:
        found = google_books(client, q, hint)
    except SourceBusy:
        found = []
    return found or google_feed(client, q, hint)


def library_of_congress(client, isbn: str, hint="") -> dict | None:
    """Slow to get to small publishers, but it has the special editions of the big ones."""
    got = _get(client, "http://lx2.loc.gov:210/lcdb", xml=True, params={"version": "1.1", "operation": "searchRetrieve", "query": f"bath.isbn={isbn}",
                                                                       "maximumRecords": 1, "recordSchema": "mods"})
    m = "{http://www.loc.gov/mods/v3}"
    book = got.find(f".//{m}mods") if got is not None else None
    if book is None:
        return None
    text = lambda path: _clean(book.findtext("/".join(m + p for p in path.split("/"))))
    title = f"{text('titleInfo/nonSort')} {text('titleInfo/title')}".strip()
    number, edition = text("titleInfo/partNumber"), text("originInfo/edition").rstrip(".")
    if not title:
        return None
    if number:
        title += f" {number.rstrip('.,')}"
    if re.search(r"deluxe|collector|special|anniversary|limited|illustrated", edition, re.I):
        title += f" ({edition})"
    who = ", ".join(" ".join(reversed(n.split(", ", 1))) for p in book.findall(f"{m}name") if (n := (p.findtext(f"{m}namePart") or "").strip(" ,")))
    pages = re.search(r"(\d+) pages", text("physicalDescription/extent"))
    publisher = next((_clean(p.text).rstrip(" ,") for p in book.findall(f"{m}originInfo/{m}agent/{m}namePart") if p.text), "")
    return _book(title, text("titleInfo/subTitle"), who, publisher, text("originInfo/dateIssued").rstrip("."), int(pages.group(1)) if pages else None,
                 text("abstract"), "", "", " ".join(g.text or "" for g in book.findall(f"{m}genre")), "Library of Congress", hint)


def shop_book(client, isbn: str, hint="") -> dict | None:
    """What a shop calls it: 'The Martian (Deluxe Edition) - by Andy Weir (Hardcover)'. Asked last, since it answers 100 times a day."""
    found = upcitemdb(client, isbn)
    if not found:
        return None
    m = re.fullmatch(r"(.+?)(?:,| -)? by +(.+?)(?: +\((?:hardcover|paperback|hardback|board book)[^()]*\))?", found["title"], re.I)
    title, who = m.groups() if m else (found["title"], "")
    return _book(title, "", who, found["publisher"], cats="", source="UPCitemdb", hint=hint)


HOUSES = {"yen": "yen", "ize": "yen", "orbit": "yen", "jy": "yen", "kodansha": "kodansha", "vertical": "kodansha", "del": "kodansha", "national": "kodansha",
          "penguin": "kodansha", "random": "kodansha", "viz": "viz", "simon": "viz", "square": "square", "seven": "seven", "tokyopop": "tokyopop"}


def house(publisher: str) -> str:
    """Imprints and their parents go by one name, since sources mix them up."""
    first = re.split(r"\W+", (publisher or "").strip().lower())[0]
    return HOUSES.get(first, first)


def form(d: dict) -> str:
    """Novel or comic. The title says so when both exist, whatever shelf a shop puts it on."""
    m = re.search(r"\((?:the )?(light novel|novel|manga|comic|manhwa|graphic novel)\)", f"{d['title']} {d['subtitle']}", re.I)
    return d["kind"] if not m else "light_novel" if m[1].lower().endswith("novel") and m[1].lower() != "graphic novel" else "manga"


def later_volumes(client, mine: list[dict], kinds: list[str], most=40, pause=0.4) -> list[dict]:
    """Volumes published or announced after the last one here, in the same language and form and from the same publisher.
    Looks one number at a time, and stops after two in a row that nobody lists."""
    last = max(mine, key=lambda i: i["volume"])
    names = {family(n) for i in mine for n in (i["series"], split_volume(i["title"])[0]) if n}
    houses = {house(i["publisher"]) for i in mine if i["publisher"]}
    number = re.compile(rf"(?<!\d)0*{last['volume']:g}(?!\d)")
    out, misses, n = [], 0, int(last["volume"])
    while misses < 2 and len(out) < most:
        n += 1
        width = len(m[0]) if (m := number.search(last["title"])) else 1
        asks = [number.sub(f"{n:0{width}d}", last["title"], count=1)] if m else []
        hit = None
        for q in dict.fromkeys([*asks, f"{last['series']} Vol. {n}"]):
            for g in google_feed(client, q):
                if (g["volume"] == n and family(g["series"]) in names and g["released"] and g["isbn"] and not codes.edition(g["isbn"]) and g["language"] in ("", "en")
                        and form(g) in kinds and (not houses or not g["publisher"] or house(g["publisher"]) in houses)):
                    if hit is None or g["released"] < hit["released"]:
                        hit = g
            time.sleep(pause)
            if hit:
                break
        misses = 0 if hit else misses + 1
        if hit:
            out.append({"volume": n, "released": hit["released"], "title": hit["title"], "isbn": hit["isbn"]})
    # One nobody lists, before one that is out, is out as well.
    top = max((v["volume"] for v in out if v["released"] <= date.today().isoformat()), default=0)
    out += [{"volume": n, "released": "", "title": "", "isbn": ""} for n in range(int(last["volume"]) + 1, top) if all(v["volume"] != n for v in out)]
    return sorted(out, key=lambda v: v["volume"])


def google_books(client, q: str, hint="") -> list[dict]:
    if not keys.get("GOOGLE_BOOKS_KEY"):
        return []  # without a key Google refuses nearly every request
    params = {"q": q, "maxResults": 10, "key": keys.get("GOOGLE_BOOKS_KEY")}
    data = _get(client, "https://www.googleapis.com/books/v1/volumes", params=params) or {}
    out = []
    for it in data.get("items", []):
        v = it.get("volumeInfo", {})
        if not v.get("title"):
            continue
        cover = v.get("imageLinks", {}).get("thumbnail", "").replace("http://", "https://").replace("&edge=curl", "")
        item = _book(v["title"], v.get("subtitle", ""), ", ".join(v.get("authors", [])), v.get("publisher", ""),
                     v.get("publishedDate", ""), v.get("pageCount") or None, v.get("description", ""), cover,
                     v.get("language", ""), " ".join(v.get("categories", [])), "Google Books", hint)
        item["isbn"] = next((x["identifier"] for x in v.get("industryIdentifiers", []) if x["type"] == "ISBN_13"), "")
        out.append(item)
    return out


def open_library(client, isbn: str, hint="") -> dict | None:
    data = _get(client, "https://openlibrary.org/api/books",
                params={"bibkeys": f"ISBN:{isbn}", "format": "json", "jscmd": "data"}) or {}
    v = data.get(f"ISBN:{isbn}")
    if not v or not v.get("title"):
        return None
    return _book(v["title"], v.get("subtitle", ""), ", ".join(a["name"] for a in v.get("authors", [])),
                 ", ".join(p["name"] for p in v.get("publishers", [])[:1]), v.get("publish_date", ""),
                 v.get("number_of_pages"), "", (v.get("cover") or {}).get("large", ""), "",
                 " ".join(s["name"] for s in v.get("subjects", [])), "Open Library", hint)


def openbd(client, isbn: str, hint="") -> dict | None:
    data = _get(client, "https://api.openbd.jp/v1/get", params={"isbn": isbn}) or [None]
    if not data[0]:
        return None
    s = data[0]["summary"]
    codes_ = data[0].get("onix", {}).get("DescriptiveDetail", {}).get("Subject", [])
    ccode = next((str(c.get("SubjectCode", "")) for c in codes_ if c.get("SubjectSchemeIdentifier") == "78"), "")
    cats = ("コミック" if ccode.endswith("79") else "") + " " + s.get("series", "")
    return _book(s["title"] + (f" {s['volume']}" if s.get("volume") else ""), "", s.get("author", ""),
                 s.get("publisher", ""), s.get("pubdate", ""), None, "", s.get("cover", ""), "ja", cats, "openBD", hint)


_no_cover: dict[str, bytes] = {}
COVERS = ("https://images.penguinrandomhouse.com/cover/700jpg/{}", "https://books.google.com/books/content?vid=ISBN{}&printsec=frontcover&img=1&zoom=1")
GOOGLE_BLANK = {"d7c21c65", "e89e0e36"}  # its two "image not available" pictures


def _is_page(data: bytes) -> bool:
    """Google sometimes shows a page of text for a cover. A cover is never almost all white."""
    try:
        dots = Image.open(BytesIO(data), formats=("JPEG", "PNG")).convert("L").resize((32, 48)).tobytes()
    except Exception:
        return True
    return sum(d > 225 for d in dots) > 0.8 * len(dots)


def _picture(client, url: str, missing=()) -> bytes:
    try:
        r = client.get(url)
    except httpx.HTTPError as e:
        raise SourceBusy("no answer from a cover source") from e
    if r.status_code not in missing and (r.status_code in (403, 429) or r.status_code >= 500):
        raise SourceBusy(f"{r.url.host} said {r.status_code}")
    return r.content if r.status_code == 200 and len(r.content) < 8_000_000 else b""


# Publishers with a picture of every book under its number, and how those numbers start.
OWN = (("https://dw9to29mmj727.cloudfront.net/products/{}.jpg", ("9781421", "9781569", "9781591", "9781974", "9781747"), codes.isbn13_to_10),  # VIZ
       ("https://www.hachettebookgroup.com/wp-content/uploads/2017/06/{}.jpg", ("9780316", "9780759", "9781975"), str))  # Yen Press


def publisher_covers(client, isbn: str):
    """The addresses of a book's cover as its own publisher or distributor shows it."""
    url = COVERS[0]
    blank = _no_cover.get("publisher") or _no_cover.setdefault("publisher", _picture(client, url.format("9789999999991")))
    got = _picture(client, url.format(isbn))
    if len(got) > 2000 and got != blank:  # it answers with a stand-in when it has none
        yield url.format(isbn)
    for url, starts, number in OWN:
        try:
            if isbn.startswith(starts) and len(_picture(client, url.format(number(isbn)), missing=(403,))) > 2000:  # VIZ says 403 when it has none
                yield url.format(number(isbn))
        except SourceBusy:
            pass  # one more to try is a bonus, not a reason to wait


def isbn_covers(client, isbn: str):
    """The addresses of a book's covers, best first, from sources that need no key."""
    yield from publisher_covers(client, isbn)
    yield from google_cover(client, isbn)


def open_library_cover(isbn: str) -> str:
    """Often a scan of a library's own copy, so the last place to look."""
    return f"https://covers.openlibrary.org/b/isbn/{isbn}-L.jpg?default=false"


def google_cover(client, isbn: str):
    """Google's picture. It is small for many books, and now and then shows a page from inside."""
    google = COVERS[1]
    got = _picture(client, google.format(isbn))
    if len(got) > 2000 and hashlib.md5(got).hexdigest()[:8] not in GOOGLE_BLANK and not _is_page(got):
        # The original, where Google has it. Where it hasn't, it sends a large card saying so, which must not pass for a cover.
        large = google.format(isbn).replace("zoom=1", "zoom=0")
        yield large if _same_but_larger(_picture(client, large), got) else google.format(isbn)


def isbn_cover(client, isbn: str) -> str:
    return next(isbn_covers(client, isbn), "")


def fingerprint(img: Image.Image) -> int:
    """64 bits that hardly change with size, so the same picture can be recognised."""
    grey = list(img.convert("L").resize((8, 8), Image.Resampling.BOX).tobytes())
    return sum((v > sum(grey) / 64) << n for n, v in enumerate(grey))


def _same_but_larger(large: bytes, small: bytes) -> bool:
    try:
        a, b = (Image.open(BytesIO(d), formats=("JPEG", "PNG", "WEBP", "GIF")) for d in (large, small))
        if a.width * a.height > 16_000_000 or a.width <= b.width or abs(a.height / a.width - b.height / b.width) > .08:
            return False
        a.draft("RGB", (480, 720))
        return (fingerprint(a) ^ fingerprint(b)).bit_count() <= 8
    except Exception:
        return False


RETAIL_NOISE = re.compile(
    r"\s*[-–|(\[]?\s*(?:pre-?owned|used|brand new|new|sealed|standard edition|refurbished|"
    r"video game|physical|disc|cartridge|us version|north america)\b[^-–|]*$", re.I)


def tidy_retail_title(title: str, platform: str) -> str:
    t = _clean(title)[:300]
    for name, pattern in PLATFORMS:
        if name == platform:
            maker = r"(?:for |on )?(?:sony |microsoft |nintendo )?"
            t = re.sub(rf"\s*[-–|,:(\[]*\s*{maker}{pattern}\s*[)\]]*", " ", t, flags=re.I)
    prev = None
    while prev != t:
        prev, t = t, RETAIL_NOISE.sub("", t).strip(" -–|,:")
    return t or _clean(title)


def upcitemdb(client, code: str, hint="") -> dict | None:
    upc = code[1:] if code.startswith("0") else code
    data = _get(client, "https://api.upcitemdb.com/prod/trial/lookup", params={"upc": upc}) or {}
    if not data.get("items"):
        return None
    v = data["items"][0]
    if not v.get("title"):
        return None
    text = f"{v.get('title', '')} {v.get('category', '')}"
    platform = guess_platform(v.get("title", ""))
    # Shops file games under 'Video Game Consoles', so only words in the title mark hardware.
    t = v.get("title", "").lower()
    if hint in ("game", "console", "accessory"):
        kind = hint
    elif re.search(r"\b(controller|joy-?con|charger|headset|memory card|adapter|dock)\b", t):
        kind = "accessory"
    elif re.search(r"\b(console|system|handheld)\b", t) and not re.search(r"\bgame for\b", t):
        kind = "console"
    elif platform or re.search(r"video game", text, re.I):
        kind = "game"
    else:
        kind = "book" if "book" in text.lower() else "accessory"
    title = tidy_retail_title(v["title"], platform) if kind == "game" else _clean(v["title"])[:300]
    return dict(kind=kind, title=title, subtitle="", series="", volume=None, creators="",
                publisher=v.get("brand") or v.get("publisher") or "", released="", pages=None,
                description=_clean(v.get("description")), cover_url=(v.get("images") or [""])[0], language="",
                platform=platform, source="UPCitemdb")


def igdb_search(client, title: str, platform="", exact=False) -> list[dict]:
    """Games by name, likeliest first. A search for a popular game can come back full of its extras; `exact` finds the game itself."""
    cid, secret = keys.get("IGDB_CLIENT_ID"), keys.get("IGDB_CLIENT_SECRET")
    if not (cid and secret):
        return []
    try:
        if _igdb["until"] < time.time():
            r = client.post("https://id.twitch.tv/oauth2/token",
                            data={"client_id": cid, "client_secret": secret, "grant_type": "client_credentials"})
            r.raise_for_status()
            _igdb.update(token=r.json()["access_token"], until=time.time() + r.json()["expires_in"] - 300)
        q = title.replace("\\", "").replace('"', "")
        r = client.post("https://api.igdb.com/v4/games",
                        headers={"Client-ID": cid, "Authorization": f"Bearer {_igdb['token']}"},
                        content=(f'where name ~ "{q}"; ' if exact else f'search "{q}"; ') + 'limit 10; fields name,summary,first_release_date,cover.image_id,'
                                "platforms.name,involved_companies.company.name,involved_companies.publisher,"
                                "involved_companies.developer;")
        r.raise_for_status()
    except httpx.HTTPError as e:
        raise SourceBusy("IGDB did not answer") from e
    out = []
    for g in r.json():
        names = [p["name"] for p in g.get("platforms", [])]
        comp = g.get("involved_companies", [])
        out.append(dict(
            kind="game", title=g["name"], subtitle="", series="", volume=None,
            creators=", ".join(c["company"]["name"] for c in comp if c.get("developer")),
            publisher=next((c["company"]["name"] for c in comp if c.get("publisher")), ""),
            released=time.strftime("%Y-%m-%d", time.gmtime(g["first_release_date"])) if g.get("first_release_date") else "",
            pages=None, description=g.get("summary", ""), language="",
            cover_url=f"https://images.igdb.com/igdb/image/upload/t_cover_big_2x/{g['cover']['image_id']}.jpg" if g.get("cover") else "",
            platform=platform or (names[0] if len(names) == 1 else ""), platforms=names, source="IGDB"))
    return out


def _magic(c: dict, finish="") -> dict:
    face = c if c.get("image_uris") else (c.get("card_faces") or [{}])[0]
    text = "\n".join(filter(None, [c.get("type_line"), c.get("oracle_text") or "\n".join(
        f.get("oracle_text", "") for f in c.get("card_faces", []))]))
    return dict(kind="mtg", title=c["name"], subtitle="", series=c["set_name"], volume=None, creators=c.get("artist", ""),
                publisher="", platform="", language=c.get("lang", ""), released=c.get("released_at", ""), pages=None,
                description=text, cover_url=face.get("image_uris", {}).get("normal", ""), tags=c.get("rarity", ""),
                number=f"{c['set'].upper()} {c['collector_number']}", finish=finish, source="Scryfall",
                code=f"mtg:{c['set']}:{c['collector_number']}".lower())


def _pokemon(c: dict, set_name: str, total=0, finish="") -> dict:
    return dict(kind="pokemon", title=c["name"], subtitle="", series=set_name, volume=None, creators=c.get("illustrator", ""),
                publisher="", platform="", language="en", released="", pages=None, description=c.get("description", ""),
                cover_url=f"{c['image']}/high.webp" if c.get("image") else "", tags=c.get("rarity", ""),
                number=f"{c['localId']}/{total}" if total else c["localId"], finish=finish, source="TCGdex",
                code=codes.normalize(f"pkm:{c['id'].rsplit('-', 1)[0]}:{c['localId']}"))


def card(client, code: str) -> dict | None:
    game, set_id, number, finish = codes.split_card(code)
    if game == "mtg":
        c = _get(client, f"https://api.scryfall.com/cards/{quote(set_id)}/{quote(number)}")
        return _magic(c, finish) if c else None
    for local_id in dict.fromkeys((number.upper(), number.upper().zfill(3), number.upper().zfill(2))):  # sets differ: 6, 06 or 006
        if c := _get(client, f"https://api.tcgdex.net/v2/en/sets/{quote(set_id)}/{quote(local_id)}"):
            return _pokemon(c, c["set"]["name"], c["set"]["cardCount"]["official"], finish)
    return None


def cards(client, wanted: list[str]) -> dict[str, dict]:
    """Many cards at once. Scryfall takes 75 in one question; TCGdex answers one at a time."""
    found = {}
    magic = [c for c in wanted if c.startswith("mtg:")]
    for n in range(0, len(magic), 75):
        ask = {tuple(codes.split_card(c)[1:3]): None for c in magic[n:n + 75]}
        r = client.post("https://api.scryfall.com/cards/collection",
                        json={"identifiers": [{"set": s, "collector_number": num} for s, num in ask]})
        if r.status_code != 200:
            raise SourceBusy(f"api.scryfall.com said {r.status_code}")
        got = {codes.normalize(f"mtg:{c['set']}:{c['collector_number']}"): c for c in r.json()["data"]}
        for c in magic[n:n + 75]:
            game, set_id, number, finish = codes.split_card(c)
            if hit := got.get(f"{game}:{set_id}:{number}"):
                found[c] = _magic(hit, finish)
        time.sleep(0.5)
    for c in wanted:
        if c.startswith("pkm:") and (hit := card(client, c)):
            found[c] = hit
            time.sleep(0.1)
    return found


def card_sets(con, game: str) -> list[dict]:
    """Every set, newest first, fetched at most once a week."""
    from .db import now
    row = con.execute("SELECT body FROM lookup_cache WHERE code=? AND at>datetime('now','-7 days')", (f"sets:{game}",)).fetchone()
    if row:
        return json.loads(row["body"])
    with httpx.Client(timeout=20, headers=UA, follow_redirects=True) as client:
        if game == "mtg":
            data = (_get(client, "https://api.scryfall.com/sets") or {}).get("data", [])
            sets = [dict(id=s["code"], name=s["name"], hint=f"{s['code'].upper()}, {s.get('released_at', '')[:4]}")
                    for s in data if not s.get("digital")]
        else:
            data = _get(client, "https://api.tcgdex.net/v2/en/sets") or []
            sets = [dict(id=s["id"], name=s["name"], hint=f"{s['cardCount']['official']} cards") for s in reversed(data) if s["id"].islower()]  # capitals mark the phone game, which has no real cards
    if sets:
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (f"sets:{game}", json.dumps(sets), now()))
    return sets


def cards_by_name(con, q: str, kind: str) -> list[dict]:
    with httpx.Client(timeout=12, headers=UA, follow_redirects=True) as client:
        if kind == "mtg":
            data = _get(client, "https://api.scryfall.com/cards/search", params={"q": q, "unique": "prints", "order": "released"}) or {}
            return [_magic(c) for c in data.get("data", [])[:40]]
        found = _get(client, "https://api.tcgdex.net/v2/en/cards", params={"name": q, "pagination:itemsPerPage": 40}) or []
    names = {s["id"]: s["name"] for s in card_sets(con, "pkm")}
    return [_pokemon(c, names.get(c["id"].rsplit("-", 1)[0], "")) for c in found if c["id"].rsplit("-", 1)[0].islower()]


def _words(d: dict) -> set[str]:
    return set(re.findall(r"\w{3,}", f"{d.get('title', '')} {d.get('subtitle', '')} {d.get('series', '')}".casefold())) - {"vol", "volume", "the", "and", "edition", "manga", "novel", "light"}


def disagree(a: dict, b: dict) -> bool:
    """Two descriptions that can't be the same book: another volume, or not a word in common.
    Titles in different scripts can't be compared, so they count as agreeing."""
    if a.get("volume") is not None and b.get("volume") is not None and float(a["volume"]) != float(b["volume"]):
        return True
    x, y = _words(a), _words(b)
    if not x or not y or all(map(str.isascii, x)) != all(map(str.isascii, y)):
        return False
    return not x & y and not (plain(a["title"]) in plain(b["title"]) or plain(b["title"]) in plain(a["title"]))


def by_code(con, code: str, hint="") -> tuple[dict | None, bool]:
    """(details or None, was_busy). Complete answers are cached so a barcode is only looked up once."""
    row = con.execute("SELECT body FROM lookup_cache WHERE code=?", (code,)).fetchone()
    if row and (known := json.loads(row["body"])):
        return known, False
    found, busy = None, False
    with httpx.Client(timeout=12, headers=UA, follow_redirects=True) as client:
        if codes.is_card(code):
            steps = [lambda: card(client, code)]
        elif codes.is_isbn(code):
            # Google also returns near misses, so the number has to be on the book. The last two are only asked when nobody knows it.
            steps = [lambda: next((b for b in google(client, f"isbn:{code}", hint) if b["isbn"] == code), None), lambda: open_library(client, code, hint),
                     lambda: found or library_of_congress(client, code, hint), lambda: found or shop_book(client, code, hint)]
            if code.startswith("9784"):
                steps.insert(0, lambda: openbd(client, code, hint))
        else:
            steps = [lambda: upcitemdb(client, code, hint)]
        for step in steps:
            try:
                got = step()
            except SourceBusy:
                busy = True
                continue
            if not got or got is found:
                continue
            if not found:
                found = got
            elif disagree(found, got):  # mixing the two would make a third book out of them
                found["doubt"] = f"{got['source']} says this is “{got['title']}”"
            else:  # a later source fills blanks the first one left, and knows the volume when the first left it out
                if found.get("volume") is None and got.get("volume") is not None:
                    found |= {k: got[k] for k in ("title", "subtitle", "series", "volume")}
                for k, v in got.items():
                    if v and not found.get(k):
                        found[k] = v
                if found["kind"] == "book" and got["kind"] != "book":
                    found["kind"] = got["kind"]
            if not codes.is_isbn(code) and found.get("cover_url") and found.get("description") and found["kind"] != "book":
                break  # books always get a second opinion
        if found and codes.is_isbn(code) and not found.get("cover_url"):
            try:
                found["cover_url"] = isbn_cover(client, code)
            except SourceBusy:
                pass
        if found and found["kind"] == "game":
            try:
                match = next(iter(igdb_search(client, found["title"], found["platform"])), None)
                if match and match["title"].lower()[:8] == found["title"].lower()[:8]:
                    found = {**found, **{k: v for k, v in match.items() if v and k != "platforms"}}
            except SourceBusy:
                pass
    if not busy:  # a firm 'no match' is noted too, so the catch-up loop skips it
        from .db import now
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (code, json.dumps(found), now()))
    return found, busy


def by_title(con, q: str, kind="") -> list[dict]:
    if kind in ("mtg", "pokemon"):
        return cards_by_name(con, q, kind)
    with httpx.Client(timeout=12, headers=UA, follow_redirects=True) as client:
        if kind in ("console", "accessory"):
            return []  # no free database lists hardware
        if kind == "game":
            if not keys.get("IGDB_CLIENT_ID"):
                raise SourceBusy("Game search needs an IGDB key. Add one in Settings, or add this as typed.")
            return igdb_search(client, q)
        try:
            found = google(client, q, kind)
        except SourceBusy:
            found = []
        if found:
            return found
        data = _get(client, "https://openlibrary.org/search.json",
                    params={"title": q, "limit": 10, "fields": "title,subtitle,author_name,publisher,first_publish_year,isbn,cover_i"}) or {}
        return [dict(_book(d["title"], d.get("subtitle", ""), ", ".join(d.get("author_name", [])),
                           (d.get("publisher") or [""])[0], str(d.get("first_publish_year", "")),
                           cover_url=f"https://covers.openlibrary.org/b/id/{d['cover_i']}-L.jpg" if d.get("cover_i") else "",
                           source="Open Library", hint=kind),
                     isbn=next((i for i in d.get("isbn", []) if len(i) == 13), ""))
                for d in data.get("docs", [])]
