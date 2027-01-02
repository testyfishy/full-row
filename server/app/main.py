import csv
import hashlib
import base64
import json
import logging
import ipaddress
import os
import re
import socket
import subprocess
import threading
import time
import unicodedata
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager
from datetime import date, datetime, timezone
from io import BytesIO
from itertools import repeat
from pathlib import Path
from typing import Literal

import httpx
from fastapi import BackgroundTasks, FastAPI, HTTPException, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse
from PIL import Image, ImageOps
from pydantic import BaseModel, Field

from . import boxes, backup, cards, codes, covers, db, decks, games, gear, keys, launchbox, lists, lookup, problems, sheet, signin, soon, steam, volumes
from .gate import Gate

TOKEN = os.environ.get("API_TOKEN", "")
log = logging.getLogger("uvicorn.error")
WEB = Path(__file__).parent / "web"


@asynccontextmanager
async def lifespan(_: FastAPI):
    if len(TOKEN) < 16:
        raise RuntimeError("Set API_TOKEN in .env to a random value of at least 16 characters")
    db.init()
    signin.init()
    problems.start()
    backup.start()
    threading.Thread(target=catch_up_loop, daemon=True, name="catch-up").start()
    yield


app = FastAPI(title="Full Row", lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
app.add_middleware(GZipMiddleware, minimum_size=1000)
app.add_middleware(Gate)  # nothing under /api answers a device that isn't signed in, except to let it sign in


@app.exception_handler(RequestValidationError)
async def explain(_, error: RequestValidationError):
    """One readable sentence, which the app and the web page can show as it is."""
    first = error.errors()[0]
    return JSONResponse({"detail": f"{'.'.join(str(p) for p in first['loc'][1:]) or 'request'}: {first['msg']}"}, 422)


@app.exception_handler(signin.No)
async def refuse(_, error: signin.No):
    return JSONResponse({"detail": str(error)}, error.status)


class SignIn(BaseModel):
    username: str = Field(max_length=100)
    password: str = Field(max_length=200)
    device: str = Field("", max_length=60)


class SetUp(SignIn):
    key: str = Field("", max_length=200)


class NewPassword(BaseModel):
    current: str = Field(max_length=200)
    new: str = Field(max_length=200)


class ItemIn(BaseModel):
    library_id: str | None = None
    title: str | None = Field(None, min_length=1)
    subtitle: str | None = None
    series: str | None = None
    volume: float | None = Field(None, allow_inf_nan=False)
    creators: str | None = None
    publisher: str | None = None
    platform: str | None = None
    language: str | None = None
    released: str | None = None
    pages: int | None = None
    description: str | None = None
    status: str | None = None
    rating: int | None = Field(None, ge=1, le=5)
    started_on: date | None = None
    finished_on: date | None = None
    notes: str | None = None
    tags: str | None = None
    needs_review: bool | None = None
    duplicate: str | None = None
    number: str | None = None
    finish: str | None = None
    labels: str | None = Field(None, max_length=600)
    cover_url: str | None = None
    code: str | None = None
    isbn: str | None = None  # of the book it was matched with, which may differ from the barcode on it
    acquired_on: date | None = None


class CopyIn(BaseModel):
    media: str | None = None  # physical, a key card, or digital
    collector: bool | None = None
    acquired_on: date | None = None
    completeness: str | None = None
    region: str | None = None
    location: str | None = None
    note: str | None = None


class ScanIn(BaseModel):
    code: str
    library: str = ""
    on: date | None = None
    add: bool = True
    ask: bool = False  # come back with a question instead of adding something doubtful
    english: bool = True  # an edition in another language counts as doubtful


class EventIn(BaseModel):
    id: str = Field(min_length=8, max_length=64)
    at: datetime
    kind: str = Field(max_length=20)
    about: str = Field(max_length=2000)
    detail: dict = {}


class LogIn(BaseModel):
    version: str = ""
    events: list[EventIn] = Field(max_length=500)


class CardIn(BaseModel):
    code: str
    count: int = Field(1, ge=1, le=500)
    condition: str = ""


class CardsIn(BaseModel):
    id: str = Field(min_length=8, max_length=64)  # made up by the phone, so sending the same batch twice adds it once
    library: str = ""
    on: date | None = None
    cards: list[CardIn] = Field(max_length=5000)


class ListIn(BaseModel):
    game: str
    text: str = Field(max_length=5_000_000)


class LibraryIn(BaseModel):
    name: str | None = Field(None, min_length=1, max_length=60)
    format: str | None = None
    icon: str | None = None
    view: str | None = None
    sorts: list[str] | None = None


class MoveIn(BaseModel):
    ids: list[str]
    library_id: str


ITEM_FIELDS = set(ItemIn.model_fields) - {"code", "isbn", "acquired_on"}  # these belong to the barcode and the copy
TEXTS = {k for k, f in ItemIn.model_fields.items() if f.annotation == str | None} - {"code"}
TRUSTED = "UPCitemdb"  # shop pictures come from many hosts, so accept any from this source


def tagged(text: str | None) -> list[str]:
    return list(dict.fromkeys(t for p in (text or "").split(",") if (t := " ".join(p.split()))))


def check(body) -> dict:
    data = body.model_dump(exclude_unset=True, mode="json")
    for key, allowed in (("format", db.FORMATS), ("view", db.VIEWS), ("status", db.STATUSES), ("completeness", db.COMPLETENESS), ("media", db.MEDIA), ("duplicate", db.DUPLICATE)):
        if data.get(key) is not None and data[key] not in allowed:
            raise HTTPException(422, f"{key} must be one of: {', '.join(filter(None, allowed))}")
    for key in ("library_id", "title", "status", "name", "format", "view"):
        if key in data and data[key] is None:
            raise HTTPException(422, f"{key} cannot be empty")
    for key in TEXTS & data.keys():
        data[key] = data[key] or ""  # an empty text is stored as one, so searches still see the item
    if "labels" in data:
        data["labels"] = ", ".join(tagged(data["labels"]))
    return data


def library(con, library_id: str) -> dict:
    row = con.execute("SELECT * FROM libraries WHERE id=?", (library_id,)).fetchone()
    if not row:
        raise HTTPException(422, "That library no longer exists")
    return as_library(row)


def as_library(row) -> dict:
    return {**dict(row), "sorts": row["sorts"].split()}


def libraries(con) -> list[dict]:
    return [as_library(r) for r in con.execute("SELECT * FROM libraries ORDER BY position")]


def route(con, kind: str) -> dict:
    """Where a scan goes on its own: the library that asked for this kind, else one of the same format."""
    libs = libraries(con)
    return next((x for x in libs if kind in x["sorts"]), None) or next(
        (x for x in libs if x["format"] == db.KINDS[kind]), libs[0])


def home_for(con, d: dict) -> dict:
    """The library this belongs in. A source often says only "book", and then the shelves here know better:
    where the rest of the series is, else where nearly everything from that publisher is."""
    if d["kind"] == "book":
        for where, value in (("series<>'' AND family(series)=?", db.family(d["series"] or "")), ("publisher<>'' AND family(publisher)=?", db.family(d["publisher"] or ""))):
            rows = con.execute(f"""SELECT library_id, count(*) AS n, sum(family(publisher)=?) AS same FROM items i JOIN libraries l ON l.id=i.library_id
                                   WHERE l.format='print' AND {where} GROUP BY library_id ORDER BY same DESC, n DESC""", (db.family(d["publisher"] or ""), value)).fetchall() if value else []
            if rows and (where.startswith("series") or rows[0]["n"] >= 5 and rows[0]["n"] >= .8 * sum(r["n"] for r in rows)):
                return next(x for x in libraries(con) if x["id"] == rows[0]["library_id"])
    return route(con, d["kind"])


def hint(lib: dict | None) -> str:
    """What the lookup should expect when the person already picked a library."""
    if not lib:
        return ""
    return next(iter(lib["sorts"]), {"print": "", "game": "game", "card": "mtg", "hardware": "console"}[lib["format"]])


def full(con, item_id: str) -> dict:
    row = con.execute("SELECT * FROM items WHERE id=?", (item_id,)).fetchone()
    if not row:
        raise HTTPException(404, "No such item")
    d = dict(row)
    d["copies"] = [dict(r) for r in con.execute("SELECT * FROM copies WHERE item_id=? ORDER BY acquired_on", (item_id,))]
    d["barcodes"] = [r["code"] for r in con.execute("SELECT code FROM barcodes WHERE item_id=?", (item_id,))]
    return d


def add_copy(con, item_id: str, on=None, **kw) -> None:
    cols = {"id": db.new_id(), "item_id": item_id, "acquired_on": on, **{k: v for k, v in kw.items() if v is not None}}
    con.execute(f"INSERT INTO copies({','.join(cols)}) VALUES({','.join('?' * len(cols))})", list(cols.values()))


def spelled(con, library_id: str, series: str) -> str:
    """Sources spell a series differently, so use the spelling already here."""
    same = con.execute("SELECT series FROM items WHERE library_id=? AND series<>'' AND family(series)=? GROUP BY series ORDER BY count(*) DESC LIMIT 1",
                       (library_id, db.family(series))).fetchone() if series else None
    return same["series"] if same else series


def insert(con, details: dict, library_id: str, code="", on=None, **copy) -> str:
    item_id, t = db.new_id(), db.now()
    cols = {k: v for k, v in details.items() if k in ITEM_FIELDS | {"source"} and v is not None}
    if cols.get("series"):
        cols["series"] = spelled(con, library_id, cols["series"])
    cols |= {"id": item_id, "library_id": library_id, "created_at": t, "updated_at": t}
    con.execute(f"INSERT INTO items({','.join(cols)}) VALUES({','.join('?' * len(cols))})", list(cols.values()))
    if code:
        con.execute("INSERT INTO barcodes VALUES(?,?)", (code, item_id))
    if cols.get("series") and not copy.get("location"):  # where the rest of the series is, if that is one place
        there = con.execute("SELECT DISTINCT location FROM copies c JOIN items i ON i.id=c.item_id WHERE i.library_id=? AND i.series=? AND i.id<>?",
                            (library_id, cols["series"], item_id)).fetchall()
        copy["location"] = there[0]["location"] if len(there) == 1 else None
    add_copy(con, item_id, on or date.today().isoformat(), **copy)
    return item_id


def same_without_barcode(con, d: dict, library_id: str) -> str | None:
    """An item typed in or imported has no barcode yet. Recognise it by name instead of adding a double."""
    row = con.execute(
        """SELECT id FROM items WHERE library_id=? AND family(coalesce(nullif(series,''),title))=family(?) AND volume IS ?
           AND platform=? AND NOT EXISTS(SELECT 1 FROM barcodes b WHERE b.item_id=items.id)""",
        (library_id, d["series"] or d["title"], d["volume"], d["platform"])).fetchone()
    return row["id"] if row else None


def twin(con, d: dict, library_id: str) -> dict | None:
    """Something here that is probably this very thing: the same volume under another barcode,
    or a game with nearly the same name that has no barcode yet. The person decides."""
    if d.get("volume") is not None:
        row = con.execute("SELECT id, title FROM items WHERE library_id=? AND volume=? AND family(coalesce(nullif(series,''),title))=?",
                          (library_id, d["volume"], db.family(d["series"] or d["title"]))).fetchone()
        return dict(row) if row else None
    words = lambda t: set(re.findall(r"\w+", t.casefold())) - {"the", "a", "of", "and", "edition"}
    mine, best, most = words(d["title"]), None, 0.6
    for row in con.execute("""SELECT id, title FROM items WHERE library_id=? AND (platform=? OR platform='' OR ?='') AND (platform<>'' OR ?<>'')
                              AND NOT EXISTS(SELECT 1 FROM barcodes b WHERE b.item_id=items.id)""", (library_id, d["platform"], d["platform"], d["platform"])):
        other = words(row["title"])
        if mine | other and (alike := len(mine & other) / len(mine | other)) >= most:
            best, most = dict(row), alike
    return best


def fill_blanks(con, item_id: str, details: dict) -> None:
    """Add what a lookup knows without touching anything the person already has."""
    cur = con.execute("SELECT * FROM items WHERE id=?", (item_id,)).fetchone()
    new = {k: v for k, v in details.items() if k in ITEM_FIELDS and v and not cur[k] and k not in ("series", "volume")}
    if cur["cover"]:
        new.pop("cover_url", None)
    if new:
        new["updated_at"] = db.now()
        con.execute(f"UPDATE items SET {','.join(f'{k}=?' for k in new)} WHERE id=?", [*new.values(), item_id])


COVER_HOSTS = re.compile(r"(^|\.)(google\.com|penguinrandomhouse\.com|googleusercontent\.com|openlibrary\.org|archive\.org|hachettebookgroup\.com|igdb\.com|gametdb\.com|libretro\.com|launchbox-app\.com|yenpress\.com|ranobedb\.org|staticflickr\.com|scryfall\.io|tcgdex\.net|openbd\.jp|steamstatic\.com|hanmoto\.com|wikimedia\.org)$|^dw9to29mmj727\.cloudfront\.net$")


MOST_BYTES, MOST_PIXELS = 8_000_000, 16_000_000  # a picture is unpacked in memory, and the container has 256 MB


class NoPicture(Exception):
    """This address will never give a usable picture."""


def public(host: str) -> bool:
    """Shop pictures can come from anywhere, so make sure "anywhere" isn't a machine on the home network."""
    try:
        return all(ipaddress.ip_address(a[4][0].split("%")[0]).is_global for a in socket.getaddrinfo(host, 443))
    except OSError:
        return False


def download(url: str, trusted: bool) -> bytes:
    for _ in range(4):
        at = httpx.URL(url)
        if at.scheme != "https" or not (COVER_HOSTS.search(at.host) or trusted and public(at.host)):
            raise NoPicture
        with httpx.stream("GET", url, timeout=12, headers=lookup.UA) as r:
            if r.has_redirect_location:
                url = str(at.join(r.headers["location"]))  # the next address is checked like the first
                continue
            if r.status_code in (403, 429) or r.status_code >= 500:
                raise httpx.HTTPError(f"{r.status_code}")
            if r.status_code != 200:
                raise NoPicture
            data = b""
            for chunk in r.iter_bytes(1 << 16):
                data += chunk
                if len(data) > MOST_BYTES:
                    raise NoPicture
            return data
    raise NoPicture


def shrink(data: bytes, book=False, corners=None, ratio=1.48, wide="") -> bytes:
    """A cover as the app wants it. A book photographed from the side is turned to face the front, by itself or by the corners someone gave.
    A console or a set is a tile, lying down: wide is "photo", or "logo" for one that needs a dark backdrop."""
    try:
        img = Image.open(BytesIO(data), formats=("JPEG", "PNG", "WEBP", "GIF"))
        img.draft("RGB", (960, 1440))  # lets a large JPEG be read at a smaller size
        if len(data) < 1000 or img.width * img.height > MOST_PIXELS:
            raise NoPicture
        img = ImageOps.exif_transpose(img)
        if corners:
            img = covers.straighten(img.convert("RGB"), corners, ratio)
        elif wide:
            img = covers.tile(img, dark=wide == "logo")
        elif book:
            img = covers.flat(img.convert("RGB"))
        else:
            img = covers.trim(img.convert("RGB"))
        img = img.convert("RGB")
        if not wide and covers.stand_in(img):
            raise NoPicture
        img.thumbnail(covers.WIDE if wide else (480, 720))  # enough for the largest size the app draws
        out = BytesIO()
        img.save(out, "WEBP", quality=80)
        return out.getvalue()
    except NoPicture:
        raise
    except Exception as e:  # damaged files fail in many different ways
        raise NoPicture from e


def duplicates(con) -> list[str]:
    """Items with a second copy, or listed twice under names that amount to the same thing.
    Cards are left out: several of one card is a playset, not a mistake."""
    groups: dict[tuple, list] = {}
    for r in con.execute("""SELECT id,library_id,title,series,volume,platform,duplicate,
                            (SELECT count(*) FROM copies c WHERE c.item_id=items.id) copies FROM items
                            WHERE library_id NOT IN (SELECT id FROM libraries WHERE format='card')"""):
        name = r["title"] if r["volume"] is None else r["series"] or r["title"]
        groups.setdefault((r["library_id"], db.plain(name) if r["volume"] is None else db.family(name), r["volume"], r["platform"]), []).append(r)
    return [r["id"] for g in groups.values() for r in g if (len(g) > 1 or r["copies"] > 1) and r["duplicate"] != "no"]


@app.get("/api/health")
def health():
    return {"ok": True, "app": "library"}


@app.get("/api/summary")
def summary():
    with db.session() as con:
        counts = {r[0]: r[1] for r in con.execute("SELECT library_id,count(*) FROM items GROUP BY library_id")}
        libs = libraries(con)
        twice = len(duplicates(con))
        review = con.execute("SELECT count(*) FROM items WHERE needs_review=1").fetchone()[0]
        later, unsure, never = {}, {}, {}
        for (home, name), found in lists.newer(con).items():
            if found:
                later.setdefault(home, {})[name] = found
        for s in lists.series(con):
            if s["doubts"]:
                unsure.setdefault(s["library_id"], {})[s["family"]] = [d["say"] for d in s["doubts"]]
            if s["ruling"]["never"]:
                never.setdefault(s["library_id"], {})[s["family"]] = s["ruling"]["never"]
        wants = wanted(con)
        for r in con.execute("SELECT * FROM previews WHERE cover<>''"):  # each volume's own cover, never that of another
            for v in (*wants, *later.get(r["library_id"], {}).get(r["family"], ())):
                if v["volume"] == r["volume"] and v.get("family", r["family"]) == r["family"] and v.get("library_id", r["library_id"]) == r["library_id"]:
                    v["cover"] = r["cover"]
        spots, owned, left = places(con), decks.kept(con), con.execute("SELECT count(*) FROM gone").fetchone()[0]
        faces: dict[str, dict] = {}
        for r in con.execute("SELECT * FROM faces WHERE cover<>''"):
            faces.setdefault(r["library_id"], {})[r["family"]] = r["cover"]
        look: dict[str, int] = {}
        pairs = twins(con)
        for r in con.execute(CHECKED):
            if doubts(r, pairs):
                look[r["library_id"]] = look.get(r["library_id"], 0) + 1
    return dict(libraries=[{**x, "count": counts.get(x["id"], 0)} for x in libs], needs_review=review, duplicates=twice, newer=later, unsure=unsure, never=never, look=look, wants=wants, places=spots, gone=left, decks=owned, faces=faces,
                keys=keys.status(), backup=backup.state(), log=problems.ON,
                backups=[dict(name=f.name, bytes=f.stat().st_size) for f in backup.files()[:10]])


ROW = """id,library_id,title,subtitle,series,volume,creators,publisher,platform,released,pages,cover,front,needs_review,
            status,rating,started_on,finished_on,tags,duplicate,number,finish,labels,box,holds,created_at,updated_at,
            (SELECT group_concat(DISTINCT location) FROM copies c WHERE c.item_id=items.id AND location<>'') places,
            (SELECT group_concat(code,' ') FROM barcodes b WHERE b.item_id=items.id) barcodes,
            (SELECT count(*) FROM copies c WHERE c.item_id=items.id) copies,
            (SELECT max(acquired_on) FROM copies c WHERE c.item_id=items.id) acquired_on,
            (SELECT completeness FROM copies c WHERE c.item_id=items.id ORDER BY acquired_on LIMIT 1) completeness,
            (SELECT group_concat(DISTINCT media) FROM copies c WHERE c.item_id=items.id) media,
            (SELECT max(collector) FROM copies c WHERE c.item_id=items.id) collector"""
SORTS = {"title": "CASE WHEN series='' OR number<>'' THEN title ELSE series END COLLATE NOCASE, volume, title COLLATE NOCASE",
         "added": "acquired_on DESC, created_at DESC", "creator": "creators COLLATE NOCASE, series, volume",
         "finished": "finished_on DESC"}


@app.get("/api/items")
def items(library="", q="", sort="title", review: bool = False, duplicate: bool = False, limit: int = 200, offset: int = 0):
    where, args = ["1=1"], []
    if library:
        where.append("library_id=?")
        args.append(library)
    if review:
        where.append("needs_review=1")
    for word in q.split():
        where.append("(title||' '||subtitle||' '||series||' '||creators||' '||platform||' '||number||' '||tags||' '||publisher LIKE ? "
                     "OR EXISTS(SELECT 1 FROM barcodes b WHERE b.item_id=items.id AND b.code LIKE ?))")
        args += [f"%{word}%"] * 2
    with db.session() as con:
        if duplicate:
            twice = duplicates(con)
            where.append(f"id IN ({','.join('?' * len(twice))})")
            args += twice
        sql = " AND ".join(where)
        total = con.execute(f"SELECT count(*) FROM items WHERE {sql}", args).fetchone()[0]
        rows = con.execute(
            f"SELECT {ROW} FROM items WHERE {sql} ORDER BY {SORTS.get(sort, SORTS['title'])} LIMIT ? OFFSET ?",
            args + [min(limit, 1000), offset]).fetchall()
    return {"total": total, "items": [dict(r) for r in rows]}


@app.get("/api/sync")
def sync(epoch="", since: int = 0):
    """Only what changed since the phone last asked. A restored backup has a new epoch and starts over."""
    with db.session() as con:
        here = con.execute("SELECT value FROM meta WHERE key='epoch'").fetchone()[0]
        since = since if epoch == here else 0
        rev = con.execute("SELECT coalesce(max(rev),0) FROM changes").fetchone()[0]
        changed = "SELECT item_id FROM changes WHERE rev>?"
        rows = con.execute(f"SELECT {ROW} FROM items WHERE id IN ({changed})", (since,)).fetchall()
        gone = con.execute(f"{changed} EXCEPT SELECT id FROM items", (since,)).fetchall() if since else []
        libs = libraries(con)
    return {"libraries": libs, "epoch": here, "rev": rev, "full": since == 0, "items": [dict(r) for r in rows], "deleted": [r[0] for r in gone]}


@app.get("/api/items/{item_id}")
def item(item_id: str):
    with db.session() as con:
        return full(con, item_id)


@app.post("/api/items", status_code=201)
def create(body: ItemIn):
    data = check(body)
    if not data.get("title") or not data.get("library_id"):
        raise HTTPException(422, "title and library_id are required")
    code, isbn = (codes.normalize(data.pop(k, None) or "") for k in ("code", "isbn"))
    on = data.pop("acquired_on", None)
    with db.session() as con:
        home = library(con, data["library_id"])
        if home["format"] == "hardware" and "console" in home["sorts"] and not data.get("cover_url") and gear.plainly(data["title"]):
            data["cover_url"] = gear.photo(data["title"], data.get("platform") or "")
        if code and (hit := con.execute("SELECT item_id FROM barcodes WHERE code=?", (code,)).fetchone()):
            raise HTTPException(409, f"That barcode already belongs to an item ({hit['item_id']})")
        item_id = insert(con, {"source": "Manual", **data}, data["library_id"], code, on)
        inside = unpack(con, item_id)
    for number in dict.fromkeys((code, isbn)):
        if codes.is_isbn(number) and not data.get("cover_url") and not item(item_id)["cover_url"]:
            cover_from(item_id, number)
    save_cover(item_id)
    dress(inside)
    return item(item_id)


def store(picture: bytes) -> str:
    """Named by content, so a cover never changes, and phones and backups keep it forever."""
    name = hashlib.sha256(picture).hexdigest()[:20] + ".webp"
    (db.COVERS / name).write_bytes(picture)
    return name


def cover_from(item_id: str, isbn: str) -> None:
    """Find a cover by the book's number, in place of the one it has."""
    try:
        with httpx.Client(timeout=12, headers=lookup.UA, follow_redirects=True) as client:
            url = lookup.isbn_cover(client, isbn)
    except lookup.SourceBusy:
        return
    if url:
        with db.session() as con:
            con.execute("UPDATE items SET cover='', cover_url=? WHERE id=?", (url, item_id))


def save_cover(item_id: str) -> None:
    """Save a cover here so the library keeps working if the source disappears. Tried again later if the source is down."""
    with db.session() as con:
        row = con.execute("SELECT cover_url, source, l.format FROM items i JOIN libraries l ON l.id=i.library_id WHERE i.id=?", (item_id,)).fetchone()
    if not row or not row["cover_url"]:
        return
    name = ""
    try:
        picture = shrink(download(row["cover_url"], row["source"] == TRUSTED), book=row["format"] == "print", wide="photo" if row["format"] == "hardware" else "")
        name = store(picture)
    except httpx.HTTPError:
        return
    except (NoPicture, httpx.InvalidURL):
        pass  # forget the address, or it would be tried forever
    with db.session() as con:
        con.execute("UPDATE items SET cover=?, cover_url='' WHERE id=? AND cover_url=?", (name, item_id, row["cover_url"]))


RATIOS = {"print": 1.48, "game": 1.3, "card": 1.396, "hardware": 0.75}  # height over width, as the app draws them


def looks(data: bytes, wide="") -> tuple[int, list | None, bytes]:
    """A tiny fingerprint to spot the same picture twice, the corners of a side view, and the picture itself, small."""
    small = shrink(data, wide=wide)
    img = Image.open(BytesIO(small))
    return lookup.fingerprint(img), None if wide else covers.side_view(img), small


@app.get("/api/items/{item_id}/covers")
def cover_choices(item_id: str, place: str = ""):
    """Every cover to be found: this one, then the same edition elsewhere, then other editions. A game has two places for one: its box and its poster."""
    with db.session() as con:
        me = full(con, item_id)
        lib = library(con, me["library_id"])
        found = []
        try:
            if lib["format"] in ("print", "game"):
                found = lookup.by_title(con, f"{me['title']} {me['creators'].split(',')[0]}".strip() if lib["format"] == "print" else re.sub(r"\s*[\[(].*", "", me["title"]), hint(lib))
        except lookup.SourceBusy:
            pass
    wide = "photo" if lib["format"] == "hardware" else ""
    isbns = [c for c in me["barcodes"] if codes.is_isbn(c)]
    sold = []
    if lib["format"] == "game":
        try:
            with httpx.Client(timeout=20, headers=lookup.UA, follow_redirects=True) as client:
                sold = [("", url, f"The box, {who}") for url, who in boxes.find(client, me["title"], me["platform"], anywhere=True)]
        except lookup.SourceBusy:
            pass
    others = [f for f in found if not lookup.disagree(me, f) and (me["volume"] is None or f.get("volume") in (None, me["volume"]))][:8]
    named = lambda f: ", ".join(filter(None, [f["title"] if lib["format"] == "game" else f["publisher"], (f["released"] or "")[:4]])) or "Another edition"

    def fetch(job: tuple[str, str, str]) -> list[dict]:
        isbn, url, name = job
        out = []
        try:
            with httpx.Client(timeout=12, headers=lookup.UA, follow_redirects=True) as client:
                urls = [*lookup.isbn_covers(client, isbn), lookup.open_library_cover(isbn)] if isbn else [url]
            for u in urls:
                try:
                    out.append((u, name, *looks(download(u, bool(wide)), wide)))
                except (NoPicture, httpx.HTTPError):
                    pass
        except lookup.SourceBusy:
            pass
        return out
    others = [(f.get("isbn") or "", f.get("cover_url") or "", named(f)) for f in others if f.get("isbn") not in isbns]
    jobs = [(c, "", "This edition") for c in isbns] + (others + sold if place == "poster" else sold + others)
    if wide:
        jobs = [("", gear.photo(me["title"], me["platform"]), "Usual photo")]
        try:
            with httpx.Client(timeout=12, headers=lookup.UA, follow_redirects=True) as client:
                jobs += [("", url, name) for url, name in gear.more(client, me["title"])]
        except lookup.SourceBusy:
            pass
    with ThreadPoolExecutor(5) as several:
        got = [x for some in several.map(fetch, [j for j in jobs if j[0] or j[1]]) for x in some]
    out, seen = [], []
    here = me["front"] if place == "box" else me["cover"]
    if here and (db.COVERS / here).is_file():
        now = (db.COVERS / here).read_bytes()
        got.insert(0, ("", "Now", *looks(now, wide)))
    for url, name, print_, corners, picture in got:
        if all((print_ ^ other).bit_count() > 5 for other in seen):
            seen.append(print_)
            out.append({"url": url, "from": name, "corners": corners, "picture": base64.b64encode(picture).decode()})
    return {"covers": out[:14], "ratio": RATIOS[lib["format"]]}


class CoverIn(BaseModel):
    url: str = Field("", max_length=600)  # one of the choices. Empty, with no photo: the cover it has now
    photo: str = ""  # or a picture from the phone
    corners: list[tuple[float, float]] | None = Field(None, min_length=4, max_length=4)
    save: bool = True  # else only show what it would look like
    place: Literal["", "box", "poster"] = ""  # which of a game's two pictures. Neither: this one stands for both
    ratio: float = Field(0, ge=0, le=3)  # height over width, for a box with a shape of its own


@app.post("/api/items/{item_id}/cover")
def set_cover(item_id: str, body: CoverIn):
    if body.corners and not all(-.5 <= v <= 1.5 for point in body.corners for v in point):
        raise HTTPException(422, "Those corners are outside the picture")
    with db.session() as con:
        me = full(con, item_id)
        format_ = library(con, me["library_id"])["format"]
    slot = "front" if body.place == "box" else "cover"
    try:
        if body.photo:
            data = base64.b64decode(body.photo, validate=True)
        elif body.url:
            data = download(body.url, format_ == "hardware")  # shops photograph every edition, each on its own host
        else:
            data = (db.COVERS / me[slot]).read_bytes() if me[slot] else b""
        picture = shrink(data, corners=body.corners, ratio=body.ratio or RATIOS[format_], wide="photo" if format_ == "hardware" else "")
    except httpx.HTTPError as e:
        raise HTTPException(503, "That picture can't be reached right now") from e
    except (NoPicture, ValueError, OSError) as e:
        raise HTTPException(422, "That picture can't be used") from e
    if not body.save:
        return {"picture": base64.b64encode(picture).decode()}
    name = keep_cover(item_id, me[slot], picture, slot)
    with db.session() as con:
        accept(con, item_id, [f"{slot}:{name}", *([f"poster:{name}"] if body.place == "poster" else [])])  # their choice, so no check changes it
        if not body.place and me["front"]:
            con.execute("UPDATE items SET front='' WHERE id=?", (item_id,))
            con.commit()
            drop(con, me["front"])
    return item(item_id)


def change(con, item_id: str, data: dict) -> None:
    """Marking something as reading or finished fills in the date unless one was given."""
    cur, today = full(con, item_id), date.today().isoformat()
    if data.get("status") == "in_progress" and not cur["started_on"]:
        data.setdefault("started_on", today)
    if data.get("status") == "done" and cur["status"] != "done":
        data.setdefault("finished_on", today)
    data["updated_at"] = db.now()
    con.execute(f"UPDATE items SET {','.join(f'{k}=?' for k in data)} WHERE id=?", [*data.values(), item_id])


@app.patch("/api/items/{item_id}")
def update(item_id: str, body: ItemIn):
    data = check(body)
    code = data.pop("code", None)
    data.pop("isbn", None)
    data.pop("acquired_on", None)
    with db.session() as con:
        if "library_id" in data:
            library(con, data["library_id"])
        change(con, item_id, data)
        if code and (code := codes.normalize(code)):
            con.execute("INSERT OR IGNORE INTO barcodes VALUES(?,?)", (code, item_id))
    if data.get("cover_url"):
        save_cover(item_id)
    return item(item_id)


@app.delete("/api/items/{item_id}", status_code=204)
def delete(item_id: str):
    with db.session() as con:
        full(con, item_id)
        erase(con, with_boxes(con, [item_id]))


def erase(con, ids: list[str]) -> None:
    """Items, and the covers nothing else uses."""
    old = {c for i in ids if (r := con.execute("SELECT cover, front FROM items WHERE id=?", (i,)).fetchone()) for c in r}
    con.executemany("DELETE FROM items WHERE id=?", [(i,) for i in ids])
    con.commit()
    for c in old:
        drop(con, c)


# What isn't here any more -----------------------------------------------------------------------------------------------------


class GoneIn(BaseModel):
    how: str
    left_on: date | None = None
    note: str = Field("", max_length=500)


def leave(con, item_id: str, copy_id: str | None, how: str, on=None, note="") -> None:
    """One copy, or all of them, leaves the collection and stays on record. With the last copy goes the item, so nothing counts it, and it can come back as it was."""
    if how not in db.LEFT:
        raise HTTPException(422, f"how must be one of: {', '.join(db.LEFT)}")
    me = full(con, item_id)
    going = [c for c in me["copies"] if copy_id in (None, c["id"])]
    for c in going:
        con.execute("INSERT INTO gone VALUES(?,?,?,?,?,?,?)", (db.new_id(), json.dumps({k: v for k, v in me.items() if k != "copies"}), json.dumps(c), how, str(on or date.today()), note, db.now()))
        con.execute("DELETE FROM copies WHERE id=?", (c["id"],))
    if len(going) == len(me["copies"]):
        erase(con, [item_id])


@app.post("/api/copies/{copy_id}/gone")
def copy_gone(copy_id: str, body: GoneIn):
    with db.session() as con:
        row = con.execute("SELECT item_id FROM copies WHERE id=?", (copy_id,)).fetchone()
        if not row:
            raise HTTPException(404, "No such copy")
        leave(con, row["item_id"], copy_id, body.how, body.left_on, body.note)
    return {"ok": True}


@app.get("/api/gone")
def gone_list():
    with db.session() as con:
        rows = con.execute("SELECT * FROM gone ORDER BY left_on DESC, at DESC").fetchall()
    return {"gone": [{**dict(r), "item": json.loads(r["item"]), "copy": json.loads(r["copy"])} for r in rows]}


@app.post("/api/gone/{gone_id}/back")
def gone_back(gone_id: str):
    """It is here again, with everything that was known about it."""
    with db.session() as con:
        row = con.execute("SELECT * FROM gone WHERE id=?", (gone_id,)).fetchone()
        if not row:
            raise HTTPException(404, "That isn't on the list any more")
        me, copy = json.loads(row["item"]), json.loads(row["copy"])
        numbers = me.pop("barcodes")
        if not con.execute("SELECT 1 FROM items WHERE id=?", (me["id"],)).fetchone():
            if not con.execute("SELECT 1 FROM libraries WHERE id=?", (me["library_id"],)).fetchone():
                raise HTTPException(409, "Its library was removed. Make one first, then try again.")
            have = [r["name"] for r in con.execute("PRAGMA table_info(items)") if r["name"] in me]
            con.execute(f"INSERT INTO items({','.join(have)}) VALUES({','.join('?' * len(have))})", [me[k] for k in have])
            con.executemany("INSERT OR IGNORE INTO barcodes VALUES(?,?)", [(n, me["id"]) for n in numbers])
        add_copy(con, me["id"], copy.pop("acquired_on", None), **{k: v for k, v in copy.items() if k not in ("id", "item_id")})
        con.execute("DELETE FROM gone WHERE id=?", (gone_id,))
        return full(con, me["id"])


@app.delete("/api/gone/{gone_id}", status_code=204)
def gone_forget(gone_id: str):
    with db.session() as con:
        row = con.execute("SELECT json_extract(item,'$.cover'), json_extract(item,'$.front') FROM gone WHERE id=?", (gone_id,)).fetchone()
        con.execute("DELETE FROM gone WHERE id=?", (gone_id,))
        for c in row or ():
            drop(con, c)


@app.post("/api/items/{item_id}/copies", status_code=201)
def copy_add(item_id: str, body: CopyIn):
    data = check(body)
    with db.session() as con:
        full(con, item_id)
        add_copy(con, item_id, data.pop("acquired_on", None) or date.today().isoformat(), **data)
        return full(con, item_id)


@app.patch("/api/copies/{copy_id}")
def copy_update(copy_id: str, body: CopyIn):
    data = check(body)
    with db.session() as con:
        row = con.execute("SELECT item_id FROM copies WHERE id=?", (copy_id,)).fetchone()
        if not row:
            raise HTTPException(404, "No such copy")
        if data:
            con.execute(f"UPDATE copies SET {','.join(f'{k}=?' for k in data)} WHERE id=?", [*data.values(), copy_id])
        return full(con, row["item_id"])


@app.delete("/api/copies/{copy_id}")
def copy_delete(copy_id: str):
    with db.session() as con:
        row = con.execute("SELECT item_id FROM copies WHERE id=?", (copy_id,)).fetchone()
        if not row:
            raise HTTPException(404, "No such copy")
        if len(full(con, row["item_id"])["copies"]) == 1:
            raise HTTPException(409, "This is the only copy. Delete the item instead.")
        con.execute("DELETE FROM copies WHERE id=?", (copy_id,))
        return full(con, row["item_id"])


@app.post("/api/scan")
def scan(body: ScanIn):
    began = time.monotonic()
    r = look_up(body)
    if r["result"] in ("found", "added") or r.get("details"):
        with db.session() as con:
            if was := con.execute("SELECT how, left_on FROM gone WHERE EXISTS(SELECT 1 FROM json_each(item,'$.barcodes') WHERE value=?) ORDER BY at DESC", (r["code"],)).fetchone():
                r["gone"] = dict(was)  # it was here before
    d = r.get("details") or r.get("item") or {}
    problems.note("scan", f"{r['result']}: {body.code} {d.get('title', '')}".strip(), {
        "result": r["result"], "code": r["code"], "title": d.get("title", ""), "volume": d.get("volume"), "source": d.get("source", ""), "mine": r.get("similar", ""),
        "edition": r.get("edition", ""), "note": r.get("note", ""), "busy": r.get("busy", False), "adding": body.add, "asking": body.ask, "ms": round((time.monotonic() - began) * 1000)})
    return r


def look_up(body: ScanIn) -> dict:
    """result: added | owned | review (saved, needs a title) | found | not_found | not_a_product.
    Scanning the same thing twice never adds it twice, so the phone can safely resend."""
    code = codes.normalize(body.code)
    if not code or codes.is_japanese_price_code(code):
        return {"result": "not_a_product", "code": body.code}

    def owned(con):
        hit = con.execute("SELECT item_id FROM barcodes WHERE code=?", (code,)).fetchone()
        return {"result": "owned", "code": code, "item": full(con, hit["item_id"])} if hit else None

    with db.session() as con:
        if hit := owned(con):
            return hit
        # Picking a library beats guessing. If it was removed meanwhile, guess after all.
        chosen = next((x for x in libraries(con) if x["id"] == body.library), None)
        details, busy = lookup.by_code(con, code, hint(chosen))
        home_id = (chosen or (home_for(con, details) if details else route(con, guess(code))))["id"]
    if codes.is_card(code) and not details and not busy:
        return {"result": "no_card", "code": code}  # a mistyped number, so there is nothing to keep
    near, edition = None, codes.edition(code)
    note = (details or {}).get("doubt", "")
    if details and not note and details["volume"] is None and codes.is_isbn(code):
        with db.session() as con:
            if con.execute("SELECT count(*) FROM items WHERE volume IS NOT NULL AND family(series)=?", (db.family(details["title"]),)).fetchone()[0] > 1:
                note = "The volume number is missing"
    if details and not codes.is_card(code):
        with db.session() as con:
            if match := same_without_barcode(con, details, home_id):
                con.execute("INSERT OR IGNORE INTO barcodes VALUES(?,?)", (code, match))
                fill_blanks(con, match, details)
            else:
                near = twin(con, details, home_id)
        if match:
            save_cover(match)
            with db.session() as con:
                return owned(con)
    more = {"code": code, "busy": busy, "similar": near["title"] if near else "", "edition": edition, "note": note}
    if body.ask and near:
        return more | {"result": "twin", "details": details, "item": item(near["id"])}
    if not body.add or body.ask and not details:  # nothing goes in without a name, unless the phone was offline and can't be asked
        return more | {"result": "found" if details else "not_found", "details": details}
    if body.ask and (edition and body.english or note):
        return more | {"result": "check", "details": details}
    on = body.on.isoformat() if body.on else None
    with db.session() as con:
        con.execute("BEGIN IMMEDIATE")
        if hit := owned(con):
            return hit
        item_id = insert(con, details or dict(title=f"Unknown item {code}", needs_review=1, source=""), home_id, code, on)
        inside = unpack(con, item_id)
    save_cover(item_id)
    dress(inside)
    return more | {"result": "added" if details else "review", "item": item(item_id)}


@app.post("/api/items/{item_id}/match")
def match(item_id: str, body: ItemIn):
    """The person says it is really this one. The details follow, and what they added themselves stays: copies, dates, notes and barcode."""
    isbn = codes.normalize(body.isbn or body.code or "")
    new = {k: v for k, v in check(body).items() if k in ("title", "subtitle", "series", "volume", "creators", "publisher", "released", "pages", "description", "cover_url", "library_id")}
    if not new.get("title"):
        raise HTTPException(422, "title is required")
    with db.session() as con:
        me = full(con, item_id)
        home = library(con, new.get("library_id") or me["library_id"])["id"]
        new = {"subtitle": "", "series": "", "volume": None} | new | {"library_id": home, "needs_review": 0, "updated_at": db.now()}
        new["series"] = spelled(con, home, new["series"] or "")
        if new.get("cover_url"):
            new["cover"] = ""
        else:
            new.pop("cover_url", None)
        con.execute(f"UPDATE items SET {','.join(f'{k}=?' for k in new)} WHERE id=?", [*new.values(), item_id])
        if isbn and not me["barcodes"]:
            con.execute("INSERT OR IGNORE INTO barcodes VALUES(?,?)", (isbn, item_id))
    if codes.is_isbn(isbn) and not new.get("cover_url"):
        cover_from(item_id, isbn)
    save_cover(item_id)
    problems.note("scan", f"corrected: {me['title']} to {new['title']}", {"result": "corrected", "title": new["title"], "was": me["title"], "barcodes": me["barcodes"]})
    return item(item_id)


class CodeIn(BaseModel):
    code: str = Field(max_length=60)


@app.post("/api/items/{item_id}/barcodes")
def link_barcode(item_id: str, body: CodeIn):
    """This barcode is on this very item. One book has one number, so it takes the place of a different one,
    and the publisher, date and cover follow it. The title stays unless it was another book's."""
    code = codes.normalize(body.code)
    if not code or codes.is_card(code) or codes.is_japanese_price_code(code):
        raise HTTPException(422, "That isn't a barcode")
    with db.session() as con:
        home = full(con, item_id)["library_id"]
        details, _ = lookup.by_code(con, code, hint(next(x for x in libraries(con) if x["id"] == home)))
    with db.session() as con:
        con.execute("BEGIN IMMEDIATE")
        me = full(con, item_id)
        other = con.execute("SELECT i.id, needs_review, source FROM barcodes b JOIN items i ON i.id=b.item_id WHERE code=? AND i.id<>?", (code, item_id)).fetchone()
        if other and not (other["needs_review"] and not other["source"]):
            raise HTTPException(409, "Another item already has that barcode")
        if other:  # it was saved as unknown when first scanned
            con.execute("DELETE FROM items WHERE id=?", (other["id"],))
        wrong = [c for c in me["barcodes"] if c != code] if len(me["copies"]) == 1 else []
        con.executemany("DELETE FROM barcodes WHERE code=?", [(c,) for c in wrong])
        con.execute("INSERT OR IGNORE INTO barcodes VALUES(?,?)", (code, item_id))
        con.execute("UPDATE items SET updated_at=? WHERE id=?", (db.now(), item_id))
        if details and wrong:
            new = {k: details[k] for k in ("publisher", "released", "pages", "cover_url") if details.get(k)}
            if lookup.disagree(me, details):
                new["title"] = details["title"]
            if new.get("cover_url"):
                new["cover"] = ""
            if new:
                con.execute(f"UPDATE items SET {','.join(f'{k}=?' for k in new)} WHERE id=?", [*new.values(), item_id])
        elif details:
            fill_blanks(con, item_id, details)
    save_cover(item_id)
    problems.note("scan", f"matched: {code} {me['title']}", {"result": "matched", "code": code, "title": me["title"], "replaced": wrong})
    return item(item_id)


# Matches: is every item what it says it is, with its details and its own cover? ------------------------------------------------

CHECKED = """SELECT i.id, i.library_id, i.title, i.volume, i.cover, i.front, i.needs_review, i.box, i.holds, l.format, c.at, c.about, c.saw, c.cover AS seen, c.fault, c.did, c.fine,
             (SELECT group_concat(code,' ') FROM barcodes b WHERE b.item_id=i.id) AS codes
             FROM items i JOIN libraries l ON l.id=i.library_id LEFT JOIN checks c ON c.item_id=i.id"""
FAULTS = {"shop": "The picture is a shop’s photo of it, not the cover", "page": "The cover looks like a page from inside", "small": "The cover is small and blurry"}


def about(r) -> str:
    return f"{r['title']}|{r['volume']}|{r['codes'] or ''}"


def twins(con) -> dict[str, str]:
    """Games that are here twice for one console, under names that differ in the edition alone. Lists from other apps are full of them."""
    groups: dict[tuple, list] = {}
    for r in con.execute("SELECT i.id, i.title, i.library_id, i.platform FROM items i JOIN libraries l ON l.id=i.library_id WHERE l.format='game' AND i.duplicate='' AND i.needs_review=0"):
        groups.setdefault((r["library_id"], r["platform"], games.key(games.names(r["title"])[-1])), []).append(r)
    return {r["id"]: next(o["title"] for o in g if o["id"] != r["id"]) for g in groups.values() if len({db.plain(r["title"]) for r in g}) > 1 for r in g}


def doubts(r, twice: dict[str, str] = {}) -> dict[str, str]:
    """What still needs a person to look at it, in words, under a key that only stays the same as long as the thing itself does.
    So a yes to "it is right as it is" lasts until the cover or the barcode changes."""
    out = {}
    if r["needs_review"]:
        out["title:"] = "It has no title yet"
    if r["format"] == "print" and BOX.search(r["title"]) and not r["holds"] and not r["box"]:
        out["box:"] = "It looks like a box set. Say which volumes are inside"
    if r["format"] == "print" and not r["codes"] and not r["box"]:
        out["code:"] = "It has no barcode, so it was never matched"
    if r["at"] and r["about"] == about(r) and r["format"] == "print" and not r["needs_review"]:
        if r["saw"]:
            out[f"saw:{r['saw']}"] = f"Its barcode belongs to “{r['saw']}”"
        elif r["saw"] is None and r["codes"] and not r["box"]:
            out[f"unknown:{r['codes']}"] = "No source knows its barcode"
    if not r["cover"] and not r["front"]:
        lost = r["format"] == "game" and r["at"] and r["about"] == about(r) and r["saw"] != ""
        if r["format"] == "game" and not keys.status()["igdb"]["on"]:
            out["cover:"] = "It has no cover. With a free IGDB key, under Settings, Covers and details, your server finds it"
        else:
            out["cover:"] = "It has no cover" if not lost else "It has no cover, and the list of games doesn’t know this name" + (f". The closest is “{r['saw']}”" if r["saw"] else "")
    elif r["fault"] in FAULTS and r["seen"] == r["cover"]:
        out[f"cover:{r['cover']}"] = FAULTS[r["fault"]]
    if r["id"] in twice:
        out[f"twin:{twice[r['id']]}"] = f"“{twice[r['id']]}” is here too, for the same console. Do you have both?"
    fine = (r["fine"] or "").split("\n")
    return {k: v for k, v in out.items() if k not in fine}


def accept(con, item_id: str, keys_) -> None:
    """The person says these are right."""
    row = con.execute("SELECT fine FROM checks WHERE item_id=?", (item_id,)).fetchone()
    fine = "\n".join(dict.fromkeys([*filter(None, (row["fine"] if row else "").split("\n")), *keys_]))
    con.execute("INSERT INTO checks(item_id, fine) VALUES(?,?) ON CONFLICT(item_id) DO UPDATE SET fine=excluded.fine", (item_id, fine))


def drop(con, name: str | None) -> None:
    """Delete a picture that nothing shows any more."""
    if name and name.endswith(".webp") and not con.execute("""SELECT 1 FROM items WHERE :c IN (cover, front) UNION SELECT 1 FROM previews WHERE cover=:c UNION SELECT 1 FROM wants WHERE cover=:c
                                   UNION SELECT 1 FROM gone WHERE :c IN (json_extract(item,'$.cover'), json_extract(item,'$.front'))""", {"c": name}).fetchone():
        (db.COVERS / name).unlink(missing_ok=True)


def keep_cover(item_id: str, old: str, picture: bytes, slot="cover") -> str:
    """Put a picture in the place of the cover, or of a game's box, unless that changed in the meantime."""
    name = store(picture)
    with db.session() as con:
        done = con.execute(f"UPDATE items SET {slot}=?, {"cover_url=''," if slot == "cover" else ""} updated_at=? WHERE id=? AND {slot}=?", (name, db.now(), item_id, old)).rowcount
        con.commit()
        if done:
            drop(con, old)
    return name if done else old


def better_cover(client, me: dict, isbns: list[str], kind="") -> tuple[bytes | None, str]:
    """A cover to use instead, and what is still wrong afterwards. A publisher's own picture is right by definition; any other has to look right.
    With no cover at all, that of another edition will do. One that only looks odd may be the real one, so it gives way to its own edition's alone."""
    have = Image.open(db.COVERS / me["cover"]).convert("RGB") if me["cover"] and (db.COVERS / me["cover"]).is_file() else None
    wrong = covers.fault(have) if have else "none"
    if not wrong:
        return None, ""
    best = None

    def pictures():
        """Where to look, best first, and whether the picture is the publisher's own."""
        for isbn in isbns:
            yield from zip(lookup.publisher_covers(client, isbn), repeat(True))
            yield from zip(lookup.google_cover(client, isbn), repeat(False))
        if wrong == "none":
            shape = lookup.form({**me, "kind": kind})
            for g in lookup.google_feed(client, f"{me['series'] or me['title']} Vol. {me['volume']:g}" if me["volume"] is not None else f"{me['title']} {me['creators'].split(',')[0]}", kind):
                if g["isbn"] and g["isbn"] not in isbns and g["volume"] == me["volume"] and not codes.edition(g["isbn"]) and lookup.form(g) == shape \
                        and db.family(g["series"] or g["title"]) == db.family(me["series"] or me["title"]):
                    yield from zip(lookup.isbn_covers(client, g["isbn"]), repeat(False))
        if wrong != "dark":
            yield from zip(map(lookup.open_library_cover, isbns), repeat(False))
    for url, own in pictures():
        try:
            picture = shrink(download(url, False), book=True)
        except (NoPicture, httpx.HTTPError):
            continue
        if own:
            return picture, ""
        clear = covers.brighten(seen := Image.open(BytesIO(picture)))
        if clear is not seen:
            clear.save(out := BytesIO(), "WEBP", quality=80)
            picture = out.getvalue()
        fault = covers.fault(clear)
        if fault in ("", "dark") and wrong != "dark":  # what is still dark after that is dark art
            return picture, ""
        if fault == "small" and wrong in ("none", "page") and not best:
            best = picture
    if best:
        return best, "small"
    if wrong == "dark":
        clear = covers.brighten(have)
        clear.save(out := BytesIO(), "WEBP", quality=80)
        return (out.getvalue() if clear is not have else None), ""
    return None, wrong


def tend(item_id: str, client) -> None:
    """Check one item against the sources. What is certain is put right: blanks, and a missing or unusable cover. The rest is noted for the person."""
    with db.session() as con:
        me = full(con, item_id)
        lib = library(con, me["library_id"])
        row = con.execute("SELECT fine FROM checks WHERE item_id=?", (item_id,)).fetchone()
    isbns, saw, did, fault = [c for c in me["barcodes"] if codes.is_isbn(c)], None, [], ""
    blanks = [k for k in ("creators", "publisher", "released", "pages", "description") if not me[k]]
    fine = (row["fine"] if row else "").split("\n")
    chosen = me["cover"] and f"cover:{me['cover']}" in fine  # the person picked it
    both = chosen and f"poster:{me['cover']}" not in fine  # for a game, in place of its box too
    if lib["format"] == "print" and isbns and not me["needs_review"]:
        seen = next((b for b in lookup.google_feed(client, f"isbn:{isbns[0]}", hint(lib)) if b["isbn"] == isbns[0]), None)
        if not seen or lookup.disagree(me, seen) or any(not seen[k] for k in blanks[:-1]):
            with db.session() as con:
                more, busy = lookup.by_code(con, isbns[0], hint(lib))
            if not more and busy and not seen:
                raise lookup.SourceBusy("no answer about this book")
            if seen and lookup.disagree(me, seen) and (other := lookup.open_library(client, isbns[0])) and not lookup.disagree(me, other):
                more = other  # they contradict each other, and one of them says what is here
            seen = more or seen
        if seen:
            saw = seen["title"] if lookup.disagree(me, seen) else ""
        if saw:
            problems.note("barcode", f"{me['title']}: {isbns[0]} belongs to “{saw}”", {"library": lib["name"]})
        elif seen and blanks:
            with db.session() as con:
                fill_blanks(con, item_id, {k: v for k, v in seen.items() if k in blanks})
                did += ["details"] if any(full(con, item_id)[k] for k in blanks if k not in ("pages", "description")) else []
    if lib["format"] == "print" and not chosen and not saw:
        picture, fault = better_cover(client, me, isbns, hint(lib))
        if not picture and not fault:
            picture = sharper(client, me["cover"], isbns)
        if picture:
            me["cover"] = keep_cover(item_id, me["cover"], picture)
            did.append("cover")
    if lib["format"] == "game":
        box, other = (False, False) if both or f"front:{me['front']}" in fine else box_due(me)
        shop = bool(me["cover"]) and not chosen and lies(me["cover"])  # a shop's photo of all that is in the box
        game = None
        if (not me["cover"] or shop or box) and keys.status()["igdb"]["on"]:
            game, near = games.find(client, me["title"], me["platform"])
            saw = "" if game else near or None
        if game:
            with db.session() as con:
                fill_blanks(con, item_id, {k: v for k, v in game.items() if k != "platform"})
            if shop or not me["cover"] or not chosen and of_another(client, me["cover"], game.get("namesakes") or []):
                try:
                    me["cover"] = keep_cover(item_id, me["cover"], shrink(download(game["cover_url"], False)))
                    shop = False
                    did.append("cover")
                except (NoPicture, httpx.HTTPError, httpx.InvalidURL):
                    pass
        if box and (picture := box_art(client, me, [game["title"], *game["names"]] if game else ())):
            keep_cover(item_id, me["front"], picture, "front")
            did.append("cover")
        elif box and other and me["front"]:  # it is another game now, and nobody has the box of this one
            with db.session() as con:
                con.execute("UPDATE items SET front='', updated_at=? WHERE id=?", (db.now(), item_id))
                con.commit()
                drop(con, me["front"])
        fault = "shop" if shop else ""
    with db.session() as con:
        if now := con.execute(CHECKED + " WHERE i.id=?", (item_id,)).fetchone():
            con.execute("""INSERT INTO checks(item_id, at, about, saw, cover, fault, did) VALUES(?,?,?,?,?,?,?) ON CONFLICT(item_id) DO UPDATE SET
                           at=excluded.at, about=excluded.about, saw=excluded.saw, cover=excluded.cover, fault=excluded.fault, did=excluded.did""",
                        (item_id, db.now(), about(now), saw, now["cover"], fault, " ".join(did)))


def of_another(client, cover: str, namesakes: list[str]) -> bool:
    """Whether a picture is that of another game with the same name: the original of a remake, say."""
    try:
        have = lookup.fingerprint(Image.open(db.COVERS / cover))
        return any((lookup.fingerprint(Image.open(BytesIO(shrink(download(url, False))))) ^ have).bit_count() <= 6 for url in namesakes[:4])
    except (OSError, NoPicture, httpx.HTTPError, httpx.InvalidURL):
        return False


def lies(cover: str) -> bool:
    """Whether a picture is as wide as it is high, or wider. No poster of a game is."""
    try:
        w, h = covers.trim(Image.open(db.COVERS / cover).convert("RGB")).size
    except OSError:
        return False
    return h < w * 1.05


def sharper(client, cover: str, isbns: list[str]) -> bytes | None:
    """The same picture, only larger."""
    try:
        have = Image.open(db.COVERS / cover).convert("RGB") if cover else None
    except OSError:
        return None
    if not have or have.width >= 440:
        return None
    for url in (u for isbn in isbns for u in lookup.publisher_covers(client, isbn)):
        try:
            picture = shrink(download(url, False), book=True)
        except (NoPicture, httpx.HTTPError):
            continue
        new = Image.open(BytesIO(picture))
        if new.width >= have.width * 1.1 and (lookup.fingerprint(new) ^ lookup.fingerprint(have)).bit_count() <= 8:
            return picture
    return None


def month_ago() -> str:
    return datetime.fromtimestamp(time.time() - 30 * 86400, timezone.utc).isoformat(timespec="seconds")


def boxes_from() -> int:
    """Goes up with a new source, so that games without a box are looked for again."""
    return 4 if launchbox.ready() else 3


def box_due(me: dict) -> tuple[bool, bool]:
    """Whether to look for a game's box: once, again when the title, the console or the sources change, and every month, since collectors add more all the time. And whether it was looked for under another name before."""
    with db.session() as con:
        row = con.execute("SELECT body, at FROM lookup_cache WHERE code=?", (f"box:{me['id']}",)).fetchone()
    was, now = json.loads(row["body"])["asked"] if row else "", asked_box(me)
    other = not now.startswith("|".join(was.split("|")[:2]) + "|")
    return not row or other or not me["front"] and (was != now or row["at"] < month_ago()), bool(row) and other


def asked_box(me: dict) -> str:
    return f"{me['title']}|{me['platform']}|{boxes_from()}"


def box_art(client, me: dict, names=()) -> bytes | None:
    """The box it was sold in. Without a poster in English, the Japanese box is better than nothing."""
    picture, source = b"", ""
    for url, source in boxes.find(client, me["title"], me["platform"], not me["cover"], names):
        try:
            picture = shrink(download(url, False))
            break
        except (NoPicture, httpx.HTTPError):
            pass
        picture, source = b"", ""
    with db.session() as con:
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (f"box:{me['id']}", json.dumps({"asked": asked_box(me), "from": source}), db.now()))
    return picture


def box_list() -> None:
    """The list of boxes, once a week."""
    try:
        launchbox.refresh()
    except (lookup.SourceBusy, OSError, subprocess.SubprocessError) as e:
        problems.note("source", "LaunchBox", {"why": str(e)[:200]})


def box_all(most=40) -> None:
    """Games whose box was never looked for, or not for a month."""
    with db.session() as con:
        ids = [r[0] for r in con.execute("""SELECT i.id FROM items i JOIN libraries l ON l.id=i.library_id JOIN checks k ON k.item_id=i.id WHERE l.format='game' AND k.at<>''
                                            AND NOT EXISTS(SELECT 1 FROM lookup_cache c WHERE c.code='box:'||i.id AND json_extract(c.body,'$.asked') LIKE replace(replace(i.title,'%','_'),'\\','_')||'|'||i.platform||'|%'
                                                           AND (i.front<>'' OR c.at>? AND json_extract(c.body,'$.asked')=i.title||'|'||i.platform||'|'||?)) LIMIT ?""", (month_ago(), boxes_from(), most))]
    if ids and not _checking:
        tend_all(ids, pause=1)


_checking: dict[str, dict] = {}  # library: how far along
_one_check = threading.Lock()


def tend_all(ids: list[str], pause=0.3, step=lambda: None) -> bool:
    """False when the sources stopped answering, and the rest has to wait."""
    refused = 0
    with httpx.Client(timeout=12, headers=lookup.UA, follow_redirects=True) as client:
        for item_id in ids:
            try:
                tend(item_id, client)
                refused = 0
            except (lookup.SourceBusy, httpx.HTTPError):
                refused += 1
                if refused == 6:
                    return False
            except HTTPException:
                pass  # deleted since
            except Exception:  # one odd item must not stop the rest
                log.exception("could not check %s", item_id)
            step()
            time.sleep(pause)
    return True


def check_library(library_id: str) -> None:
    """Everything in one library that wasn't found to be right in the past week."""
    began, week = db.now(), datetime.fromtimestamp(time.time() - 7 * 86400, timezone.utc).isoformat(timespec="seconds")
    whole = False
    try:
        with _one_check:
            with db.session() as con:
                rows = con.execute(CHECKED + " WHERE i.library_id=? AND l.format IN ('print','game')", (library_id,)).fetchall()
            ids = [r["id"] for r in rows if (r["at"] or "") < week or r["about"] != about(r) or r["seen"] != r["cover"] or doubts(r)]
            state = _checking[library_id]
            state["of"] = len(ids)
            whole = tend_all(ids, step=lambda: state.update(done=state["done"] + 1))
    finally:
        with db.session() as con:
            con.execute("INSERT OR REPLACE INTO meta VALUES(?,?)", (f"checked:{library_id}", json.dumps({"began": began, "at": db.now(), "whole": whole})))
        _checking.pop(library_id, None)


@app.get("/api/libraries/{library_id}/check")
def check_state(library_id: str):
    with db.session() as con:
        library(con, library_id)
        last = con.execute("SELECT value FROM meta WHERE key=?", (f"checked:{library_id}",)).fetchone()
        pairs = twins(con)
        rows = con.execute(CHECKED + " WHERE i.library_id=? ORDER BY coalesce(nullif(i.series,''),i.title) COLLATE NOCASE, i.volume", (library_id,)).fetchall()
    last, now = json.loads(last[0]) if last else {}, _checking.get(library_id)
    return {"running": now and dict(now), "at": last.get("at", ""), "whole": last.get("whole", True),
            "left": [{"id": r["id"], "why": list(d.values()), "saw": r["saw"] or ""} for r in rows if (d := doubts(r, pairs))],
            "fixed": [{"id": r["id"], "did": r["did"].split()} for r in rows if r["did"] and (now or r["at"] >= last.get("began", ""))]}


@app.post("/api/libraries/{library_id}/check")
def check_start(library_id: str):
    with db.session() as con:
        library(con, library_id)
    if library_id not in _checking:
        _checking[library_id] = {"done": 0, "of": 0}
        threading.Thread(target=check_library, args=(library_id,), daemon=True, name="check").start()
    return check_state(library_id)


@app.post("/api/items/{item_id}/fine")
def fine(item_id: str):
    """It is right as it is, whatever the check says."""
    with db.session() as con:
        full(con, item_id)
        accept(con, item_id, doubts(con.execute(CHECKED + " WHERE i.id=?", (item_id,)).fetchone(), twins(con)))
    return {"ok": True}


def tend_new(most=30) -> None:
    """What was added lately gets the same check on its own."""
    ago = datetime.fromtimestamp(time.time() - 600, timezone.utc).isoformat(timespec="seconds")
    with db.session() as con:
        ids = [r["id"] for r in con.execute(CHECKED + """ WHERE coalesce(c.at,'')='' AND l.format IN ('print','game') AND i.needs_review=0 AND i.created_at<?
                                                         ORDER BY i.created_at DESC LIMIT ?""", (ago, most))]
    if ids and not _checking:
        tend_all(ids, pause=1)


def number_firsts(most=20) -> None:
    """Many a first volume doesn't say that it is one. Its publisher does, and then the volumes after it can be found."""
    with db.session() as con:
        some = con.execute("""SELECT i.id, i.title, i.publisher, i.library_id, b.code FROM items i JOIN libraries l ON l.id=i.library_id JOIN barcodes b ON b.item_id=i.id
                              WHERE l.format='print' AND i.volume IS NULL AND i.series='' AND i.holds='' AND i.needs_review=0 AND b.code LIKE '97%'
                              AND NOT EXISTS(SELECT 1 FROM lookup_cache c WHERE c.code='first:'||b.code) GROUP BY i.id LIMIT ?""", (most,)).fetchall()
    if not some:
        return
    with httpx.Client(timeout=30, headers=lookup.UA, follow_redirects=True) as client:
        for r in some:
            try:
                place = volumes.place_of(client, r["title"], r["publisher"], r["code"])
            except lookup.SourceBusy:
                return
            with db.session() as con:
                if place:
                    con.execute("UPDATE items SET series=?, volume=?, updated_at=? WHERE id=? AND volume IS NULL AND series=''", (spelled(con, r["library_id"], place[0]), place[1], db.now(), r["id"]))
                con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (f"first:{r['code']}", json.dumps(place), db.now()))


def numbered(con) -> dict[str, list[dict]]:
    """The volumes here, by series."""
    groups: dict[str, list[dict]] = {}
    for r in con.execute("""SELECT i.title, i.series, i.volume, i.publisher, i.creators, i.library_id, i.created_at, l.sorts,
                            (SELECT code FROM barcodes b WHERE b.item_id=i.id AND code LIKE '97%' LIMIT 1) AS isbn FROM items i JOIN libraries l ON l.id=i.library_id
                            WHERE l.format='print' AND i.volume IS NOT NULL AND i.series<>'' AND i.volume<1000"""):
        groups.setdefault(f"newer:{r['library_id']}:{db.family(r['series'])}", []).append(dict(r))
    return groups


def newer(most=25, pause=0.4) -> None:
    """Once a week for each series: which volumes came out, or are announced, after the last one here."""
    old = datetime.fromtimestamp(time.time() - 7 * 86400, timezone.utc).isoformat(timespec="seconds")
    number_firsts()
    with db.session() as con:
        groups = numbered(con)
        known = {r["code"]: r["at"] for r in con.execute("SELECT code, at FROM lookup_cache WHERE code LIKE 'newer:%'")}
    # And right away once another volume of it has come in.
    due = sorted((k for k, g in groups.items() if known.get(k, "") < max(old, max(i["created_at"] for i in g))), key=lambda k: known.get(k, ""))[:most]
    with httpx.Client(timeout=15, headers=lookup.UA, follow_redirects=True) as client:
        for k in due:
            if not look_for_more(client, k, groups[k], pause):
                return


def look_for_more(client, k: str, mine: list[dict], pause=0.4) -> bool:
    """One series. False when a source was too busy: then what is known stays, never less than before, and it is asked again tomorrow."""
    said, partly, at = [], False, db.now()
    try:
        found = volumes.later(client, mine, mine[0]["sorts"].split() or ["manga", "light_novel", "book", "art_book"], pause=pause, said=said)
    except volumes.Partly as e:
        found, partly, at = e.found, True, datetime.fromtimestamp(time.time() - 6 * 86400, timezone.utc).isoformat(timespec="seconds")
    try:
        seen = None if partly else volumes.second_look(client, mine, said)
    except lookup.SourceBusy:
        seen = None  # the last look still stands
    with db.session() as con:
        row = con.execute("SELECT body FROM lookup_cache WHERE code=?", (k,)).fetchone()
        before = {v["volume"]: v for v in json.loads(row["body"])} if row else {}
        now = {v["volume"]: v for v in found}
        if partly:
            found = [v for _, v in sorted((before | now).items())]
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (k, json.dumps(found), at))
        if seen:
            seen |= {"from": " and ".join(said), "gone": [v for n, v in before.items() if n not in now and v["released"] and v["released"] <= at[:10]]}
            con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (k.replace("newer:", "seen:", 1), json.dumps(seen), at))
    return not partly


# What the person says of a series' volumes -----------------------------------------------------------------------------------

DAY = r"^(\d{4}(-\d\d(-\d\d)?)?)?$"


class OwnIn(BaseModel):
    released: str = Field("", pattern=DAY)
    isbn: str = Field("", max_length=20)
    source: str = Field("", max_length=60)  # whose word this was, when it was taken over from somebody


class RulingIn(BaseModel):
    library_id: str
    series: str = Field(min_length=1, max_length=300)
    last: int | None = Field(None, gt=0, lt=1000)  # the last one that is out
    ended: bool = False  # and no more will come
    never: list[int] = Field([], max_length=1000)  # not real books
    own: dict[int, OwnIn] = Field({}, max_length=1000)
    right: list[str] = Field([], max_length=50)  # doubts that turned out to be nothing


class SeriesIn(BaseModel):
    library_id: str
    series: str = Field(min_length=1, max_length=300)


_looking: set[str] = set()


def one_series(con, library_id: str, name: str) -> dict:
    found = lists.series(con, library_id, name)
    if not found:
        raise HTTPException(404, "There is no series with numbers by that name here")
    return found[0] | {"looking": f"newer:{library_id}:{found[0]['family']}" in _looking}


@app.get("/api/volumes")
def volume_lists(library_id="", series=""):
    """One series, or all of them with the ones to look at first."""
    with db.session() as con:
        return one_series(con, library_id, series) if series else {"series": lists.series(con)}


@app.put("/api/volumes")
def volumes_rule(body: RulingIn, later: BackgroundTasks):
    """The whole of what the person says, in place of what they said before."""
    new, own = body.model_dump(exclude={"library_id", "series"}), {}
    with db.session() as con:
        library(con, body.library_id)
        for n, v in new["own"].items():
            if v["isbn"]:
                code = codes.normalize(v["isbn"])
                if not codes.is_isbn(code):
                    raise HTTPException(422, "That isn't the number of a book. It has 13 digits and starts with 978 or 979.")
                v["isbn"] = code
                if not v["released"] and (about := lookup.by_code(con, code)[0]) and re.fullmatch(DAY, about.get("released") or ""):
                    v["released"] = about["released"]
            own[str(n)] = {k: x for k, x in v.items() if x}
        lists.rule(con, body.library_id, body.series, new | {"own": own, "never": sorted({*new["never"]} - {*new["own"]})})
        later.add_task(preview_covers)
        return one_series(con, body.library_id, body.series)


@app.post("/api/volumes/look")
def volumes_look(body: SeriesIn):
    """Ask every source again, now. It can take a minute, so ask how it goes with GET."""
    k = f"newer:{body.library_id}:{db.family(body.series)}"
    with db.session() as con:
        mine = numbered(con).get(k)
        one_series(con, body.library_id, body.series)

    def work():
        try:
            with httpx.Client(timeout=15, headers=lookup.UA, follow_redirects=True) as client:
                look_for_more(client, k, mine)
        finally:
            _looking.discard(k)
    if mine and k not in _looking:
        _looking.add(k)
        threading.Thread(target=work, daemon=True).start()
    with db.session() as con:
        return one_series(con, body.library_id, body.series)


_one_preview = threading.Lock()


def preview_covers(most=60, pause=0.5) -> None:
    """The covers of volumes that aren't here, for the shopping list and the releases. A volume gets its own or none. Before the day, publishers show
    nothing, the Japanese cover or one marked as not final, so those are looked at again until it has been out for a while."""
    if not _one_preview.acquire(blocking=False):
        return
    try:
        since = date.fromtimestamp(time.time() - 100 * 86400).isoformat()
        ago = lambda days: datetime.fromtimestamp(time.time() - days * 86400, timezone.utc).isoformat(timespec="seconds")
        old, week, settled = ago(3), ago(7), ago(60)[:10]
        out: dict[tuple, str] = {}
        with db.session() as con:
            want = {(w["library_id"], w["family"], w["volume"]): "" for w in wanted(con)}
            for (home, name), found in lists.newer(con).items():
                for v in found:
                    key = (home, name, v["volume"])
                    if key in want or v["released"] >= since:
                        want[key], out[key] = v["isbn"], v["released"]
            groups: dict[tuple, list] = {}
            for r in con.execute("""SELECT i.*, l.sorts, (SELECT code FROM barcodes b WHERE b.item_id=i.id AND code LIKE '97%' LIMIT 1) AS isbn
                                    FROM items i JOIN libraries l ON l.id=i.library_id WHERE l.format='print' AND i.volume IS NOT NULL AND i.holds=''"""):
                groups.setdefault((r["library_id"], db.family(r["series"] or r["title"])), []).append(dict(r))
            known = {(r["library_id"], r["family"], r["volume"]): r for r in con.execute("SELECT * FROM previews")}
            gone = [k for k in known if k not in want or any(i["volume"] == k[2] for i in groups.get(k[:2], ()))]
            con.executemany("DELETE FROM previews WHERE library_id=? AND family=? AND volume=?", gone)
            for k in gone:
                drop(con, known[k]["cover"])
        def waits(k: tuple) -> bool:
            """Nothing is known yet, its number is new, or what is known may get better."""
            if (r := known.get(k)) is None or want[k] and r["isbn"] != want[k]:
                return True
            return r["at"] < old if not r["cover"] else r["at"] < week and bool(out.get(k)) and out[k] > settled
        due = sorted((k for k in want if k not in gone and groups.get(k[:2]) and waits(k)), key=lambda k: bool(known.get(k) and known[k]["cover"]))[:most]
        with httpx.Client(timeout=20, headers=lookup.UA, follow_redirects=True) as client:
            for key in due:
                mine, n, name = groups[key[:2]], key[2], ""
                kinds = mine[0]["sorts"].split() or ["manga", "light_novel", "book", "art_book"]
                try:
                    isbns = [want[key]] if want[key] else volumes.numbers(client, mine, kinds, n)
                    me = {**mine[0], "title": f"{mine[0]['series'] or mine[0]['title']}, Vol. {n}", "subtitle": "", "volume": float(n), "cover": ""}
                    picture, _ = better_cover(client, me, isbns, kinds[0])
                except lookup.SourceBusy:
                    return
                if picture:
                    img = Image.open(BytesIO(picture))
                    mark = lookup.fingerprint(img)
                    others = [i["cover"] for i in mine if i["cover"] and (db.COVERS / i["cover"]).is_file()]
                    # A square is an audiobook. The very same picture as another volume's is a stand-in.
                    if 1.2 < img.height / img.width < 1.8 and all((mark ^ lookup.fingerprint(Image.open(db.COVERS / o))).bit_count() > 1 for o in others):
                        name = store(picture)
                had = known[key]["cover"] if key in known else ""
                with db.session() as con:
                    con.execute("INSERT OR REPLACE INTO previews VALUES(?,?,?,?,?,?)", (*key, name or had, db.now(), want[key]))
                    if name and name != had:
                        drop(con, had)
                time.sleep(pause)
    finally:
        _one_preview.release()


def guess(code: str) -> str:
    if codes.is_card(code):
        return "mtg" if code.startswith("mtg:") else "pokemon"
    return "book" if codes.is_isbn(code) else "game"


def fill(item_id: str) -> tuple[bool, bool]:
    """Look an unknown item up again. Returns (found, was_busy). Never touches one the person has filled in."""
    with db.session() as con:
        code = con.execute("SELECT code FROM barcodes b JOIN items i ON i.id=b.item_id WHERE item_id=? AND needs_review=1", (item_id,)).fetchone()
        details, busy = lookup.by_code(con, code["code"]) if code else (None, False)
        if details:
            cols = {k: v for k, v in details.items() if k in ITEM_FIELDS | {"source"} and v is not None}
            cols |= {"needs_review": 0, "updated_at": db.now()}
            # It may have been put in a library by guesswork. If so, now it can go to the right one.
            if full(con, item_id)["library_id"] == route(con, guess(code["code"]))["id"]:
                cols["library_id"] = home_for(con, details)["id"]
            con.execute(f"UPDATE items SET {','.join(f'{k}=?' for k in cols)} WHERE id=? AND needs_review=1", [*cols.values(), item_id])
    if details:
        save_cover(item_id)
    return bool(details), busy


@app.post("/api/items/{item_id}/retry")
def retry(item_id: str):
    found, busy = fill(item_id)
    if not found:
        raise HTTPException(503 if busy else 404, "The lookup service is busy. It will be tried again on its own."
                            if busy else "Still no match for that barcode")
    return item(item_id)


def enrich(pause=1.5) -> None:
    """Give imported or typed items the cover and details they came without, a few hundred an hour at most."""
    with db.session() as con:
        books = con.execute(
            """SELECT i.id, min(b.code) code FROM items i JOIN barcodes b ON b.item_id=i.id
               WHERE cover='' AND cover_url='' AND needs_review=0 AND (b.code LIKE '97%' OR b.code LIKE 'mtg:%' OR b.code LIKE 'pkm:%')
               AND NOT EXISTS(SELECT 1 FROM lookup_cache c WHERE c.code=b.code) GROUP BY i.id LIMIT 400""").fetchall()
        bare_games = con.execute(
            """SELECT i.id FROM items i JOIN libraries l ON l.id=i.library_id AND l.format='game'
               WHERE cover='' AND cover_url='' AND needs_review=0
               AND NOT EXISTS(SELECT 1 FROM checks c WHERE c.item_id=i.id AND c.at>?) LIMIT 400""", (month_ago(),)).fetchall()
    for row in books:
        with db.session() as con:
            details, _ = lookup.by_code(con, row["code"])
            if details:
                fill_blanks(con, row["id"], details)
        if details:
            save_cover(row["id"])
        time.sleep(pause)
    with db.session() as con:
        bare = con.execute("""SELECT i.id, min(b.code) code FROM items i JOIN barcodes b ON b.item_id=i.id WHERE cover='' AND cover_url='' AND needs_review=0
                              AND b.code LIKE '97%' AND NOT EXISTS(SELECT 1 FROM lookup_cache c WHERE c.code='cover:'||b.code) GROUP BY i.id LIMIT 400""").fetchall()
    with httpx.Client(timeout=12, headers=lookup.UA, follow_redirects=True) as client:
        for row in bare:
            try:
                url = lookup.isbn_cover(client, row["code"])
            except lookup.SourceBusy:
                break
            with db.session() as con:
                con.execute("UPDATE items SET cover_url=? WHERE id=? AND cover=''", (url, row["id"]))
                con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (f"cover:{row['code']}", json.dumps(url), db.now()))
            save_cover(row["id"])
            time.sleep(pause / 3)
    if not keys.status()["igdb"]["on"]:
        return
    tend_all([r["id"] for r in bare_games], pause=pause)


def catch_up(pause=12.0) -> None:
    """Finish what a busy service or bad connection left undone. The free game lookup allows
    6 a minute and 100 a day, so a big scanning session completes itself over the next days."""
    with db.session() as con:
        unknown = [r[0] for r in con.execute(
            """SELECT i.id FROM items i JOIN barcodes b ON b.item_id=i.id WHERE needs_review=1 AND source=''
               AND NOT EXISTS(SELECT 1 FROM lookup_cache c WHERE c.code=b.code) ORDER BY i.created_at""")]
        bare = [r[0] for r in con.execute("SELECT id FROM items WHERE cover='' AND cover_url<>'' LIMIT 50")]
    for item_id in bare:
        save_cover(item_id)
    for item_id in unknown:
        try:
            if fill(item_id)[1]:
                break
        except Exception:
            log.exception("could not look up %s", item_id)
        time.sleep(pause)


def finish_cards(codes_: list[str]) -> None:
    """Pictures and details for cards added in bulk. If this is cut short, enrich picks up what is left."""
    try:
        with httpx.Client(timeout=20, headers=lookup.UA, follow_redirects=True) as client:
            details = lookup.cards(client, codes_)
    except (lookup.SourceBusy, httpx.HTTPError):
        return
    with db.session() as con:
        ids = [(row["item_id"], found) for code, found in details.items()
               if (row := con.execute("SELECT item_id FROM barcodes WHERE code=?", (code,)).fetchone())]
        for item_id, found in ids:
            fill_blanks(con, item_id, found)
    with ThreadPoolExecutor(4) as several:
        list(several.map(save_cover, [item_id for item_id, _ in ids]))


def refresh_cards() -> None:
    """Keep the card list current, but only for games somebody here collects."""
    with db.session() as con:
        kinds = {k for lib in libraries(con) for k in lib["sorts"]}
    for game, kind in cards.GAMES.items():
        if kind in kinds:
            try:
                cards.refresh(game)
            except Exception:
                log.exception("could not refresh the %s card list", game)


def console_photos(most=60, pause=1.0) -> None:
    """A console without a picture gets the photo of its model, once. Another one can be picked, or taken."""
    with db.session() as con:
        bare = con.execute("""SELECT i.id, i.title, i.platform, l.sorts FROM items i JOIN libraries l ON l.id=i.library_id WHERE l.format='hardware' AND i.cover='' AND i.cover_url=''
                              AND NOT EXISTS(SELECT 1 FROM lookup_cache c WHERE c.code='photo:'||i.id||i.title) LIMIT ?""", (most,)).fetchall()
        for r in bare:
            con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,'null',?)", (f"photo:{r['id']}{r['title']}", db.now()))
            if "console" in r["sorts"].split() and gear.plainly(r["title"]) and (url := gear.photo(r["title"], r["platform"])):
                con.execute("UPDATE items SET cover_url=?, updated_at=? WHERE id=?", (url, db.now(), r["id"]))
    for r in bare:
        save_cover(r["id"])
        time.sleep(pause)


def set_faces(most=40, pause=0.3) -> None:
    """A picture for each card set: a Pokémon set has a logo. For a Magic set, the art of the rarest card here."""
    with db.session() as con:
        groups: dict[tuple, list] = {}
        for r in con.execute("""SELECT i.series, i.tags, i.library_id, b.code FROM items i JOIN libraries l ON l.id=i.library_id JOIN barcodes b ON b.item_id=i.id
                                WHERE l.format='card' AND i.series<>'' AND i.number<>''"""):
            groups.setdefault((r["library_id"], db.family(r["series"])), []).append(r)
        known = {(r["library_id"], r["family"]) for r in con.execute("SELECT library_id, family FROM faces")}
        boxed = {c[0] for d in decks.kept(con) for c in d["cards"]}
    rank = {"mythic": 0, "rare": 1, "uncommon": 2, "common": 3}
    with httpx.Client(timeout=15, headers=lookup.UA, follow_redirects=True) as client:
        for key in [k for k in groups if k not in known][:most]:
            # A card from no deck, if there is one, or the set would look just like a deck.
            loose = [r for r in groups[key] if ":".join(r["code"].split(":")[:3]) not in boxed]
            card, name = min(loose or groups[key], key=lambda r: rank.get((r["tags"] or "").lower(), 4)), ""
            game, set_id, number, _ = codes.split_card(card["code"])
            try:
                if game == "pkm":
                    logo = (lookup._get(client, f"https://api.tcgdex.net/v2/en/sets/{lookup.quote(set_id)}") or {}).get("logo")
                    url, kind = f"{logo}.webp" if logo else "", "logo"
                else:
                    c = lookup._get(client, f"https://api.scryfall.com/cards/{lookup.quote(set_id)}/{lookup.quote(number)}") or {}
                    url, kind = ((c if c.get("image_uris") else (c.get("card_faces") or [{}])[0]).get("image_uris") or {}).get("art_crop", ""), "photo"
                name = store(shrink(download(url, False), wide=kind)) if url else ""
            except (lookup.SourceBusy, httpx.HTTPError):
                return
            except (NoPicture, httpx.InvalidURL):
                pass
            with db.session() as con:
                con.execute("INSERT OR REPLACE INTO faces VALUES(?,?,?)", (*key, name))
            time.sleep(pause)


# Decks sold ready to play ----------------------------------------------------------------------------------------------------

class DeckIn(BaseModel):
    library_id: str
    file: str = Field(max_length=200)
    add: bool = False  # and put the cards in it that aren't here yet in the library


def keep_deck(client, library_id: str, d: dict, inside: dict) -> None:
    cover = ""
    try:
        cover = store(shrink(download(inside["picture"], False), wide="photo")) if inside["picture"] else ""
    except (NoPicture, httpx.HTTPError):
        pass
    with db.session() as con:
        con.execute("INSERT OR REPLACE INTO decks(library_id, file, name, about, credit, cover, cards) VALUES(?,?,?,?,?,?,?)",
                    (library_id, d["file"], d["name"], d["about"], inside["credit"], cover, json.dumps(inside["cards"])))


def spot_decks(pause=1.0) -> None:
    """Find the decks a pile of cards came in: nearly every card of one is here, in exactly the printing that is in the box."""
    with db.session() as con:
        homes = [lib["id"] for lib in libraries(con) if lib["format"] == "card" and "mtg" in lib["sorts"]]
        have, shiny = {h: decks.owned(con, h) for h in homes}, {h: decks.owned(con, h, foil=True) for h in homes}
        stamp = {h: str(sum(have[h].values())) for h in homes}
        seen = {r["code"]: json.loads(r["body"]) for r in con.execute("SELECT code, body FROM lookup_cache WHERE code LIKE 'spotted:%'")}
        known = {(r["library_id"], r["file"]): json.loads(r["cards"]) for r in con.execute("SELECT library_id, file, cards FROM decks")}
    due = [h for h in homes if have[h] and seen.get(f"spotted:{h}") != stamp[h]]
    if not due:
        return
    with httpx.Client(timeout=60, headers=lookup.UA, follow_redirects=True) as client:
        with db.session() as con:
            every = decks.listing(con, client)
        for h in due:
            sets, likely = Counter(), []
            for code, n in have[h].items():
                sets[code.split(":")[1]] += n
            for d in every:
                if sets[d["set"]] >= 15 and (h, d["file"]) not in known:
                    inside = decks.fetch(client, d["file"])
                    if inside and len(inside["cards"]) > 10 and decks.share(inside["cards"], have[h]) >= .85:
                        # A collector's edition has the same cards, all of them foil. What the foils here say decides between the two.
                        likely.append((abs(inside["foil"] - decks.share(inside["cards"], shiny[h])), len(likely), d, inside))
                    time.sleep(pause)
            left = have[h].copy()
            for (home, _), cards_ in known.items():
                left -= Counter({code: n for code, _, n in cards_ if home == h})
            for _, _, d, inside in sorted(likely):
                if decks.share(inside["cards"], left) >= .85:  # each card is in one box only
                    left -= Counter({code: n for code, _, n in inside["cards"]})
                    keep_deck(client, h, d, inside)
            with db.session() as con:
                con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (f"spotted:{h}", json.dumps(stamp[h]), db.now()))


@app.get("/api/decks")
def deck_list(library_id: str):
    """Every deck there is to choose from. The ones from sets that are here come first."""
    with db.session() as con, httpx.Client(timeout=30, headers=lookup.UA, follow_redirects=True) as client:
        library(con, library_id)
        try:
            every = decks.listing(con, client)
        except lookup.SourceBusy as e:
            raise HTTPException(503, str(e)) from e
        mine = {c.split(":")[1] for c in decks.owned(con, library_id)}
        have = {r["file"] for r in con.execute("SELECT file FROM decks WHERE library_id=? AND gone=0", (library_id,))}
    return {"decks": sorted((d for d in every if d["file"] not in have), key=lambda d: d["set"] not in mine)}


@app.post("/api/decks")
def deck_add(body: DeckIn, later: BackgroundTasks):
    with httpx.Client(timeout=60, headers=lookup.UA, follow_redirects=True) as client:
        with db.session() as con:
            library(con, body.library_id)
        try:
            with db.session() as con:
                d = next((d for d in decks.listing(con, client) if d["file"] == body.file), None)
            inside = decks.fetch(client, body.file) if d else None
        except lookup.SourceBusy as e:
            raise HTTPException(503, str(e)) from e
        if not inside:
            raise HTTPException(404, "There is no such deck")
        keep_deck(client, body.library_id, d, inside)
    added = 0
    if body.add:
        with db.session() as con:
            have = decks.owned(con, body.library_id)
        lacking = [CardIn(code=code, count=n - have[code]) for code, _, n in inside["cards"] if n > have[code]]
        if lacking:
            done = cards_add(CardsIn(id=db.new_id(), library=body.library_id, cards=lacking), later)
            if isinstance(done, Response):
                raise HTTPException(503, "The deck is in, but your server is still getting the list of cards. Add its cards in a few minutes.")
            added = done["added"]
    with db.session() as con:
        return {"decks": decks.kept(con), "added": added}


@app.delete("/api/decks")
def deck_remove(library_id: str, file: str):
    """Its cards stay. They go back to being sorted by set."""
    with db.session() as con:
        con.execute("UPDATE decks SET gone=1 WHERE library_id=? AND file=?", (library_id, file))
        return {"decks": decks.kept(con)}


def catch_up_loop() -> None:
    first = True
    while True:
        time.sleep(60 if first else 900)
        first = False
        for job in (catch_up, console_photos, enrich, refresh_cards, spot_decks, set_faces, tend_new, box_list, box_all, newer, dress_wants, preview_covers, soon.look, steam_now):
            try:
                job()
            except Exception:  # one failing source must not stop the others
                log.exception("%s failed, will try again", job.__name__)


@app.get("/api/signin")
def signin_state(request: Request):
    """Whether there is a sign-in yet, and whether making one takes the recovery key."""
    ready = signin.ready()
    return {"ready": ready, "key": ready or not signin.is_owner(request.headers.get("tailscale-user-login", ""))}


@app.post("/api/setup")
def set_up(body: SetUp, request: Request):
    return signin.set_up(body.key, body.username, body.password, body.device, signin.is_owner(request.headers.get("tailscale-user-login", "")))


@app.post("/api/signin")
def sign_in(body: SignIn):
    return signin.sign_in(body.username, body.password, body.device)


@app.post("/api/signin/wait")
def signin_wait(body: dict[str, str]):
    return signin.poll(body.get("ask", ""))


@app.get("/api/devices/asking")
def device_asking():
    return {"asking": signin.waiting()}


class Answer(BaseModel):
    id: str
    number: int | None = None  # none means "that isn't me"


@app.post("/api/devices/asking")
def device_answer(body: Answer):
    return {"let_in": signin.answer(body.id, body.number)}


@app.get("/api/devices")
def device_list(request: Request):
    return signin.devices(request.state.me)


@app.delete("/api/devices/{device}")
def device_sign_out(device: str, request: Request):
    signin.sign_out(request.state.me if device == "this" else device)
    return {"ok": True}


@app.post("/api/password")
def password(body: NewPassword, request: Request):
    signin.change(request.state.me, body.current, body.new)
    return {"ok": True}


@app.post("/api/log")
def keep_log(body: LogIn):
    """What the phone noticed. Sending it twice keeps it once."""
    if problems.ON:
        problems.add([e.model_dump() | {"at": e.at.astimezone(timezone.utc).isoformat(timespec="seconds")} for e in body.events], body.version)
    return {"on": problems.ON}


@app.get("/api/search")
def search(q: str, library_id: str = ""):
    """Without a library, each book comes with the one it would go to."""
    with db.session() as con:
        try:
            if library_id:
                return {"results": lookup.by_title(con, q, hint(library(con, library_id)))}
            return {"results": [r | {"library_id": home_for(con, r)["id"]} for r in lookup.by_title(con, q)]}
        except lookup.SourceBusy as e:
            raise HTTPException(503, str(e)) from e


def game_of(game: str) -> str:
    if game not in cards.GAMES:
        raise HTTPException(422, "game must be mtg or pkm")
    return game


@app.get("/api/cards/index")
def card_index(game: str, later: BackgroundTasks, have=""):
    """Every card, for the phone to keep. Empty when the phone already has this version."""
    if not (v := cards.version(game_of(game))):
        later.add_task(cards.refresh, game)
        return JSONResponse({"detail": "Your server is getting the list of cards. Try again in a minute."}, 503, background=later)
    if have == v:
        return Response(status_code=204)
    return FileResponse(cards.index_file(game), media_type="text/plain; charset=utf-8", headers={"Content-Encoding": "gzip", "X-Version": v})


@app.get("/api/cards/picture")
def card_picture(code: str):
    code = codes.normalize(code)
    url = cards.picture(code) if codes.is_card(code) else ""
    if not url:
        raise HTTPException(404)
    try:
        data = download(url, False)
    except NoPicture as e:
        raise HTTPException(404) from e
    except httpx.HTTPError as e:
        raise HTTPException(503, "The picture source is busy") from e
    return Response(data, media_type="image/webp" if url.endswith(".webp") else "image/jpeg", headers={"Cache-Control": "private, max-age=2592000"})


@app.post("/api/cards/read")
def cards_read(body: ListIn):
    if not cards.version(game_of(body.game)):
        raise HTTPException(503, "Your server is still getting the list of cards. Try again in a few minutes.")
    try:
        return cards.read_list(body.text, body.game)
    except csv.Error as e:
        raise HTTPException(422, "That file could not be read as a list of cards") from e


@app.post("/api/cards/add")
def cards_add(body: CardsIn, later: BackgroundTasks):
    """Add a stack in one go. A card already owned gets more copies."""
    if bad := {c.condition for c in body.cards} - set(db.COMPLETENESS):
        raise HTTPException(422, f"unknown condition: {bad.pop()}")
    if waiting := [g for g in {c.code[:3] for c in body.cards} & cards.GAMES.keys() if not cards.version(g)]:
        later.add_task(cards.refresh, waiting[0])
        return JSONResponse({"detail": "Your server is getting the list of cards. They will be added in a few minutes."}, 503, background=later)
    on = body.on.isoformat() if body.on else date.today().isoformat()
    added, new, unknown = 0, [], []
    known = cards.open_db()
    try:
        with db.session() as con:
            con.execute("BEGIN IMMEDIATE")
            if done := con.execute("SELECT value FROM meta WHERE key=?", (f"batch:{body.id}",)).fetchone():
                return {k: v for k, v in json.loads(done[0]).items() if k != "at"}
            chosen = next((x for x in libraries(con) if x["id"] == body.library), None)
            for c in body.cards:
                code = codes.normalize(c.code)
                hit = con.execute("SELECT item_id FROM barcodes WHERE code=?", (code,)).fetchone() if code else None
                details = None if hit or not codes.is_card(code) else cards.find(known, code)
                if not hit and not details:
                    unknown.append(c.code)
                    continue
                left = c.count
                if hit:
                    item_id = hit["item_id"]
                else:
                    item_id = insert(con, details, (chosen or home_for(con, details))["id"], code, on, completeness=c.condition)
                    new.append(code)
                    left -= 1
                for _ in range(left):
                    add_copy(con, item_id, on, completeness=c.condition)
                added += c.count
            answer = {"added": added, "unknown": unknown}
            # Remembered long enough for any phone to come back online and ask again.
            con.execute("DELETE FROM meta WHERE key LIKE 'batch:%' AND json_extract(value,'$.at') < date('now','-180 days')")
            con.execute("INSERT INTO meta VALUES(?,?)", (f"batch:{body.id}", json.dumps(answer | {"at": date.today().isoformat()})))
    finally:
        known.close()
    if new:
        later.add_task(finish_cards, new)
    return answer


@app.get("/api/cardsets")
def cardsets(game: str):
    game_of(game)
    with db.session() as con:
        try:
            return {"sets": lookup.card_sets(con, game)}
        except lookup.SourceBusy as e:
            raise HTTPException(503, str(e)) from e


@app.post("/api/items/move")
def move(body: MoveIn):
    with db.session() as con:
        library(con, body.library_id)
        con.executemany("UPDATE items SET library_id=?, updated_at=? WHERE id=?",
                        [(body.library_id, db.now(), i) for i in with_boxes(con, body.ids)])
    return {"moved": len(body.ids)}


# Box sets: one barcode, several volumes. Each volume is an item of its own that knows its box, so counting, reading and missing volumes just work.

BOX = re.compile(r"\bbox(?:ed)? set\b|\bbox$", re.I)
INSIDE = re.compile(r"\bvol(?:ume)?s?\b\.?\s*(\d{1,3})\s*(?:-|–|—|to|through)\s*(\d{1,3})\b", re.I)


def boxed_series(title: str) -> str:
    """'Solo Leveling, Vol. 1 - 5 B&N Exclusive Comic Box Set' is a box of Solo Leveling."""
    return re.split(r"[\s,:(–-]*(?:\bvol(?:ume)?s?\b|\b(?:the )?(?:complete|official)?\s*(?:manga|comic|light novel|series)?\s*box(?:ed)? set\b)", title, maxsplit=1, flags=re.I)[0].strip() or title


def unpack(con, item_id: str, first=0, last=0, series="") -> list[str]:
    """Fill a box with its volumes, by what the title says unless told. Returns the new ones. Run again, it only changes what differs."""
    me = full(con, item_id)
    if not last:
        said = INSIDE.search(me["title"])
        if me["box"] or library(con, me["library_id"])["format"] != "print" or not BOX.search(me["title"]) or not said:
            return []
        first, last = int(said[1]), int(said[2])
    if not 0 < first <= last or last - first >= 200:
        raise HTTPException(422, "Give the first and the last volume")
    series = spelled(con, me["library_id"], series.strip() or me["series"] or boxed_series(me["title"]))
    have = {r["volume"]: r["id"] for r in con.execute("SELECT id, volume FROM items WHERE box=?", (item_id,))}
    con.execute("UPDATE items SET holds=?, series=?, volume=NULL, needs_review=0, updated_at=? WHERE id=?", (f"{first}-{last}", series, db.now(), item_id))
    con.executemany("DELETE FROM items WHERE id=?", [(i,) for v, i in have.items() if not first <= (v or 0) <= last])
    con.execute("UPDATE items SET series=?, title=? || CAST(volume AS INTEGER), updated_at=? WHERE box=? AND series<>?", (series, f"{series}, Vol. ", db.now(), item_id, series))
    new, copy = [], me["copies"][0] if me["copies"] else {}
    for n in range(first, last + 1):
        if n not in have:
            new.append(insert(con, {k: me[k] for k in ("creators", "publisher", "language")} | dict(title=f"{series}, Vol. {n}", series=series, volume=n, source="Box set"),
                              me["library_id"], "", copy.get("acquired_on"), location=copy.get("location")))
    con.executemany("UPDATE items SET box=? WHERE id=?", [(item_id, i) for i in new])
    return new


def dress(ids: list[str]) -> None:
    """Covers for the volumes of a box: each its own where there is one, else the box's. Goes on by itself."""
    def work():
        tend_all(ids)
        with db.session() as con:
            for i in ids:
                con.execute("UPDATE items SET cover=(SELECT cover FROM items p WHERE p.id=items.box), updated_at=? WHERE id=? AND cover='' AND box IN (SELECT id FROM items WHERE cover<>'')", (db.now(), i))
    if ids:
        threading.Thread(target=work, daemon=True, name="box").start()


def with_boxes(con, ids: list[str]) -> list[str]:
    """A box goes where its volumes go, once all of them do, and the other way round."""
    ids = set(ids)
    for r in con.execute("SELECT box, group_concat(id,' ') AS inside FROM items WHERE box<>'' GROUP BY box").fetchall():
        inside = set(r["inside"].split())
        if r["box"] in ids:
            ids |= inside
        elif inside <= ids:
            ids.add(r["box"])
    return list(ids)


class BoxIn(BaseModel):
    first: int = 0
    last: int = 0  # 0: it isn't a box set after all
    series: str = Field("", max_length=300)


@app.post("/api/items/{item_id}/box")
def box(item_id: str, body: BoxIn):
    with db.session() as con:
        if full(con, item_id)["box"]:
            raise HTTPException(422, "This is a volume from a box set, not the box")
        if body.last:
            new = unpack(con, item_id, body.first, body.last, body.series)
        else:
            new = []
            con.execute("DELETE FROM items WHERE box=?", (item_id,))
            con.execute("UPDATE items SET holds='', updated_at=? WHERE id=?", (db.now(), item_id))
    dress(new)
    return item(item_id)


# Volumes to buy --------------------------------------------------------------------------------------------------------------

class WantIn(BaseModel):
    library_id: str
    series: str = Field(min_length=1, max_length=300)
    volume: int = Field(ge=0, lt=10000)  # none for a game, or a book on its own
    platform: str = Field("", max_length=60)
    cover: str = Field("", pattern=r"^(up-[0-9a-f]{14}\.jpg)?$")  # of something that isn't in the library, as the list of releases has it
    cover_url: str = Field("", max_length=1000)  # or as the search by name has it
    released: str = Field("", pattern=r"^(\d{4}(-\d\d(-\d\d)?)?)?$")
    due: str | None = Field(None, pattern=r"^(\d{4}-\d\d-\d\d)?$")  # when it should arrive, and where it was ordered. Left alone when not sent
    note: str | None = Field(None, max_length=120)
    state: Literal["", "want", "ordered"]


@app.put("/api/wants")
def want(body: WantIn, later: BackgroundTasks):
    """On the list, ordered, or neither. Sending it twice changes nothing, so the phone can do this with no signal."""
    with db.session() as con:
        library(con, body.library_id)
        key = (body.library_id, db.family(f"{body.series} {body.platform}" if body.platform else body.series), body.volume)
        was = con.execute("SELECT * FROM wants WHERE library_id=? AND family=? AND volume=?", key).fetchone()
        had = lambda k, new: new if new or not was or new == "" and k in ("due", "note") else was[k]
        con.execute("DELETE FROM wants WHERE library_id=? AND family=? AND volume=?", key)
        if body.state:
            con.execute("INSERT INTO wants(library_id, family, volume, series, state, at, platform, cover, released, due, note) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                        (*key, body.series, body.state, was["at"] if was else db.now(), body.platform, had("cover", body.cover), had("released", body.released),
                         had("due", body.due) or "", (had("note", body.note) or "").strip()))
            if body.cover_url:
                later.add_task(want_cover, key, body.cover_url)
            later.add_task(dress_wants)
            later.add_task(preview_covers)
        elif was:
            con.commit()
            drop(con, was["cover"])
        return {"wants": wanted(con)}


def wanted(con) -> list[dict]:
    """What is still wanted. Whatever has come in since is taken off."""
    rows = [dict(r) for r in con.execute("SELECT library_id, family, volume, series, state, platform, cover, released, due, note, at FROM wants ORDER BY series COLLATE NOCASE, volume")]
    if not rows:
        return []
    here = {(r["library_id"], db.family(r["name"]), int(r["volume"]))
            for r in con.execute("SELECT library_id, coalesce(nullif(series,''),title) AS name, volume FROM items WHERE volume IS NOT NULL")}
    new: dict[tuple, str] = {}  # a game or a single book, and when the last of that name came in. One that was here before is another edition
    if any(not r["volume"] for r in rows):
        for r in con.execute("SELECT i.library_id, i.title, i.platform, i.created_at, l.format FROM items i JOIN libraries l ON l.id=i.library_id WHERE i.volume IS NULL AND l.format<>'card'"):
            k = one_thing(r["library_id"], r["title"], r["platform"], r["format"])
            new[k] = max(new.get(k, ""), r["created_at"])
    formats = {r["id"]: r["format"] for r in con.execute("SELECT id, format FROM libraries")}
    def came(r: dict) -> bool:
        if r["volume"]:
            return (r["library_id"], r["family"], r["volume"]) in here
        return new.get(one_thing(r["library_id"], r["series"], r["platform"], formats[r["library_id"]]), "") >= r["at"]
    in_ = [r for r in rows if came(r)]
    con.executemany("DELETE FROM wants WHERE library_id=? AND family=? AND volume=?", [(r["library_id"], r["family"], r["volume"]) for r in in_])
    if in_:
        con.commit()
        for r in in_:
            drop(con, r["cover"])
    return [r for r in rows if r not in in_]


def one_thing(home: str, title: str, platform: str, kind: str) -> tuple:
    """What a game or a single book is told by. The box may well say another edition than the shop did."""
    return home, games.key(games.names(title)[-1]) if kind == "game" else db.family(title), platform.casefold()


def want_cover(key: tuple, url: str) -> None:
    """Keep the picture that came with the search."""
    try:
        name = store(shrink(download(url, False)))
    except (NoPicture, httpx.HTTPError, httpx.InvalidURL):
        return
    with db.session() as con:
        done = con.execute("UPDATE wants SET cover=? WHERE library_id=? AND family=? AND volume=? AND cover=''", (name, *key)).rowcount
        con.commit()
        if not done:
            drop(con, name)


_dressing = threading.Lock()


def dress_wants(pause=0.5) -> None:
    """The cover of a game on the list that was added by name, and the day it comes out, which moves more often than not."""
    if not keys.status()["igdb"]["on"] or not _dressing.acquire(blocking=False):
        return
    try:
        ago = lambda days: datetime.fromtimestamp(time.time() - days * 86400, timezone.utc).isoformat(timespec="seconds")
        today = date.today().isoformat()
        with db.session() as con:
            due = [dict(r) for r in con.execute("""SELECT w.*, c.at AS looked FROM wants w JOIN libraries l ON l.id=w.library_id LEFT JOIN lookup_cache c ON c.code='want:'||w.library_id||'|'||w.family
                                                   WHERE l.format='game' AND w.volume=0 AND w.platform<>''""")
                   if not r["looked"] or r["looked"] < ago(3) and (not r["cover"] or not r["released"] or r["released"] > today)]
        with httpx.Client(timeout=15, headers=lookup.UA, follow_redirects=True) as client:
            for r in due:
                try:
                    game, _ = games.find(client, r["series"], r["platform"])
                except lookup.SourceBusy:
                    return
                key = (r["library_id"], r["family"], r["volume"])
                with db.session() as con:
                    con.execute("INSERT OR REPLACE INTO lookup_cache VALUES(?,?,?)", (f"want:{key[0]}|{key[1]}", "{}", db.now()))
                    if game and game.get("released") and (not r["released"] or r["released"] > today) and not r["cover"].startswith("up-"):
                        con.execute("UPDATE wants SET released=? WHERE library_id=? AND family=? AND volume=?", (game["released"], *key))
                    con.commit()
                if game and not r["cover"] and game.get("cover_url"):
                    want_cover(key, game["cover_url"])
                time.sleep(pause)
    finally:
        _dressing.release()


# Shelves ---------------------------------------------------------------------------------------------------------------------

class PlaceIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    to: str = Field("", max_length=80)  # its new name


def spot(name: str) -> str:
    return re.sub(r"[\s,]+", " ", name).strip()  # a comma tells two shelves apart


def places(con) -> list[str]:
    names = {r[0] for r in con.execute("SELECT name FROM places UNION SELECT location FROM copies WHERE location<>''")}
    return sorted(names, key=lambda n: [int(p) if p.isdigit() else p.casefold() for p in re.split(r"(\d+)", n)])  # Shelf 2 before Shelf 10


@app.post("/api/places")
def place_save(body: PlaceIn):
    """Add one, or give it another name wherever it is used."""
    name, to = spot(body.name), spot(body.to)
    with db.session() as con:
        if not name:
            raise HTTPException(422, "Give it a name")
        if to:
            con.execute("DELETE FROM places WHERE name=?", (name,))
            con.execute("UPDATE copies SET location=? WHERE location=?", (to, name))
        con.execute("INSERT OR IGNORE INTO places VALUES(?)", (to or name,))
        return {"places": places(con)}


@app.delete("/api/places")
def place_remove(name: str):
    """The things on it stay in the library, on no shelf."""
    with db.session() as con:
        con.execute("DELETE FROM places WHERE name=?", (name,))
        con.execute("UPDATE copies SET location='' WHERE location=?", (name,))
        return {"places": places(con)}


# Several at once -------------------------------------------------------------------------------------------------------------

class ManyIn(BaseModel):
    ids: list[str] = Field(min_length=1, max_length=5000)
    library_id: str | None = None
    series: str | None = Field(None, max_length=300)
    creators: str | None = Field(None, max_length=300)
    publisher: str | None = Field(None, max_length=300)
    status: str | None = None
    location: str | None = Field(None, max_length=80)
    tag: list[str] = []
    untag: list[str] = []
    completeness: str | None = None
    media: str | None = None
    collector: bool | None = None
    gone: str | None = None  # sold, traded, given or lost
    left_on: date | None = None
    note: str = Field("", max_length=500)
    delete: bool = False


@app.post("/api/items/many")
def many(body: ManyIn):
    """The same change to each of them. Only what was filled in changes."""
    data = check(ItemIn(**body.model_dump(exclude_none=True, include={"library_id", "series", "creators", "publisher", "status"})))
    with db.session() as con:
        con.execute("BEGIN IMMEDIATE")
        if "library_id" in data:
            library(con, data["library_id"])
        whole = body.delete or body.gone or "library_id" in data or body.location is not None
        mine = check(CopyIn(**body.model_dump(exclude_none=True, include={"completeness", "media", "collector"})))
        ids = [i for i in (with_boxes(con, body.ids) if whole else body.ids) if con.execute("SELECT 1 FROM items WHERE id=?", (i,)).fetchone()]
        if body.delete:
            erase(con, ids)
        elif body.gone:
            for i in ids:
                leave(con, i, None, body.gone, body.left_on, body.note)
        else:
            for k, v in mine.items():
                con.executemany(f"UPDATE copies SET {k}=? WHERE item_id=?", [(v, i) for i in ids])
            for i in ids:
                change(con, i, dict(data))
                if body.tag or body.untag:
                    has = tagged(full(con, i)["labels"])
                    drop = {t.casefold() for x in (body.untag, body.tag) for w in x for t in tagged(w)}
                    keep = [t for t in has if t.casefold() not in drop] + [t for w in body.tag for t in tagged(w)]
                    con.execute("UPDATE items SET labels=? WHERE id=?", (", ".join(keep), i))
            if body.location is not None:
                con.executemany("UPDATE copies SET location=? WHERE item_id=?", [(spot(body.location), i) for i in ids])
    return {"changed": len(ids)}


@app.get("/api/export.csv")
def export(library: str = ""):
    with db.session() as con:
        text = sheet.write(con, library)
    return Response(text, media_type="text/csv; charset=utf-8", headers={"Content-Disposition": f'attachment; filename="collection-{date.today()}.csv"'})


def store_library(con, library_id: str, data: dict) -> None:
    """Each kind of scan is sorted into one library, so claiming it here releases it elsewhere."""
    if data.get("sorts") is not None:
        if unknown := set(data["sorts"]) - set(db.KINDS):
            raise HTTPException(422, f"unknown kind: {', '.join(sorted(unknown))}")
        for other in libraries(con):
            left = [k for k in other["sorts"] if k not in data["sorts"]]
            con.execute("UPDATE libraries SET sorts=? WHERE id=?", (" ".join(left), other["id"]))
        data["sorts"] = " ".join(data["sorts"])
    con.execute(f"UPDATE libraries SET {','.join(f'{k}=?' for k in data)} WHERE id=?", [*data.values(), library_id])


@app.post("/api/libraries", status_code=201)
def library_add(body: LibraryIn):
    data = {k: v for k, v in check(body).items() if v is not None}
    if not data.get("name") or not data.get("format"):
        raise HTTPException(422, "name and format are required")
    with db.session() as con:
        library_id = db.new_id()
        con.execute("INSERT INTO libraries(id,name,format,position) SELECT ?,?,?,coalesce(max(position),0)+1 FROM libraries",
                    (library_id, data["name"], data["format"]))
        store_library(con, library_id, data)
        return library(con, library_id)


@app.put("/api/libraries/order")
def library_order(ids: list[str]):
    with db.session() as con:
        con.executemany("UPDATE libraries SET position=? WHERE id=?", [(n, i) for n, i in enumerate(ids)])
        return {"libraries": libraries(con)}


@app.patch("/api/libraries/{library_id}")
def library_update(library_id: str, body: LibraryIn):
    data = {k: v for k, v in check(body).items() if v is not None}
    with db.session() as con:
        library(con, library_id)
        if data:
            store_library(con, library_id, data)
        return library(con, library_id)


@app.delete("/api/libraries/{library_id}")
def library_delete(library_id: str, move_to=""):
    """Removing a library never deletes what is in it."""
    with db.session() as con:
        library(con, library_id)
        if len(libraries(con)) == 1:
            raise HTTPException(409, "You need at least one library")
        if con.execute("SELECT 1 FROM items WHERE library_id=?", (library_id,)).fetchone():
            if not move_to or move_to == library_id:
                raise HTTPException(409, "Choose where its items should go")
            library(con, move_to)
            con.execute("UPDATE items SET library_id=?, updated_at=? WHERE library_id=?", (move_to, db.now(), library_id))
        con.execute("DELETE FROM libraries WHERE id=?", (library_id,))
        return {"libraries": libraries(con)}


def steam_now() -> None:
    try:
        if steam.look():
            catch_up()
    except Exception as e:  # tried again with everything else, and never with the key in the log
        log.warning("Steam: %s", type(e).__name__)


@app.put("/api/keys/{service}")
def key_save(service: str, values: dict[str, str]):
    """Check a key with its service, then save it. Empty values remove it."""
    names = keys.SERVICES.get(service)
    if not names or set(values) != set(names):
        raise HTTPException(422, "Fill in every box")
    values = {k: v.strip() for k, v in values.items()}
    checked = True
    if any(values.values()):
        if not all(values.values()):
            raise HTTPException(422, "Fill in every box")
        try:
            checked = keys.verify(service, values)
        except keys.Rejected as e:
            raise HTTPException(422, str(e)) from e
        with db.session() as con:  # a better source may know what the others didn't
            con.execute("DELETE FROM lookup_cache")
            con.execute("UPDATE checks SET at='' WHERE item_id IN (SELECT id FROM items WHERE cover='')")
    keys.save(values)
    lookup.forget_session()
    if service == "steam":
        threading.Thread(target=steam_now, daemon=True).start()
    return {"checked": checked, "keys": keys.status()}


@app.get("/api/soon")
def coming(what: str = Query("", max_length=300)):
    """What is about to come out: 'manga', 'light_novel' and the names of consoles, with commas. It is looked up once a day, in the background."""
    got = soon.ask([w for w in what.split(",") if w])
    if stale := got.pop("stale"):
        threading.Thread(target=soon.look, args=(stale,), daemon=True).start()
    return got | {"key": bool(keys.get("IGDB_CLIENT_ID"))}


_no_picture: dict[str, float] = {}


def soon_picture(name: str) -> Path:
    """The cover of something that isn't here, fetched the first time somebody looks at it."""
    path, me = soon.PICTURES / name, None
    if path.is_file():
        return path
    if _no_picture.get(name, 0) < time.time() - 86400 and (me := soon.about(name[3:-4])):
        with httpx.Client(timeout=12, headers=lookup.UA, follow_redirects=True) as client:
            def places():
                if me["isbn"]:
                    yield from lookup.publisher_covers(client, me["isbn"])
                if me["cover"]:
                    yield me["cover"]
            try:
                for url in places():
                    try:
                        img = Image.open(BytesIO(download(url, False)))
                        if covers.stand_in(img):
                            continue
                        img.thumbnail((480, 720))
                        soon.PICTURES.mkdir(exist_ok=True)
                        img.convert("RGB").save(path, "JPEG", quality=82)
                        return path
                    except (NoPicture, OSError, ValueError, Image.DecompressionBombError):
                        continue
            except (lookup.SourceBusy, httpx.HTTPError):
                raise HTTPException(503, "The picture can't be had right now") from None
    _no_picture[name] = time.time() if me else _no_picture.get(name, 0)
    raise HTTPException(404)


@app.get("/api/covers/{name}")
def cover(name: str):
    if re.fullmatch(r"up-[0-9a-f]{14}\.jpg", name):
        return FileResponse(soon_picture(name), headers={"Cache-Control": "private, max-age=604800"})
    path = db.COVERS / Path(name).name
    if not path.is_file():
        raise HTTPException(404)
    return FileResponse(path, headers={"Cache-Control": "private, max-age=31536000, immutable"})


@app.post("/api/backup")
def backup_now():
    r = backup.run()
    return JSONResponse(r, 200 if r["ok"] else 500)


def page() -> tuple[str, str]:
    """The web page, and a policy that lets only its own script run."""
    text = (WEB / "index.html").read_text(encoding="utf-8")
    script = re.search(r"<script>(.*?)</script>", text, re.S)[1]
    allowed = base64.b64encode(hashlib.sha256(script.encode()).digest()).decode()
    return text, (f"default-src 'none'; script-src 'sha256-{allowed}'; style-src 'unsafe-inline'; img-src 'self'; connect-src 'self'; "
                  "form-action 'self'; base-uri 'none'; frame-ancestors 'none'")


@app.get("/")
def home():
    text, policy = page()
    return HTMLResponse(text, headers={"Content-Security-Policy": policy, "Cache-Control": "no-cache"})
