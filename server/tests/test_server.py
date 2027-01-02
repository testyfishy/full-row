"""Run with: pytest. No network is used; lookups are replaced with fixed answers."""
import base64
import hashlib
import json
import re
import logging
import os
import tempfile
import threading
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from datetime import date, datetime, timedelta, timezone
from io import BytesIO
from pathlib import Path

TMP = Path(tempfile.mkdtemp())
os.environ.update(DATA_DIR=str(TMP / "data"), BACKUP_DIR=str(TMP / "backups"), API_TOKEN="test-token-0123456789")
(TMP / "backups").mkdir()

import httpx
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app import boxes, backup, codes, covers, db, decks, gate, gear, keys, lists, lookup, main, problems, signin, volumes

KEY = "test-token-0123456789"
ME = {"username": "Aki", "password": "correct horse battery", "device": "Test phone"}
MANGA = "9781974700523"


@pytest.fixture
def api(monkeypatch):
    monkeypatch.setattr(backup, "start", lambda: None)
    monkeypatch.setattr(main, "save_cover", lambda *a, **k: None)
    monkeypatch.setattr(main, "cover_from", lambda *a: None)
    monkeypatch.setattr(main, "real_previews", main.preview_covers, raising=False)
    monkeypatch.setattr(main, "preview_covers", lambda: None)
    book = lookup._book("Demon Slayer", "Kimetsu no Yaiba, Vol. 1", "Koyoharu Gotouge", cats="Manga")
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(book) if code == MANGA else None, False))
    signin.FILE.unlink(missing_ok=True)
    signin._asking.clear()
    with TestClient(main.app) as c:
        c.covers = c.post("/api/setup", json=ME | {"key": KEY}).json()["covers"]
        with signin.session() as con:  # a known token, so tests can look for it
            con.execute("UPDATE sessions SET token=?", (signin._print("session-of-the-test-phone"),))
        c.headers["Authorization"] = "Bearer session-of-the-test-phone"
        with db.session() as con:
            con.execute("DELETE FROM items")
            con.execute("DELETE FROM libraries")
        db.init()
        yield c


def lib(api, name):
    return next(x["id"] for x in api.get("/api/summary").json()["libraries"] if x["name"] == name)


def test_barcodes_have_one_form():
    assert codes.normalize("1974700526") == codes.normalize("978-1-9747-0052-3") == MANGA
    assert codes.normalize("045496590420") == codes.normalize("0045496590420") == "0045496590420"
    assert codes.normalize("9781974700524") == ""  # misread digit


def test_signing_in_is_required(api):
    assert api.get("/api/items", headers={"Authorization": "Bearer no"}).status_code == 401
    assert api.get("/api/health", headers={"Authorization": ""}).status_code == 200
    assert api.get("/api/items", headers={"Authorization": f"Bearer {KEY}"}).status_code == 401  # the key only sets up the sign-in


def test_scan_adds_once_then_reports_owned(api):
    first = api.post("/api/scan", json={"code": MANGA, "on": "2026-12-20"}).json()
    assert first["result"] == "added" and first["item"]["volume"] == 1
    assert first["item"]["copies"][0]["acquired_on"] == "2026-12-20"
    assert api.post("/api/scan", json={"code": MANGA}).json()["result"] == "owned"
    assert api.get("/api/items").json()["total"] == 1


def test_check_only_never_adds(api):
    assert api.post("/api/scan", json={"code": MANGA, "add": False}).json()["result"] == "found"
    assert api.get("/api/items").json()["total"] == 0


def test_unknown_barcode_is_kept_for_later(api):
    r = api.post("/api/scan", json={"code": "4902370550733"}).json()
    assert r["result"] == "review" and r["item"]["needs_review"] == 1


def test_unknown_items_finish_themselves_later(api, monkeypatch):
    item = api.post("/api/scan", json={"code": "4902370550733"}).json()["item"]
    game = dict(lookup._book("Zelda"), kind="game", source="UPCitemdb")
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (game, False))
    main.catch_up(pause=0)
    done = api.get(f"/api/items/{item['id']}").json()
    assert done["title"] == "Zelda" and done["needs_review"] == 0


def test_scanning_a_typed_item_links_it_instead_of_doubling(api):
    api.post("/api/items", json={"library_id": lib(api, "Manga"), "title": "Demon Slayer 1", "series": "demon slayer", "volume": 1})
    assert api.post("/api/scan", json={"code": MANGA}).json()["result"] == "owned"
    assert api.get("/api/items").json()["items"][0]["barcodes"] == MANGA


def test_finishing_fills_in_the_date(api):
    item = api.post("/api/scan", json={"code": MANGA}).json()["item"]
    done = api.patch(f"/api/items/{item['id']}", json={"status": "done"}).json()
    assert done["finished_on"]


def test_phone_only_gets_what_changed(api):
    a = api.post("/api/items", json={"library_id": lib(api, "Books"), "title": "A"}).json()
    b = api.post("/api/items", json={"library_id": lib(api, "Books"), "title": "B"}).json()
    s = api.get("/api/sync").json()
    assert s["full"] and {"A", "B"} == {i["title"] for i in s["items"]}
    at = {"epoch": s["epoch"], "since": s["rev"]}
    assert api.get("/api/sync", params=at).json()["items"] == []
    api.patch(f"/api/copies/{a['copies'][0]['id']}", json={"location": "Shelf 2"})
    api.delete(f"/api/items/{b['id']}")
    s = api.get("/api/sync", params=at).json()
    assert [i["title"] for i in s["items"]] == ["A"] and s["deleted"] == [b["id"]] and not s["full"]
    assert api.get("/api/sync", params={**at, "epoch": "restored"}).json()["full"]


def test_backup_restores_what_was_deleted(api):
    item = api.post("/api/scan", json={"code": MANGA}).json()["item"]
    (db.COVERS / "x.webp").write_bytes(b"picture")
    made = api.post("/api/backup").json()
    assert made["ok"] and made["items"] == 1
    assert (backup.DEST / "covers" / "x.webp").exists()
    api.delete(f"/api/items/{item['id']}")
    assert api.get("/api/items").json()["total"] == 0
    assert backup.restore(backup.DEST / made["file"]) == 1
    assert api.get("/api/items").json()["items"][0]["title"] == "Demon Slayer"


def test_old_backups_thin_out(monkeypatch, tmp_path):
    monkeypatch.setattr(backup, "DEST", tmp_path)
    today = datetime(2026, 12, 28)
    for n in range(500):
        (tmp_path / f"library-{today - timedelta(days=n):%Y-%m-%d}_030000.zip").touch()
    backup.prune(today)
    kept = backup.files()
    assert 30 < len(kept) < 40 and kept[0].name.startswith("library-2026-12-28")


def test_scans_sort_themselves_and_a_picked_library_wins(api, monkeypatch):
    names = {x["id"]: x["name"] for x in api.get("/api/summary").json()["libraries"]}
    assert names[api.post("/api/scan", json={"code": MANGA}).json()["item"]["library_id"]] == "Manga"
    art = lookup._book("The Art of Splatoon", cats="Games")
    assert art["kind"] == "art_book"
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(art), False))
    assert names[api.post("/api/scan", json={"code": "9781506703817"}).json()["item"]["library_id"]] == "Art & Game Books"
    picked = api.post("/api/scan", json={"code": "9780441013593", "library": lib(api, "Books")}).json()
    assert names[picked["item"]["library_id"]] == "Books"


@pytest.mark.parametrize("title,cats,kind", [
    ("The Art of War", "History", "book"), ("Sword Art Online 5 (light novel)", "", "light_novel"),
    ("Dragon Quest Illustrations: 30th Anniversary Edition", "Art", "art_book"), ("Alice in Wonderland, with illustrations by Tenniel", "", "book"), ("Final Fantasy Artworks", "", "art_book"), ("The Legend of Zelda: Art & Artifacts", "", "art_book"),
    ("Persona 5: Official Design Works", "", "art_book"), ("ベルセルク 画集", "コミック", "art_book"), ("Berserk, Vol. 3", "Manga", "manga")])
def test_kinds(title, cats, kind):
    assert lookup._book(title, cats=cats)["kind"] == kind


def test_libraries_are_yours_to_arrange(api):
    new = api.post("/api/libraries", json={"name": "Game Art", "format": "print", "view": "covers", "sorts": ["art_book"]}).json()
    libs = {x["name"]: x for x in api.get("/api/summary").json()["libraries"]}
    assert libs["Game Art"]["sorts"] == ["art_book"] and libs["Art & Game Books"]["sorts"] == []
    api.patch(f"/api/libraries/{new['id']}", json={"name": "Game Art Books"})
    order = [new["id"], *[x["id"] for n, x in libs.items() if n != "Game Art"]]
    assert api.put("/api/libraries/order", json=order).json()["libraries"][0]["name"] == "Game Art Books"


def test_removing_a_library_keeps_its_items(api):
    item = api.post("/api/scan", json={"code": MANGA}).json()["item"]
    assert api.delete(f"/api/libraries/{lib(api, 'Manga')}").status_code == 409
    books = lib(api, "Books")
    assert api.delete(f"/api/libraries/{lib(api, 'Manga')}", params={"move_to": books}).status_code == 200
    assert api.get(f"/api/items/{item['id']}").json()["library_id"] == books


def test_moving_several_items_reaches_the_phone(api):
    item = api.post("/api/scan", json={"code": MANGA}).json()["item"]
    s = api.get("/api/sync").json()
    api.post("/api/items/move", json={"ids": [item["id"]], "library_id": lib(api, "Art & Game Books")})
    s = api.get("/api/sync", params={"epoch": s["epoch"], "since": s["rev"]}).json()
    assert s["items"][0]["library_id"] == lib(api, "Art & Game Books")


def test_keys_are_checked_hidden_and_not_backed_up(api, monkeypatch):
    secret = "AIzaSecretKey1234"
    monkeypatch.setattr(keys, "verify", lambda s, v: True)
    r = api.put("/api/keys/google_books", json={"GOOGLE_BOOKS_KEY": f" {secret} "})
    assert r.json()["keys"]["google_books"] == {"on": True, "hint": "1234"} and keys.get("GOOGLE_BOOKS_KEY") == secret
    assert secret not in r.text + api.get("/api/summary").text
    api.post("/api/backup")
    assert not any(secret.encode() in f.read_bytes() for f in backup.DEST.rglob("*") if f.is_file())
    assert keys.FILE.stat().st_mode & 0o077 == 0

    def no(service, values):
        raise keys.Rejected("nope")
    monkeypatch.setattr(keys, "verify", no)
    assert api.put("/api/keys/google_books", json={"GOOGLE_BOOKS_KEY": "bad"}).status_code == 422
    assert keys.get("GOOGLE_BOOKS_KEY") == secret  # a bad key never replaces a good one
    assert not api.put("/api/keys/google_books", json={"GOOGLE_BOOKS_KEY": ""}).json()["keys"]["google_books"]["on"]


def test_first_version_upgrades(tmp_path, monkeypatch):
    import sqlite3
    monkeypatch.setattr(db, "DB", tmp_path / "old.db")
    con = sqlite3.connect(db.DB)
    con.executescript("""CREATE TABLE items(id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, series TEXT, volume REAL);
        CREATE INDEX ix_items_kind ON items(kind, series, volume); CREATE TABLE copies(id TEXT PRIMARY KEY, item_id TEXT, price_cents INTEGER);
        INSERT INTO items VALUES('a','light_novel','X','',1); INSERT INTO copies VALUES('c','a',999);""")
    con.close()
    db.init()
    db.init()
    with db.session() as con:
        row = con.execute("SELECT l.name FROM items i JOIN libraries l ON l.id=i.library_id").fetchall()
        assert [r[0] for r in row] == ["Light Novels"]
        assert con.execute("SELECT count(*) FROM libraries").fetchone()[0] == len(db.LIBRARIES)


def test_a_game_typed_by_name_is_recognised_when_scanned(api, monkeypatch):
    games = lib(api, "Video Games")
    for title in ("Xenoblade Chronicles 2: Torna - The Golden Country", "Persona 5"):
        api.post("/api/items", json={"library_id": games, "title": title, "platform": "Nintendo Switch", "notes": "mine"})
    found = lambda t: (dict(lookup._book(t), kind="game", platform="Nintendo Switch", description="About", source="UPCitemdb"), False)
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": found("Xenoblade Chronicles 2 Torna ~ The Golden Country"))
    r = api.post("/api/scan", json={"code": "045496590420"}).json()
    assert r["result"] == "owned" and r["item"]["description"] == "About" and r["item"]["notes"] == "mine"
    assert r["item"]["title"].startswith("Xenoblade Chronicles 2: Torna - ")
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": found("Persona 5 Royal"))
    r = api.post("/api/scan", json={"code": "4902370550733", "add": False}).json()
    assert r["result"] == "found" and r["similar"] == "Persona 5"


def test_imported_books_get_their_details(api):
    item = api.post("/api/items", json={"library_id": lib(api, "Manga"), "title": "My title", "code": MANGA}).json()
    main.enrich(pause=0)
    done = api.get(f"/api/items/{item['id']}").json()
    assert done["title"] == "My title" and done["creators"] == "Koyoharu Gotouge"


def test_duplicates_are_listed_until_sorted_out(api):
    games = lib(api, "Video Games")
    add = lambda title, **k: api.post("/api/items", json={"library_id": games, "title": title, "platform": "Nintendo Switch", **k}).json()["id"]
    twice, one = add("Bravely Default II"), add("Shenmue III")
    add("Shenmue I & II")  # not the same as III, whatever the punctuation
    a, b = add("Torna - The Golden Country"), add("Torna the Golden Country")
    api.post(f"/api/items/{twice}/copies", json={})
    listed = lambda: {i["id"] for i in api.get("/api/items", params={"duplicate": True}).json()["items"]}
    assert listed() == {twice, a, b} and api.get("/api/summary").json()["duplicates"] == 3
    assert api.patch(f"/api/items/{twice}", json={"duplicate": "wanted"}).json()["duplicate"] == "wanted"
    api.patch(f"/api/items/{b}", json={"duplicate": "no"})
    assert listed() == {twice, a} and one not in listed()


@pytest.mark.parametrize("title,series,volume", [
    ("Initial D Omnibus 3 (Vol. 5-6)", "Initial D Omnibus", 3), ("Solo Leveling, Vol. 1 - 5 Box Set", "Solo Leveling, Vol. 1 - 5 Box Set", None),
    ("Tokyo Revengers Vol. 15-16", "Tokyo Revengers Vol. 15-16", None), ("MAR, Volume 8 (Mar (Graphic Novels))", "MAR", 8),
    ("Blue Period 13", "Blue Period", 13), ("Berserk Deluxe Volume 1", "Berserk Deluxe", 1)])
def test_volume_numbers(title, series, volume):
    assert lookup.split_volume(title) == (series, volume)


def test_cards_are_known_by_set_and_number(api, monkeypatch):
    assert codes.normalize(" MTG:FIC:0404 ") == "mtg:fic:404" and codes.normalize("pkm:sv03.5:006:holo") == "pkm:sv03.5:6:holo"
    bolt = lookup._magic({"name": "Lightning Bolt", "set": "m10", "set_name": "Magic 2010", "collector_number": "146"})
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(bolt) if ":146" in code else None, False))
    r = api.post("/api/scan", json={"code": "mtg:m10:146"}).json()
    assert r["result"] == "added" and r["item"]["library_id"] == lib(api, "Magic Cards") and r["item"]["number"] == "M10 146"
    assert api.post("/api/scan", json={"code": "mtg:m10:0146"}).json()["result"] == "owned"
    assert api.post("/api/scan", json={"code": "mtg:m10:146:foil"}).json()["result"] == "added"  # foil is its own card
    assert api.post("/api/scan", json={"code": "mtg:m10:999"}).json()["result"] == "no_card"
    api.post(f"/api/items/{r['item']['id']}/copies", json={"completeness": "near_mint"})
    assert api.get("/api/summary").json()["duplicates"] == 0 and api.get("/api/items").json()["total"] == 2
    assert [s["name"] for s in api.get("/api/summary").json()["libraries"]][-2:] == ["Magic Cards", "Pokémon Cards"]


@pytest.fixture
def few_cards(api):
    """A handful of cards standing in for the full lists."""
    from app import cards
    con = cards.open_db()
    with con:
        con.executemany("INSERT OR REPLACE INTO sets VALUES(?,?,?,?,?,?)", [("mtg", "fin", "Final Fantasy", "FIN", "2025", 309), ("mtg", "dom", "Dominaria", "DOM", "2018", 269),
                                                                 ("mtg", "inv", "Invasion", "INV", "2000", 350), ("pkm", "sv03.5", "151", "MEW", "2023", 165)])
        con.executemany("INSERT OR REPLACE INTO cards VALUES(?,?,?,?,?,?,?,?)", [
            ("mtg:fin:100", "mtg", "fin", "100", "Cloud, Midgar Mercenary", "", "nf", "abc"), ("mtg:fin:551", "mtg", "fin", "551", "Traveling Chocobo", "", "f", "abd"),
            ("mtg:dom:60", "mtg", "dom", "60", "Opt", "", "nf", ""), ("mtg:inv:64", "mtg", "inv", "64", "Opt", "", "nf", ""),
            ("pkm:sv03.5:6", "pkm", "sv03.5", "006", "Charizard ex", "", "", "")])
    for game in cards.GAMES:
        cards._write_index(con, game)
    con.close()
    return cards


def test_a_stack_is_added_once_however_often_it_is_sent(api, few_cards, monkeypatch):
    asked = []
    monkeypatch.setattr(main, "finish_cards", asked.append)
    batch = {"id": "phone-made-this-up", "library": lib(api, "Magic Cards"), "on": "2026-12-29", "cards": [
        {"code": "mtg:fin:100", "count": 3, "condition": "near_mint"}, {"code": "mtg:fin:100:foil"}, {"code": "mtg:fin:9999"}]}
    assert api.post("/api/cards/add", json=batch).json() == {"added": 4, "unknown": ["mtg:fin:9999"]}
    assert api.post("/api/cards/add", json=batch).json()["added"] == 4
    items = api.get("/api/items").json()["items"]
    assert sorted((i["title"], i["finish"], i["copies"], i["number"]) for i in items) == [
        ("Cloud, Midgar Mercenary", "", 3, "FIN 100"), ("Cloud, Midgar Mercenary", "foil", 1, "FIN 100")]
    assert asked == [["mtg:fin:100", "mtg:fin:100:foil"]]
    api.post("/api/cards/add", json=batch | {"id": "a-later-scan"})
    assert sum(i["copies"] for i in api.get("/api/items").json()["items"]) == 8
    assert api.post("/api/cards/add", json=batch | {"id": "bad-condition", "cards": [{"code": "mtg:fin:100", "condition": "chewed"}]}).status_code == 422


def test_the_phone_gets_the_card_list_only_when_it_changed(api, few_cards):
    r = api.get("/api/cards/index?game=mtg")
    assert "=fin\tFinal Fantasy\tFIN\t2025\t309\n100\tCloud, Midgar Mercenary\t\tnf\n" in r.text
    assert api.get(f"/api/cards/index?game=mtg&have={r.headers['x-version']}").status_code == 204
    assert api.get("/api/cards/index?game=chess").status_code == 422


@pytest.mark.parametrize("text", [
    "Card,Set ID,Collector Number,Quantity,Foil\n\"Cloud, Midgar Mercenary\",FIN,100,2,foil\nOpt,DOM,60,1,\nNo Such Card,DOM,900,1,",
    "sep=,\nQuantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing\n2,\"Cloud, Midgar Mercenary\",FIN,Final Fantasy,100,NearMint,Foil\n1,Opt,DOM,Dominaria,60,,Normal\n1,No Such Card,XXX,,1,,Normal",
    "Deck\n2 Cloud, Midgar Mercenary (FIN) 100 *F*\n1x Opt [DOM]\n1 No Such Card"])
def test_lists_from_other_apps(api, few_cards, text):
    r = api.post("/api/cards/read", json={"game": "mtg", "text": text}).json()
    assert [(x["code"], x["count"], x["pick"]) for x in r["rows"]] == [("mtg:fin:100:foil", 2, ""), ("mtg:dom:60", 1, "")]
    assert len(r["missed"]) == 1 and "No Such Card" in r["missed"][0]


def test_an_unclear_line_comes_back_with_its_choices(api, few_cards):
    r = api.post("/api/cards/read", json={"game": "mtg", "text": "4 Opt\n1 Traveling Chocobo\n2 Opt"}).json()
    rows = r["rows"]
    assert [c["code"] for c in r["choices"][rows[0]["pick"]]] == ["mtg:dom:60", "mtg:inv:64"] and rows[0]["count"] == 4
    assert rows[2]["pick"] == rows[0]["pick"] and len(r["choices"]) == 1  # listed once, however many lines need it
    assert rows[1]["code"] == "mtg:fin:551:foil"  # only made in foil
    assert api.post("/api/cards/read", json={"game": "pkm", "text": "Name,Set,Number,Variant\nCharizard ex,151,006/165,Reverse Holofoil"}).json()["rows"][0]["code"] == "pkm:sv03.5:6:reverse"


def test_a_list_never_adds_a_card_with_another_name(api, few_cards):
    read = lambda text, game="mtg": api.post("/api/cards/read", json={"game": game, "text": text}).json()
    assert read("1 Opt (FIN) 100")["missed"] == ["1 Opt (FIN) 100"]  # FIN 100 is Cloud, and FIN has no Opt
    assert read("1 Opt (DOM) 999")["rows"][0]["code"] == "mtg:dom:60"  # a wrong number, but only one Opt in the set


@pytest.mark.parametrize("words,kept", [("Lightly Played", "light"), ("Moderately Played", "moderate"), ("Slightly Played", "light"), ("Heavily Played", "heavy"),
                                        ("Played", "heavy"), ("LP", "light"), ("MP", "moderate"), ("Near Mint", "near_mint"), ("Mint", "mint"), ("Damaged", "damaged")])
def test_conditions_from_other_apps(api, few_cards, words, kept):
    r = api.post("/api/cards/read", json={"game": "mtg", "text": f"Name,Set,Number,Condition\nOpt,DOM,60,{words}"}).json()
    assert r["rows"][0]["condition"] == kept


def test_a_stack_waits_while_the_server_has_no_card_list(api, few_cards, monkeypatch):
    monkeypatch.setattr(few_cards, "refresh", lambda game: None)
    batch = {"id": "before-the-list", "cards": [{"code": "mtg:fin:100"}]}
    monkeypatch.setattr(few_cards, "version", lambda game: "")
    assert api.post("/api/cards/add", json=batch).status_code == 503
    monkeypatch.setattr(few_cards, "version", lambda game: "1")
    assert api.post("/api/cards/add", json=batch).json() == {"added": 1, "unknown": []}  # the refusal was not remembered


def test_the_key_is_checked_before_anything_is_read(api):
    no = {"Authorization": "Bearer no"}
    assert api.post("/api/scan", content=b"{broken", headers=no).status_code == 401
    for route in main.app.routes:
        if getattr(route, "path", "").startswith("/api/") and route.path not in gate.OPEN:
            for method in route.methods - {"HEAD"}:
                assert api.request(method, route.path, headers=no).status_code == 401, (method, route.path)
    assert api.get("/api/items?t=session-of-the-test-phone", headers=no).status_code == 401  # never in an address, where logs keep it


def test_the_cover_cookie_opens_only_covers(api):
    (db.COVERS / "a.webp").write_bytes(b"x")
    cookie = {"Authorization": "", "Cookie": f"covers={api.covers}"}
    assert api.get("/api/covers/a.webp", headers=cookie).status_code == 200
    assert api.get("/api/items", headers=cookie).status_code == 401
    assert api.get("/api/covers/a.webp", headers={"Authorization": "", "Cookie": "covers=no"}).status_code == 401
    assert api.get("/api/covers/a.webp", headers={"Authorization": "", "Cookie": "covers=session-of-the-test-phone"}).status_code == 401


def test_huge_requests_are_refused(api):
    big = b"x" * (gate.LIMIT + 1)
    assert api.post("/api/scan", content=big).status_code == 413
    assert api.post("/api/scan", content=(big[n:n + 100_000] for n in range(0, len(big), 100_000))).status_code in (400, 413)


def test_the_web_page_runs_only_its_own_script(api):
    r = api.get("/")
    script = r.text.split("<script>")[1].split("</script>")[0]
    assert base64.b64encode(hashlib.sha256(script.encode()).digest()).decode() in r.headers["content-security-policy"]
    assert r.headers["x-frame-options"] == "DENY" and "'unsafe-inline'" not in r.headers["content-security-policy"].split("style-src")[0]


def picture(width, height, kind="PNG"):
    out = BytesIO()
    Image.new("RGB", (width, height), "red").save(out, kind)
    return out.getvalue().ljust(1200, b"\0")


def test_pictures_that_could_fill_the_memory_are_refused():
    assert Image.open(BytesIO(main.shrink(picture(1000, 1500)))).size == (480, 720)
    assert main.shrink(picture(6000, 9000, "JPEG"))  # a large photo is read at a smaller size
    for bad in (picture(6000, 6000), b"\x89PNG\r\n\x1a\n" + b"\0" * 2000, b"<html>" * 300, b""):
        with pytest.raises(main.NoPicture):
            main.shrink(bad)


def test_pictures_never_come_from_the_home_network(monkeypatch):
    asked = []

    @contextmanager
    def stream(method, url, **kw):
        asked.append(url)
        yield httpx.Response(302, headers={"location": "http://192.168.1.1/admin?reboot=1"})
    monkeypatch.setattr(httpx, "stream", stream)
    monkeypatch.setattr(main.socket, "getaddrinfo", lambda host, port: [(0, 0, 0, "", ("192.168.1.9" if "nas" in host else "8.8.8.8", port))])
    for url, trusted in (("https://books.google.com/x", False), ("https://nas.example.com/x", True), ("https://evil.example.com/x", False), ("http://covers.openlibrary.org/x", True)):
        with pytest.raises(main.NoPicture):
            main.download(url, trusted)
    assert asked == ["https://books.google.com/x"]


def test_catching_up_leaves_what_the_person_typed(api, monkeypatch):
    item = api.post("/api/scan", json={"code": "0045496590420"}).json()["item"]
    assert item["needs_review"] == 1
    shop = dict(kind="game", title="Shop Listing LOT", series="", volume=None, platform="", cover_url="", source="UPCitemdb")

    def slow(con, code, hint=""):
        api.patch(f"/api/items/{item['id']}", json={"title": "My title", "needs_review": False})  # typed while the lookup runs
        return dict(shop), False
    monkeypatch.setattr(lookup, "by_code", slow)
    main.fill(item["id"])
    assert api.get(f"/api/items/{item['id']}").json()["title"] == "My title"


def test_one_failing_lookup_does_not_stop_the_rest(api, monkeypatch):
    ids = [api.post("/api/scan", json={"code": c}).json()["item"]["id"] for c in ("0045496590420", "0045496882563")]
    tried = []

    def fill(item_id):
        tried.append(item_id)
        raise RuntimeError("odd answer")
    monkeypatch.setattr(main, "fill", fill)
    main.catch_up(pause=0)
    assert sorted(tried) == sorted(ids)


def test_odd_values_cannot_hide_or_break_items(api):
    assert api.post("/api/items", content='{"title":"X","volume":Infinity}', headers={"Content-Type": "application/json"}).status_code == 422
    item = api.post("/api/items", json={"title": "Findable", "library_id": lib(api, "Books")}).json()
    api.patch(f"/api/items/{item['id']}", json={"creators": None})
    assert api.get("/api/items?q=findable").json()["total"] == 1


def test_a_failed_backup_cleans_up_and_says_so(api, monkeypatch):
    for f in backup.files():
        f.unlink()
    (backup.DEST / ".library-old.partial").write_bytes(b"half")
    monkeypatch.setattr(backup.zipfile.ZipFile, "testzip", lambda self: "library.db")
    r = backup.run()
    assert not r["ok"] and "damaged" in r["error"] and not backup.files()
    monkeypatch.undo()
    (db.COVERS / "b.webp").write_bytes(b"whole picture")
    (backup.DEST / "covers").mkdir(exist_ok=True)
    (backup.DEST / "covers" / "b.webp").write_bytes(b"wh")
    assert backup.run()["ok"] and (backup.DEST / "covers" / "b.webp").read_bytes() == b"whole picture"
    assert not list(backup.DEST.rglob("*.partial"))


@pytest.fixture
def journal(monkeypatch):
    monkeypatch.setattr(problems, "ON", True)
    problems.FILE.unlink(missing_ok=True)


def event(n, kind, about, **detail):
    return dict(id=f"event-{n:04}", at=f"{datetime.now(timezone.utc):%Y-%m-%d}T12:00:{n % 60:02}Z", kind=kind, about=about, detail=detail)


def test_problems_are_counted_and_the_worst_come_first(api, journal):
    sent = [event(1, "card", "mtg:fin:100", lines=[["Cloud", 0.05, 0.04]], ms=900), event(2, "offline", "Lost connection"),
            event(3, "fixed", "Printing: FIN 100 to FIN 200", scan="event-0001"), event(4, "error", "RangeError at 12"),
            event(5, "error", "RangeError at 99")]
    for _ in range(2):  # sent again after a lost answer
        assert api.post("/api/log", json={"version": "1.3.0", "events": sent}).json() == {"on": True}
    r = problems.triage()
    assert [(p["kind"], p["times"]) for p in r["problems"]] == [("error", 2), ("fixed", 1), ("offline", 1)]
    assert r["problems"][1]["detail"]["saw"]["lines"] == [["Cloud", 0.05, 0.04]]  # what the camera read comes along
    assert (r["scans"]["named"], r["scans"]["corrected"], r["scans"]["typical_ms"]) == (1, 1, 900)
    problems.handle(r["problems"][0]["key"])
    assert "error" not in [p["kind"] for p in problems.triage()["problems"]]
    api.post("/api/log", json={"events": [event(59, "error", "RangeError at 5")]})
    again = [p for p in problems.triage()["problems"] if p["kind"] == "error"]
    assert [(p["times"], p["back"]) for p in again] == [(1, True)]


def test_the_log_forgets_and_never_holds_the_key(api, journal, monkeypatch):
    monkeypatch.setenv("API_TOKEN", "test-token-0123456789")
    old = event(1, "error", "Old one") | {"at": "2020-01-01T00:00:00Z"}
    api.post("/api/log", json={"events": [old, event(2, "error", "with test-token-0123456789 in it", more="test-token-0123456789", long="x" * 50_000)]})
    kept = json.dumps(problems.triage())
    assert kept.count('"kind"') == 1 and "test-token" not in kept and len(kept) < 20_000
    monkeypatch.setattr(problems, "ON", False)
    assert api.post("/api/log", json={"events": [event(3, "error", "Not wanted")]}).json() == {"on": False}
    assert len(problems.triage()["problems"]) == 1


def test_the_servers_own_errors_are_kept(api, journal):
    logger = logging.getLogger("uvicorn.error")
    problems.start()
    try:
        try:
            raise ValueError("odd answer")
        except ValueError:
            logger.exception("enrich failed, will try again")
    finally:
        logger.handlers = [h for h in logger.handlers if not isinstance(h, problems.Catch)]
    p = problems.triage()["problems"][0]
    assert p["kind"] == "server" and "ValueError: odd answer" in p["about"] and "Traceback" in p["detail"]["trace"]


OUT = {"Authorization": ""}  # a device that isn't signed in


def try_in(api, **change):
    return api.post("/api/signin", headers=OUT, json=ME | {"device": "New phone"} | change)


def as_device(token):
    return {"Authorization": f"Bearer {token}"}


def test_a_new_device_needs_the_password_and_a_yes(api):
    r = try_in(api, username="aki ").json()  # names aren't picky about capitals or spaces
    assert set(r) == {"ask", "number"}
    wait = lambda: api.post("/api/signin/wait", headers=OUT, json={"ask": r["ask"]})
    assert wait().json() == {}
    asking = api.get("/api/devices/asking").json()["asking"]
    assert asking["device"] == "New phone" and r["number"] in asking["options"] and len(set(asking["options"])) == 3
    assert "number" not in asking and r["ask"] not in str(asking)
    assert api.post("/api/devices/asking", headers=OUT, json={"id": asking["id"], "number": r["number"]}).status_code == 401  # it can't say yes to itself
    assert api.post("/api/devices/asking", json={"id": asking["id"], "number": r["number"]}).json() == {"let_in": True}
    new = wait().json()
    assert wait().json() == new  # a lost reply can be asked for again
    assert api.get("/api/items", headers=as_device(new["token"])).status_code == 200
    assert api.get("/api/devices/asking").json() == {"asking": None}


@pytest.mark.parametrize("answer", ["wrong", None])
def test_the_wrong_number_or_a_no_turns_a_device_away(api, answer):
    r = try_in(api).json()
    asking = api.get("/api/devices/asking").json()["asking"]
    number = next(n for n in asking["options"] if n != r["number"]) if answer else None
    assert api.post("/api/devices/asking", json={"id": asking["id"], "number": number}).json() == {"let_in": False}
    assert api.post("/api/signin/wait", headers=OUT, json={"ask": r["ask"]}).status_code == 403
    assert api.post("/api/devices/asking", json={"id": asking["id"], "number": r["number"]}).status_code == 410  # one chance only


def test_a_request_runs_out(api, monkeypatch):
    r = try_in(api).json()
    later = time.time() + signin.ASKING + 1
    monkeypatch.setattr(signin.time, "time", lambda: later)
    assert api.post("/api/signin/wait", headers=OUT, json={"ask": r["ask"]}).status_code == 410
    assert api.get("/api/devices/asking").json() == {"asking": None}
    assert api.post("/api/signin/wait", headers=OUT, json={"ask": "made up"}).status_code == 410


def test_wrong_passwords_lock_the_door_for_a_while(api, monkeypatch):
    seen = {try_in(api, **bad).json()["detail"] for bad in ({"password": "nope nope nope"}, {"username": "someone"}, {"username": "x", "password": "nope"})}
    assert seen == {"Wrong username or password."}  # never says which was wrong
    try_in(api, password="nope")
    assert "Too many" in try_in(api, password="nope").json()["detail"]
    assert try_in(api).status_code == 429  # even the right one waits
    assert api.get("/api/items").status_code == 200  # devices already in are not bothered
    later = time.time() + signin.LOCK + 1
    monkeypatch.setattr(signin.time, "time", lambda: later)
    assert "ask" in try_in(api).json()


def test_guesses_sent_all_at_once_are_still_counted(api):
    with ThreadPoolExecutor(20) as many:
        got = list(many.map(lambda n: try_in(api, password=f"guess {n}").status_code, range(20)))
    assert got.count(403) == signin.TRIES and got.count(429) == 20 - signin.TRIES


def test_the_recovery_key_starts_over(api):
    again = ME | {"password": "a whole new password", "device": "Laptop"}
    assert api.post("/api/setup", headers=OUT, json=again | {"key": "guess"}).status_code == 403
    assert api.get("/api/items").status_code == 200
    r = api.post("/api/setup", headers=OUT, json=again | {"key": KEY}).json()
    assert api.get("/api/items").status_code == 401  # everything else is signed out
    assert [d["device"] for d in api.get("/api/devices", headers=as_device(r["token"])).json()["devices"]] == ["Laptop"]
    for weak in ("short", "aaaaaaaaaaaaaaa", "AkiAki"):
        assert api.post("/api/setup", headers=OUT, json=again | {"key": KEY, "password": weak}).status_code == 422


def test_the_owner_creates_the_first_sign_in_without_a_key(api, monkeypatch):
    monkeypatch.setenv("TAILSCALE_OWNER", "aki@example.com")
    owner, other = OUT | {"Tailscale-User-Login": "Aki@example.com"}, OUT | {"Tailscale-User-Login": "eve@example.com"}
    assert api.post("/api/setup", headers=owner, json=ME).status_code == 403  # not once there is a sign-in
    assert api.get("/api/signin", headers=owner).json() == {"ready": True, "key": True}
    with signin.session() as con:
        con.execute("DELETE FROM account")
    for stranger in (other, OUT, OUT | {"Tailscale-User-Login": ""}):
        assert api.get("/api/signin", headers=stranger).json() == {"ready": False, "key": True}
        assert api.post("/api/setup", headers=stranger, json=ME).status_code == 403
    monkeypatch.setenv("TAILSCALE_OWNER", "")
    assert api.post("/api/setup", headers=OUT | {"Tailscale-User-Login": ""}, json=ME).status_code == 403  # nobody set is not everybody
    monkeypatch.setenv("TAILSCALE_OWNER", "aki@example.com")
    assert api.get("/api/signin", headers=owner).json() == {"ready": False, "key": False}
    assert "token" in api.post("/api/setup", headers=owner, json=ME).json()
    assert api.post("/api/setup", headers=owner, json=ME).status_code == 403


def test_devices_can_be_signed_out_one_by_one(api):
    with signin.session() as con:
        lost, web = signin._open(con, "Lost phone")["token"], signin._open(con, "Chrome on Windows")["token"]
    listed = api.get("/api/devices").json()
    assert listed["username"] == "Aki" and [d["device"] for d in listed["devices"] if d["this"]] == ["Test phone"]
    assert "token" not in str(listed)
    api.delete("/api/devices/" + next(d["id"] for d in listed["devices"] if d["device"] == "Lost phone"))
    assert [api.get("/api/items", headers=as_device(t)).status_code for t in (lost, web)] == [401, 200]
    assert api.post("/api/password", json={"current": "wrong one here", "new": "another good password"}).status_code == 403
    assert api.post("/api/password", json={"current": ME["password"], "new": "another good password"}).status_code == 200
    assert [api.get("/api/items", headers=h).status_code for h in (as_device(web), {})] == [401, 200]  # only this one stays
    api.delete("/api/devices/this")
    assert api.get("/api/items").status_code == 401
    assert "token" in try_in(api, password="another good password").json()  # nobody left to ask


def test_an_unused_device_is_signed_out(api, monkeypatch):
    later = time.time() + signin.IDLE + 1
    monkeypatch.setattr(signin.time, "time", lambda: later)
    assert api.get("/api/items").status_code == 401


def test_nothing_secret_is_kept_readable(api, journal):
    try_in(api, password="my mistyped secret")
    r = try_in(api).json()
    api.post("/api/setup", headers=OUT, json=ME | {"key": "wrong-recovery-key"})
    kept = b"".join(f.read_bytes() for f in db.DATA.glob("*.db*"))
    for secret in (ME["password"], "session-of-the-test-phone", r["ask"], KEY, "my mistyped secret", "wrong-recovery-key"):
        assert secret.encode() not in kept
    assert signin.FILE.stat().st_mode & 0o077 == 0
    assert backup.run()["ok"]
    with zipfile.ZipFile(backup.files()[0]) as z:
        assert not any("signin" in n for n in z.namelist())


def test_strangers_have_little_room(api):
    assert api.post("/api/signin", headers=OUT, content=b"x" * (gate.SMALL + 1)).status_code == 413
    assert api.get("/api/signin", headers=OUT).json() == {"ready": True, "key": True}


# The app's tests hold the same pairs, since both sides have to agree.
@pytest.mark.parametrize("a,b", [
    (".hack// Legend of the Twilight", ".hack//Legend of the Twilight"), ("Seven Deadly Sins, The", "The Seven Deadly Sins"),
    ("Dan Da Dan", "Dandadan"), ("ダンダダン [Dan Da Dan]", "Dandadan"), ("乙嫁語り / A Bride's Story", "A Bride’s Story"),
    ("SPY×FAMILY", "Spy x Family"), ("Overgeared (manhwa)", "Overgeared"), ("86--EIGHTY-SIX Manga", "86--EIGHTY-SIX"),
    ("The Saga of Tanya the Evil Light Novel", "The Saga of Tanya the Evil (Light Novel)"), ("One Piece. Omnibus", "One Piece: Omnibus")])
def test_spelling_does_not_split_a_series(a, b):
    assert db.family(a) == db.family(b)


@pytest.mark.parametrize("a,b", [("Love Hina", "Love Hina Omnibus"), ("Cells at Work!", "Cells at Work! Code Black"), ("Kaiju No. 8", "Kaiju No. 8: Relax"),
                                 ("Rosario+Vampire", "Rosario+Vampire: Season II"), ("進撃の巨人", "鋼の錬金術師")])
def test_different_series_stay_apart(a, b):
    assert db.family(a) != db.family(b)


def test_a_new_volume_takes_the_spelling_already_here(api):
    manga = lib(api, "Manga")
    for n in (1, 2):
        api.post("/api/items", json={"title": f"Dandadan {n}", "series": "Dandadan", "volume": n, "library_id": manga})
    new = api.post("/api/items", json={"title": "Dan Da Dan 3", "series": "ダンダダン [Dan Da Dan]", "volume": 3, "library_id": manga}).json()
    assert new["series"] == "Dandadan"


def test_covers_come_from_sources_that_need_no_key():
    def art(shade, size=(200, 300)):
        out = BytesIO()
        Image.effect_noise(size, shade).convert("RGB").save(out, "JPEG", quality=95)
        return out.getvalue()
    out = BytesIO()
    Image.new("RGB", (900, 1300), "white").save(out, "JPEG", quality=100)
    blank, cover, page = art(50), art(90), out.getvalue() + b"\0" * 2000
    held = {"9780000000001": (cover, page), "9780000000002": (blank, cover), "9780000000003": (blank, page), "9789999999991": (blank, page)}

    def answer(r):
        isbn = next(i for i in held if i in str(r.url))
        return httpx.Response(200, content=held[isbn]["google" in r.url.host])
    lookup._no_cover.clear()
    client = httpx.Client(transport=httpx.MockTransport(answer))
    assert "penguinrandomhouse" in lookup.isbn_cover(client, "9780000000001")
    assert "google" in lookup.isbn_cover(client, "9780000000002")  # a stand-in is not a cover
    assert lookup.isbn_cover(client, "9780000000003") == ""  # and neither is a page of text
    lookup._no_cover.clear()



def test_a_short_barcode_is_the_long_one():
    assert codes.normalize("04252614") == codes.normalize("042100005264") == "0042100005264"
    assert codes.normalize("04252615") == ""


def test_an_isbn_says_what_language_it_is_from():
    say = codes.edition
    assert [say(c) for c in ("9781935429234", "9798400900464", "9780316399159", "0045496590420", "mtg:fin:100")] == [""] * 5
    assert say("9789792794526") == say("9786020001708") == "Indonesian"
    assert say("9789875623606") == "Spanish" and say("9784088820118") == "Japanese"


def book(title, **more):
    return dict(lookup._book(title, cats="Manga"), source="Open Library", **more)


def answers(monkeypatch, **by):
    known = {k.lstrip("_"): v for k, v in by.items()}
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(known[code]) if code in known else None, False))


def test_the_same_volume_under_another_barcode_is_asked_about_then_put_right(api, monkeypatch):
    wrong, right = "9789792794526", "9781935429234"
    foreign = book("Bloody Monday 2")
    foreign["publisher"] = "Level Comics"
    english = book("Bloody Monday 2")
    english |= {"publisher": "Kodansha Comics", "cover_url": "https://covers.openlibrary.org/b/id/1-L.jpg"}
    answers(monkeypatch, _9789792794526=foreign, _9781935429234=english)
    mine = api.post("/api/scan", json={"code": wrong}).json()["item"]
    api.patch(f"/api/items/{mine['id']}", json={"notes": "gift", "status": "done"})
    r = api.post("/api/scan", json={"code": right, "ask": True}).json()
    assert r["result"] == "twin" and r["item"]["id"] == mine["id"]
    assert api.get("/api/items").json()["total"] == 1  # nothing was added yet
    for _ in range(2):  # a resend changes nothing
        fixed = api.post(f"/api/items/{mine['id']}/barcodes", json={"code": right}).json()
    assert fixed["barcodes"] == [right] and fixed["publisher"] == "Kodansha Comics" and fixed["cover_url"]
    assert (fixed["notes"], fixed["status"], len(fixed["copies"])) == ("gift", "done", 1)
    assert api.post("/api/scan", json={"code": right, "ask": True}).json()["result"] == "owned"
    assert api.post("/api/scan", json={"code": wrong, "ask": False}).json()["result"] == "added"  # the person said it is another one
    assert api.post(f"/api/items/{mine['id']}/barcodes", json={"code": wrong}).status_code == 409


def test_a_foreign_edition_or_a_disputed_barcode_is_asked_about(api, monkeypatch):
    answers(monkeypatch, _9789875623606=book("MAR 2"), _9781591169031=book("MAR 2", doubt="Open Library says this is “Bleach 9”"))
    r = api.post("/api/scan", json={"code": "9789875623606", "ask": True}).json()
    assert r["result"] == "check" and r["edition"] == "Spanish"
    r = api.post("/api/scan", json={"code": "9781591169031", "ask": True}).json()
    assert r["result"] == "check" and "Bleach" in r["note"]
    assert api.get("/api/items").json()["total"] == 0
    assert api.post("/api/scan", json={"code": "9789875623606", "ask": True, "english": False}).json()["result"] == "added"


def test_an_unknown_barcode_can_be_matched_to_something_here(api):
    mine = api.post("/api/items", json={"library_id": lib(api, "Manga"), "title": "Old Book 1"}).json()
    unknown = api.post("/api/scan", json={"code": "9780316399159"}).json()
    assert unknown["result"] == "review"
    fixed = api.post(f"/api/items/{mine['id']}/barcodes", json={"code": "9780316399159"}).json()
    assert fixed["barcodes"] == ["9780316399159"] and fixed["title"] == "Old Book 1"
    assert api.get("/api/items").json()["total"] == 1  # the unknown one is gone
    assert api.post(f"/api/items/{mine['id']}/barcodes", json={"code": "9780316399150"}).status_code == 422


def test_sources_that_disagree_are_not_mixed():
    no = lookup.disagree
    assert no(book("Bleach, Vol. 9"), book("Bleach, Vol. 8")) and no(book("MAR, Vol. 2"), book("Cooking for One"))
    assert not no(book("Bleach, Vol. 9"), book("BLEACH 9: Fourteen Days for Conspiracy"))
    assert not no(book("Bleach, Vol. 9"), book("ブリーチ 9")) and not no(book("Frieren"), book("Frieren: Beyond Journey's End, Vol. 1"))


def shelf(monkeypatch, **books):
    """Answers for a check: what the sources know about each number."""
    known = {k.lstrip("_"): v | {"isbn": k.lstrip("_")} for k, v in books.items()}
    monkeypatch.setattr(lookup, "google_feed", lambda client, q, hint="": [dict(known[q[5:]])] if q[5:] in known else [])
    monkeypatch.setattr(lookup, "open_library", lambda *a: None)
    monkeypatch.setattr(main, "better_cover", lambda *a: (None, ""))
    monkeypatch.setattr(main.time, "sleep", lambda s: None)


def check(api, name):
    home = lib(api, name)
    api.post(f"/api/libraries/{home}/check")
    for _ in range(300):
        if not (r := api.get(f"/api/libraries/{home}/check").json())["running"]:
            return r
        threading.Event().wait(.01)
    raise AssertionError("the check never ended")


def test_a_library_can_be_checked_for_wrong_matches(api, monkeypatch, journal):
    home = lib(api, "Manga")
    add = lambda code, title, **more: api.post("/api/items", json=dict(library_id=home, title=title, code=code, cover_url="", **more)).json()["id"]
    good = add("9780345470461", "Negima! Vol. 1", series="Negima!", volume=1)
    wrong = add("9780345471208", "Negima! Vol. 2", series="Negima!", volume=2)
    lost = add("9780345471802", "Negima! Vol. 3", series="Negima!", volume=3)
    shelf(monkeypatch, _9780345470461=book("Negima!, Vol. 1", publisher="Del Rey", creators="Ken Akamatsu"), _9780345471208=book("Love Hina, Vol. 9"))
    with db.session() as con:
        con.execute("UPDATE items SET cover='x.webp'")
    r = check(api, "Manga")
    assert {x["id"]: x["why"] for x in r["left"]} == {wrong: ["Its barcode belongs to “Love Hina, Vol. 9”"], lost: ["No source knows its barcode"]}
    assert r["fixed"] == [{"id": good, "did": ["details"]}] and api.get(f"/api/items/{good}").json()["creators"] == "Ken Akamatsu"
    assert api.get(f"/api/items/{wrong}").json()["title"] == "Negima! Vol. 2"  # only the person can say which of the two is right
    assert api.get("/api/summary").json()["look"][home] == 2
    assert api.post(f"/api/items/{lost}/fine").json() == {"ok": True}
    assert [x["id"] for x in check(api, "Manga")["left"]] == [wrong]
    with db.session() as con:  # it was right with that cover, not without one
        con.execute("UPDATE items SET cover='' WHERE id=?", (lost,))
    assert [x["why"] for x in api.get(f"/api/libraries/{home}/check").json()["left"]][1] == ["It has no cover"]


def test_sources_that_contradict_each_other_dont_make_a_match_wrong(api, monkeypatch):
    item = api.post("/api/scan", json={"code": MANGA}).json()["item"]["id"]
    shelf(monkeypatch, **{"_" + MANGA: book("Naruto, Vol. 3")})
    monkeypatch.setattr(lookup, "open_library", lambda *a: book("Demon Slayer, Vol. 1"))
    with db.session() as con:
        con.execute("UPDATE items SET cover='x.webp' WHERE id=?", (item,))
    assert check(api, "Manga")["left"] == []


def test_a_source_that_stops_answering_ends_the_check_and_says_so(api, monkeypatch):
    home = lib(api, "Manga")
    for n in range(9):
        api.post("/api/items", json=dict(library_id=home, title=f"Bleach {n}", code=codes.isbn10_to_13(f"14215{n:04d}")))
    shelf(monkeypatch)
    asked = []

    def busy(client, q, hint=""):
        asked.append(q)
        raise lookup.SourceBusy("no")
    monkeypatch.setattr(lookup, "google_feed", busy)
    r = check(api, "Manga")
    assert r["whole"] is False and len(asked) == 6


def test_a_check_finds_a_cover_and_leaves_the_persons_own(api, monkeypatch):
    from PIL import ImageDraw
    good, page = photo_of(400, 600), Image.new("RGB", (400, 600), (238, 230, 210))
    ImageDraw.Draw(page).rectangle((90, 200, 300, 320), fill=(60, 55, 45))
    out = BytesIO()
    page.save(out, "PNG")
    item = api.post("/api/scan", json={"code": MANGA}).json()["item"]["id"]
    better = main.better_cover
    shelf(monkeypatch, **{"_" + MANGA: book("Demon Slayer, Vol. 1")})
    monkeypatch.setattr(main, "better_cover", better)
    own = []
    monkeypatch.setattr(lookup, "publisher_covers", lambda client, isbn: iter(own))
    monkeypatch.setattr(lookup, "google_cover", lambda client, isbn: iter(["https://books.google.com/a"]))
    monkeypatch.setattr(main, "download", lambda url, trusted: {"https://images.penguinrandomhouse.com/b": good}.get(url, out.getvalue()))
    r = check(api, "Manga")
    assert r["left"][0]["why"] == ["It has no cover"]  # a page from inside is no better than nothing
    own.append("https://images.penguinrandomhouse.com/b")
    r = check(api, "Manga")
    assert r["left"] == [] and r["fixed"][0]["did"] == ["cover"]
    api.post(f"/api/items/{item}/cover", json={"photo": base64.b64encode(out.getvalue()).decode()})  # they want the page after all
    mine = api.get(f"/api/items/{item}").json()["cover"]
    r = check(api, "Manga")
    assert r["left"] == [] and api.get(f"/api/items/{item}").json()["cover"] == mine


def test_bad_pictures_are_told_from_covers():
    art = Image.open(BytesIO(photo_of(400, 600)))
    assert covers.fault(art) == "" and covers.brighten(art) is art
    dim = art.point(lambda v: v // 2)
    assert covers.fault(dim) == "dark" and covers.fault(covers.brighten(dim)) == ""
    assert covers.fault(art.resize((128, 192))) == "small"
    assert covers.fault(Image.new("RGB", (400, 600), (230, 220, 190))) == "page"


def test_a_gray_cover_is_never_swapped_for_the_manga_of_a_novel(api, monkeypatch):
    novel = dict(title="Tanya, Vol. 6 (light novel)", subtitle="", series="Tanya", volume=6, creators="", cover="")
    manga = dict(book("Tanya, Vol. 6 (manga)"), isbn="9780316512442")
    asked = []
    monkeypatch.setattr(lookup, "google_feed", lambda client, q, hint="": asked.append(q) or [manga])
    monkeypatch.setattr(lookup, "publisher_covers", lambda client, isbn: iter(["https://a/" + isbn] if isbn == manga["isbn"] else []))
    monkeypatch.setattr(lookup, "google_cover", lambda *a: iter([]))
    monkeypatch.setattr(main, "download", lambda url, trusted: photo_of(400, 600) if "//a/" in url else b"")
    assert main.better_cover(None, novel, ["9780316560719"], "light_novel") == (None, "none")
    assert main.better_cover(None, novel | {"title": "Tanya, Vol. 6"}, ["9780316560719"], "manga")[1] == ""
    out = BytesIO()
    Image.new("RGB", (400, 600), (200, 200, 200)).save(out, "WEBP")
    (db.COVERS / "gray.webp").write_bytes(out.getvalue())
    asked.clear()
    assert main.better_cover(None, novel | {"cover": "gray.webp"}, ["9780316560719"], "light_novel") == (None, "page")
    assert asked == []  # it has a cover, so other editions are not even looked at


# What the list of games really answers, on the day each of these went wrong in a real collection: (name, other names, consoles, has a cover)
REAL_GAMES = [
    ("Kingdom Hearts HD 1.5 + 2.5 Remix", ["KH 1.5+2.5 ReMIX", "Kingdom Hearts HD I.5 + II.5 Remix"], ["PlayStation 4", "Xbox One"]),
    ("Kingdom Hearts HD 1.5 + 2.5 Remix: Cloud Version", [], ["Nintendo Switch"]),
    ("Kirby and the Forgotten Land", [], ["Game Boy Color", "Web browser"]), ("Kirby and the Forgotten Land", ["Kirby et le monde oublié"], ["Nintendo Switch"]),
    ("Dissidia Duodecim Prologus: Final Fantasy", ["Dissidia 012 Prologus Final Fantasy", "Dissidia 012 Prologus: Final Fantasy"], ["PlayStation Portable"]),
    ("Assassin's Creed Chronicles: Trilogy Pack", [], ["PlayStation 4", "PlayStation Vita"]), ("Assassin's Creed Chronicles: China", [], ["PlayStation 4"]),
    ("Assassin's Creed Chronicles: India", [], ["PlayStation 4"]), ("Assassin's Creed Chronicles: Russia", [], ["PlayStation 4"]),
    ("Taiko no Tatsujin: Rhythmic Adventure Pack", ["太鼓の達人 ドコどんRPGパック！"], ["Nintendo Switch"]), ("Taiko no Tatsujin: Drum 'n' Fun!", [], ["Nintendo Switch"]),
    (".Hack//G.U. Vol. 1: Rebirth", [".hack//G.U. Vol. 1: Rebirth"], ["PlayStation 2"]), ("Steins;Gate Re:Boot", [], ["Nintendo Switch 2"]), ("Steins;Gate Re:Boot - Limited Edition", [], ["Nintendo Switch 2"]),
    ("God of War Ragnarök", [], ["PlayStation 5"]), ("Persona 3 Reload: BGM Set", [], ["PlayStation 5"]), ("Persona 3 Reload", [], ["PlayStation 5"]),
    ("Dragon Quest Heroes: The World Tree's Woe and the Blight Below", [], ["PlayStation 4"]), ("Pikmin²", ["Pikmin 1²"], ["Nintendo Switch"]),
    ("Final Fantasy VII", [], ["PlayStation"]), ("Final Fantasy VII Remake", [], ["PlayStation 4"]), ("Lara Croft Tomb Raider: Anniversary", [], ["PlayStation Portable"]),
]


@pytest.fixture
def real_games(monkeypatch):
    def search(client, q, exact=False):
        q = q.replace("Ragnarok", "Ragnarök")  # it knows accents
        words = [w for w in re.findall(r"\w+", q.casefold()) if len(w) > 1]
        said = lambda n: q.casefold() == n.casefold() if exact else all(w in re.findall(r"\w+", n.casefold()) for w in words)
        return [dict(kind="game", title=n, names=more, platforms=on, cover_url=f"https://images.igdb.com/{i}.jpg", description="", publisher="", creators="", released="")
                for i, (n, more, on) in enumerate(REAL_GAMES) if any(map(said, [n] + more * exact))]
    monkeypatch.setattr(lookup, "igdb_search", search)


@pytest.mark.parametrize("title, platform, game", [
    ("Kingdom Hearts HD I.5 + II.5 Remix", "PlayStation 4", "Kingdom Hearts HD 1.5 + 2.5 Remix"), ("Dissidia 012 Prologus: Final Fantasy", "PSP", "Dissidia Duodecim Prologus: Final Fantasy"),
    ("Assassin's Creed Chronicles", "PlayStation 4", "Assassin's Creed Chronicles: Trilogy Pack"), ("STEINS;GATE RE:BOOT: SteelBook Edition", "Nintendo Switch 2", "Steins;Gate Re:Boot"),
    ("God of War: Ragnarok", "PlayStation 5", "God of War Ragnarök"), ("Persona 3 Reload [Digital Deluxe Edition]", "PlayStation 5", "Persona 3 Reload"),
    ("Dragon Quest Heroes: The World Tree's Woe", "PlayStation 4", "Dragon Quest Heroes: The World Tree's Woe and the Blight Below"), ("Tomb Raider: Anniversary", "PSP", "Lara Croft Tomb Raider: Anniversary"),
    ("Final Fantasy 7", "PlayStation", "Final Fantasy VII"), ("Pikmin 1 + 2", "Nintendo Switch", None), ("Taiko no Tatsujin: Tokoton RPG Pack", "Nintendo Switch", None)])
def test_which_game_it_is(real_games, title, platform, game):
    from app import games
    assert (games.find(None, title, platform)[0] or {}).get("title") == game


def test_two_games_of_one_name_are_told_apart_by_console(real_games):
    from app import games
    assert games.find(None, "Kirby and the Forgotten Land", "Nintendo Switch")[0]["platforms"] == ["Nintendo Switch"]
    assert games.find(None, "Kirby and the Forgotten Land", "PlayStation 5")[0] is None  # neither is on it, so neither is taken


def test_an_unknown_game_says_what_comes_closest(real_games, api, monkeypatch):
    monkeypatch.setattr(main.boxes, "find", lambda *a, **k: [])
    monkeypatch.setattr(main.keys, "status", lambda: {"igdb": {"on": True}})
    home = lib(api, "Video Games")
    add = lambda title, platform: api.post("/api/items", json={"library_id": home, "title": title, "platform": platform}).json()["id"]
    lost = add("Taiko no Tatsujin: Tokoton RPG Pack", "Nintendo Switch")
    main.tend(lost, None)
    why = {j["id"]: j for j in api.get(f"/api/libraries/{home}/check").json()["left"]}
    assert "closest is “Taiko no Tatsujin: Rhythmic Adventure Pack”" in why[lost]["why"][0] and why[lost]["saw"] == "Taiko no Tatsujin: Rhythmic Adventure Pack"
    a, b, other = add("LocoRoco (Platinum)", "PSP"), add("LocoRoco [PSP Essentials]", "PSP"), add("LocoRoco", "PlayStation 4")
    why = {j["id"]: j["why"] for j in api.get(f"/api/libraries/{home}/check").json()["left"]}
    assert any("LocoRoco [PSP Essentials]" in w for w in why[a]) and any("(Platinum)" in w for w in why[b]) and not any("is here too" in w for w in why[other])
    api.post(f"/api/items/{a}/fine")
    assert not any("is here too" in w for j in api.get(f"/api/libraries/{home}/check").json()["left"] if j["id"] == a for w in j["why"])


def test_without_a_key_it_says_what_is_missing(api, monkeypatch):
    monkeypatch.setattr(main.keys, "status", lambda: {"igdb": {"on": False}})
    home = lib(api, "Video Games")
    api.post("/api/items", json={"library_id": home, "title": "Quest", "platform": "PSP"})
    assert "IGDB key" in api.get(f"/api/libraries/{home}/check").json()["left"][0]["why"][0]


def test_the_cover_of_a_namesake_is_replaced(api, monkeypatch):
    from io import BytesIO
    from PIL import Image
    def picture(seed):
        img = Image.new("RGB", (300, 400))
        for n in range(12):
            img.paste(((n * 83 * seed) % 255, (n * 47 * seed) % 255, n * 20), ((n * 61 * seed) % 220, (n * 97 * seed) % 320, (n * 61 * seed) % 220 + 80, (n * 97 * seed) % 320 + 80))
        img.save(out := BytesIO(), "PNG", compress_level=0)
        return out.getvalue()
    web = {"https://images.igdb.com/old.jpg": picture(3), "https://images.igdb.com/new.jpg": picture(7)}
    monkeypatch.setattr(main, "download", lambda url, *a: web[url])
    monkeypatch.setattr(main.boxes, "find", lambda *a, **k: [])
    monkeypatch.setattr(main.keys, "status", lambda: {"igdb": {"on": True}})
    game = lambda on, url: dict(title="Shadow", names=[], platforms=[on], cover_url=f"https://images.igdb.com/{url}.jpg")
    monkeypatch.setattr(lookup, "igdb_search", lambda client, q, exact=False: [game("PlayStation 2", "old"), game("PlayStation 4", "new")])
    home, got = lib(api, "Video Games"), {}
    for console in ("PlayStation 4", "PlayStation 2"):
        me = api.post("/api/items", json={"library_id": home, "title": "Shadow", "platform": console}).json()["id"]
        was = main.keep_cover(me, "", main.shrink(web["https://images.igdb.com/old.jpg"]))
        main.tend(me, None)
        got[console] = api.get(f"/api/items/{me}").json()["cover"] == was
    assert got == {"PlayStation 4": False, "PlayStation 2": True}


def test_a_shops_title_becomes_the_games_own_name():
    from app import games
    assert games.with_edition("Steins;Gate Re:Boot", "STEINS;GATE RE:BOOT: SteelBook Edition") == "Steins;Gate Re:Boot [SteelBook Edition]"
    assert games.with_edition("Xenoblade Chronicles X: Definitive Edition", "Xenoblade Chronicles X: Definitive Edition") == "Xenoblade Chronicles X: Definitive Edition"
    assert games.with_edition("The Legend of Zelda: Ocarina of Time", "Nintendo™ The Legend of Zelda: Ocarina of Time") == "The Legend of Zelda: Ocarina of Time"
    assert games.names("Nintendo™ The Legend of Zelda: Ocarina of Time")[1] == "The Legend of Zelda: Ocarina of Time"


def test_publishers_name_their_pictures_by_number():
    assert codes.isbn13_to_10("9781421523552") == "1421523558" and codes.valid_isbn10(codes.isbn13_to_10("9781974752720"))


def test_every_barcode_leaves_a_line_in_the_log(api, journal):
    for code in (MANGA, MANGA, "9780316399159"):
        api.post("/api/scan", json={"code": code, "ask": True})
    r = problems.triage()
    assert [b["result"] for b in r["barcodes"]] == ["not_found", "owned", "added"] and not r["problems"]
    assert r["barcodes"][-1]["code"] == MANGA and "Demon Slayer" in r["barcodes"][-1]["title"]


def test_a_book_goes_where_the_rest_of_its_series_is(api, monkeypatch):
    def plain(title, publisher):
        return dict(lookup._book(title, publisher=publisher), source="Open Library")
    manga, novels = lib(api, "Manga"), lib(api, "Light Novels")
    for n in range(1, 7):
        api.post("/api/items", json={"library_id": manga, "title": f"Initial D Omnibus {n}", "series": "Initial D Omnibus", "volume": n, "publisher": "Kodansha Comics"})
    api.post("/api/items", json={"library_id": manga, "title": "Solo Leveling 1", "series": "Solo Leveling", "volume": 1, "publisher": "Yen Press"})
    api.post("/api/items", json={"library_id": novels, "title": "Solo Leveling 1", "series": "Solo Leveling", "volume": 1, "publisher": "Yen On"})
    where = {}
    for code, d in (("9798888776049", plain("Initial D Omnibus 12", "Kodansha Comics")), ("9780316399159", plain("Solo Leveling, Vol. 2", "Yen On")),
                    ("9781935429234", plain("Something New 1", "Kodansha Comics")), ("9781591169031", plain("A Memoir", "Knopf"))):
        monkeypatch.setattr(lookup, "by_code", lambda con, c, hint="", d=d: (dict(d), False))
        where[d["title"]] = api.post("/api/scan", json={"code": code, "ask": True}).json()["item"]["library_id"]
    assert where == {"Initial D Omnibus 12": manga, "Solo Leveling, Vol. 2": novels, "Something New 1": manga, "A Memoir": lib(api, "Books")}


FEED = """<feed xmlns='http://www.w3.org/2005/Atom' xmlns:dc='http://purl.org/dc/terms'><entry><dc:creator>Will Wight</dc:creator><dc:date>2023-03-14</dc:date>
<dc:format>0 pages</dc:format><dc:format>book</dc:format><dc:identifier>x</dc:identifier><dc:identifier>ISBN:1959001337</dc:identifier><dc:language>en</dc:language>
<dc:subject>Fiction</dc:subject><dc:title>Unsouled (6x9 Trade Paperback 2nd Ed)</dc:title><dc:title>Cradle, Volume One</dc:title></entry></feed>"""
MODS = """<r><mods xmlns="http://www.loc.gov/mods/v3"><titleInfo><nonSort>The </nonSort><title>Martian</title><subTitle>a novel</subTitle></titleInfo>
<name><namePart>Weir, Andy</namePart></name><originInfo><dateIssued>2026</dateIssued><edition>Deluxe hardcover edition.</edition></originInfo>
<originInfo><agent><namePart>Ballantine Books,</namePart></agent></originInfo><physicalDescription><extent>369 pages maps 24 cm</extent></physicalDescription></mods></r>"""


def test_books_are_found_without_a_key(api, monkeypatch):
    import httpx
    monkeypatch.undo()
    monkeypatch.setattr(lookup, "isbn_cover", lambda *a: "")
    shop = {"items": [{"title": "Odd Book (Signed) - by Jo Doe (Hardcover)", "publisher": "Small Press", "category": "Media > Books"}]}

    def web(r):
        if r.url.host == "www.google.com":
            return httpx.Response(200, text=FEED)
        if r.url.host == "lx2.loc.gov":
            return httpx.Response(200, text=MODS if "9798217300556" in str(r.url) else "<r/>")
        return httpx.Response(200, json=shop if "upcitemdb" in r.url.host else {})
    real = httpx.Client
    monkeypatch.setattr(lookup.httpx, "Client", lambda **k: real(transport=httpx.MockTransport(web)))
    with db.session() as con:
        con.execute("DELETE FROM lookup_cache")
        a, _ = lookup.by_code(con, "9781959001331")
        b, _ = lookup.by_code(con, "9798217300556")  # Google answers with another book, which doesn't count
        c, _ = lookup.by_code(con, "9780316399159")
    assert (a["title"], a["creators"], a["pages"], a["source"]) == ("Unsouled", "Will Wight", None, "Google Books")
    assert (b["title"], b["creators"], b["publisher"], b["pages"]) == ("The Martian (Deluxe hardcover edition)", "Andy Weir", "Ballantine Books", 369)
    assert (c["title"], c["creators"], c["source"]) == ("Odd Book (Signed)", "Jo Doe", "UPCitemdb")


def test_an_unknown_book_is_not_added_until_someone_says_what_it_is(api):
    r = api.post("/api/scan", json={"code": "9780316399159", "ask": True}).json()
    assert r["result"] == "not_found" and api.get("/api/items").json()["total"] == 0


def test_a_wrong_book_can_be_matched_again(api, monkeypatch):
    monkeypatch.setattr(main, "cover_from", lambda *a: None)
    mine = api.post("/api/scan", json={"code": MANGA}).json()["item"]
    api.patch(f"/api/items/{mine['id']}", json={"notes": "signed", "status": "done"})
    r = api.post(f"/api/items/{mine['id']}/match", json={"title": "The Martian", "creators": "Andy Weir", "isbn": "9780553418026", "library_id": lib(api, "Books")}).json()
    assert (r["title"], r["creators"], r["series"], r["volume"], r["library_id"]) == ("The Martian", "Andy Weir", "", None, lib(api, "Books"))
    assert (r["notes"], r["status"], len(r["copies"]), r["barcodes"]) == ("signed", "done", 1, [MANGA])
    assert api.post(f"/api/items/{mine['id']}/match", json={}).status_code == 422


def test_a_search_says_where_each_book_would_go(api, monkeypatch):
    monkeypatch.setattr(lookup, "by_title", lambda con, q, kind="": [lookup._book("Frieren 3", cats="Manga"), lookup._book("The Martian")])
    assert [r["library_id"] for r in api.get("/api/search?q=x").json()["results"]] == [lib(api, "Manga"), lib(api, "Books")]


def test_a_missing_volume_number_is_filled_in_or_asked_about(api, monkeypatch):
    assert lookup.split_volume("Initial D Omnibus", "2") == ("Initial D Omnibus", 2)
    for n in (1, 2):
        api.post("/api/items", json={"library_id": lib(api, "Manga"), "title": f"Barakamon {n}", "series": "Barakamon", "volume": n})
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (book("Barakamon"), False))
    r = api.post("/api/scan", json={"code": "9780316399159", "ask": True}).json()
    assert r["result"] == "check" and "volume" in r["note"]
    monkeypatch.undo()
    with db.session() as con:
        monkeypatch.setattr(lookup, "google", lambda *a: [book("Barakamon", isbn="9780316336093")])
        monkeypatch.setattr(lookup, "open_library", lambda *a: book("Barakamon, Vol. 10"))
        monkeypatch.setattr(lookup, "isbn_cover", lambda *a: "")
        d, _ = lookup.by_code(con, "9780316336093")
    assert (d["title"], d["volume"], d["source"]) == ("Barakamon, Vol. 10", 10, "Open Library")


def test_a_book_as_google_describes_it_can_be_saved(api, monkeypatch):
    """The answer of a source goes all the way into the database, with everything a source adds to it."""
    import httpx
    from xml.etree import ElementTree
    monkeypatch.setattr(lookup, "_get", lambda *a, **k: ElementTree.fromstring(FEED))
    d = lookup.google_feed(httpx.Client(), "x")[0]
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(d, doubt=""), False))
    r = api.post("/api/scan", json={"code": "9781959001331", "ask": True}).json()
    assert r["result"] == "added" and r["item"]["title"] == "Unsouled"
    bare = api.post("/api/items", json={"library_id": lib(api, "Books"), "title": "Bare", "code": "9781646511501"}).json()
    main.enrich(pause=0)
    assert api.get(f"/api/items/{bare['id']}").json()["creators"] == "Will Wight"
    found = api.get("/api/search?q=unsouled").json()["results"][0]
    r = api.post("/api/items", json={k: v for k, v in found.items() if k not in ("kind", "source")} | {"code": "9780553418026"})
    assert r.status_code == 201 and r.json()["barcodes"] == ["9780553418026"]


def photo_of(*size, color=(200, 40, 30), side=False) -> bytes:
    """A flat cover, or a book standing at an angle on white, with a blue square in the middle of its front."""
    from io import BytesIO
    from PIL import Image, ImageDraw
    img = Image.new("RGB", size, "white" if side else color)
    w, h = size
    d = ImageDraw.Draw(img)
    if side:
        d.polygon([(w * .06, h * .08), (w * .76, h * .03), (w * .76, h * .97), (w * .06, h * .92)], fill=color)
        d.polygon([(w * .765, h * .03), (w * .92, h * .07), (w * .92, h * .93), (w * .765, h * .97)], fill=(30, 40, 40))
    d.rectangle((w * .3, h * .4, w * .5, h * .6), fill=(20, 40, 200))
    for n in range(400):  # enough detail to be a believable picture
        x, y = w * .2 + n * 37 % (w * .4), h * .2 + n * 53 % (h * .6)
        d.line((x, y, x + 9, y + 5), fill=(n % 255, 90, 60))
    out = BytesIO()
    img.save(out, "PNG")
    return out.getvalue()


def test_a_book_seen_from_the_side_is_turned_to_the_front():
    from io import BytesIO
    from PIL import Image
    from app import covers
    side = Image.open(BytesIO(photo_of(600, 900, side=True)))
    corners = covers.side_view(side)
    assert all(abs(a - b) < .02 for got, want in zip(corners, [(.06, .08), (.76, .03), (.76, .97), (.06, .92)]) for a, b in zip(got, want))
    front = Image.open(BytesIO(main.shrink(photo_of(600, 900, side=True), book=True)))
    assert abs(front.height / front.width - 1.48) < .02
    edges = [front.getpixel((x, y)) for x in (3, front.width - 4) for y in (3, front.height // 2, front.height - 4)]
    assert all(r > 150 and b < 90 for r, _, b in edges)  # the front fills it, with no white and no page edges
    for flat in (photo_of(600, 900), photo_of(600, 900, color=(255, 255, 255))):
        assert covers.side_view(Image.open(BytesIO(flat))) is None  # nothing flat is ever bent


def test_the_cover_alone_can_be_changed(api, monkeypatch):
    import base64
    urls = []
    monkeypatch.setattr(main, "download", lambda url, trusted: urls.append(url) or photo_of(600, 900, side=True))
    mine = api.post("/api/scan", json={"code": MANGA}).json()["item"]
    monkeypatch.setattr(lookup, "by_title", lambda *a: [dict(lookup._book("Demon Slayer 1", publisher="VIZ", released="2018-07"), isbn="9780316399159"),
                                                       dict(lookup._book("Demon Slayer 2"), isbn="9781646511501")])
    monkeypatch.setattr(lookup, "isbn_covers", lambda client, isbn: iter([f"https://books.google.com/{isbn}"]))
    choices = api.get(f"/api/items/{mine['id']}/covers").json()["covers"]
    assert len(choices) == 1 and choices[0]["corners"]  # they all look the same, so one is enough
    assert not any("9781646511501" in u for u in urls)  # another volume is not another edition
    path = f"/api/items/{mine['id']}/cover"
    seen = api.post(path, json={"url": choices[0]["url"], "corners": choices[0]["corners"], "save": False}).json()
    assert base64.b64decode(seen["picture"])[8:12] == b"WEBP" and not api.get(f"/api/items/{mine['id']}").json()["cover"]
    first = api.post(path, json={"photo": base64.b64encode(photo_of(300, 450)).decode()}).json()
    second = api.post(path, json={"photo": base64.b64encode(photo_of(300, 450, color=(10, 120, 10))).decode()}).json()
    assert second["cover"] and second["cover"] != first["cover"] and second["title"] == mine["title"]
    assert not (db.COVERS / first["cover"]).exists() and (db.COVERS / second["cover"]).exists()
    turned = api.post(path, json={"corners": [[.1, .1], [.9, .1], [.9, .9], [.1, .9]]}).json()
    assert turned["cover"] != second["cover"]
    for bad in ({"photo": "bm90IGEgcGljdHVyZQ=="}, {"photo": "%%"}, {"corners": [[0, 0], [9, 0], [1, 1], [0, 1]]}, {"corners": [[0, 0]]}, {"corners": [[0, 0]] * 4}):
        assert api.post(path, json=bad).status_code == 422
    monkeypatch.undo()
    assert api.post(path, json={"url": "https://192.168.1.1/x.jpg"}).status_code in (401, 422)


@pytest.fixture
def sites(monkeypatch):
    """The publishers' own pages, by address. Nothing else is there."""
    pages = {}
    monkeypatch.setattr(volumes, "_page", lambda client, url: pages.get(url, ""))
    monkeypatch.setattr(volumes, "_lists", {})
    monkeypatch.setattr(volumes, "_wiki", lambda client, search: [])
    return pages


real_wiki = volumes._wiki


def test_a_publishers_own_list_finds_the_next_volumes(sites, monkeypatch):
    monkeypatch.setattr(lookup, "google_feed", lambda *a: [])
    loc = lambda t: f"<loc>https://yenpress.com/titles/{t}</loc>"
    sites["https://yenpress.com/sitemap.xml"] = "".join(map(loc, (
        "9780000000064-lord-of-cats-vol-1-5", "9780000000019-lord-of-cats-vol-1", "9780000000026-lord-of-cats-vol-2", "9780000000033-lord-of-cats-vol-2", "9780000000040-lord-of-cats-vol-3-manga", "9780000000057-lord-of-cats-vol-4")))
    sites["https://yenpress.com/titles/9780000000026-lord-of-cats-vol-2"] = "<p>Series Lord of Cats ISBN 9780000000026 <b>Release Date</b> Jan 16, 2024</p>"  # the audiobook
    sites["https://yenpress.com/titles/9780000000033-lord-of-cats-vol-2"] = "<p>Trim Size 5 ISBN 9780000000033 <b>Release Date</b> <i>Sep 06, 2022</i></p>"
    sites["https://yenpress.com/titles/9780000000057-lord-of-cats-vol-4"] = "<p>Trim Size 5 <b>Release Date</b> Feb 09, 2999</p>"
    one = dict(title="Lord of Cats, Vol. 1 (Volume 1)", series="Lord of Cats", volume=1, publisher="Yen On", isbn="9780000000019")
    assert [(v["volume"], v["released"], v["isbn"]) for v in volumes.later(None, [one], ["light_novel"], pause=0)] == [(2, "2022-09-06", "9780000000033"), (4, "2999-02-09", "9780000000057")]
    assert volumes.place_of(None, "Lord of Cats: The Tale of a Thousand Naps", "Yen On", "9780000000019") == ("Lord of Cats", 1)
    sites["https://sevenseasentertainment.com/series-sitemap.xml"] = "<loc>https://sevenseasentertainment.com/series/thunder-puppets-omnibus/</loc>"
    book = lambda t, d, i: f'<a class="series-volume" href="x"> <h3>{t}</h3> <b>Release Date</b>: {d}</br> <b>ISBN:</b> {i} </a>'
    sites["https://sevenseasentertainment.com/series/thunder-puppets-omnibus/"] = book("Thunder Puppets Omnibus I (Vol. 1-2)", "Dec 06, 2022", "978-1-68579-335-7") + book("Thunder Puppets Omnibus II (Vol. 3-4)", "Jan 24, 2023", "978-1-68579-336-4")
    guide = book("Thunder Puppets Series Guide: Remember", "Apr 08, 2025", "978-1-68579-337-1") + book("Thunder Puppets: A Letter from Bao Vol. 1", "Jul 01, 2025", "978-1-68579-338-8")
    sites["https://sevenseasentertainment.com/series/thunder-puppets-omnibus/"] += guide
    own = dict(title="Thunder Puppets Omnibus I", series="Thunder Puppets", volume=1, publisher="Seven Seas", isbn="9781685793357")
    assert [(v["volume"], v["released"]) for v in volumes.later(None, [own], ["manga"], pause=0)] == [(2, "2023-01-24")]
    assert volumes.later(None, [own | {"isbn": "9781685790000"}], ["manga"], pause=0) == []  # another book with that name


def test_one_more_than_the_last_volume_is_a_volume_too(sites, monkeypatch):
    monkeypatch.setattr(lookup, "google_feed", lambda *a: [])
    sites["https://yenpress.com/sitemap.xml"] = "".join(f"<loc>https://yenpress.com/titles/{t}</loc>" for t in ("9780000000019-village-vol-18", "9780000000026-village-vol-18-1"))
    sites["https://yenpress.com/titles/9780000000026-village-vol-18-1"] = "Trim Size 5 Release Date Jul 28, 2020"
    mine = [dict(title="Village, Vol. 18", series="Village", volume=18, publisher="Yen Press", isbn="9780000000019")]
    assert [(v["volume"], v["released"]) for v in volumes.later(None, mine, ["manga"], pause=0)] == [(19, "2020-07-28")]


def test_wikipedia_knows_series_that_shops_forgot(sites, monkeypatch):
    row = lambda n, day, isbn: f"{{{{Graphic novel list\n | VolumeNumber = {n}\n | RelDate = May 1, 1999\n | LicensedRelDate = {day}\n | LicensedISBN = {isbn}\n}}}}\n"
    # A book that has two volumes in it, an older number of ten digits, and then a spin-off on the same page.
    page = "".join((row(1, "2003-05-03<ref>x</ref>", "978-1-59116-968-0"), row(2, "14 August 2003", "1-59116-970-4"), row(3, "June 10, 2004<br />July 1, 2004 (UK)", "978-1-59116-971-0"),
                    row(4, "—", "—"), row(5, "June 10, 2005", "978-1-59116-972-7"), row(1, "June 10, 2006", "978-1-59116-973-4")))
    asked = []
    class Web:
        def get(self, url, params=None, **_):
            asked.append(params["gsrsearch"])
            return httpx.Response(status, json={"query": {"pages": [{"title": "Other"}, {"title": "Kekkai", "revisions": [{"slots": {"main": {"content": page}}}]}]}})
    status = 200
    monkeypatch.setattr(volumes, "_wiki", real_wiki)
    monkeypatch.setattr(lookup, "google_feed", lambda *a: [])
    mine = [dict(title="Kekkai, Vol. 01 (Kekkai, #1)", series="Kekkai", volume=1, publisher="VIZ Media LLC", isbn="9781591169680")]
    assert [(v["volume"], v["released"], v["isbn"]) for v in volumes.later(Web(), mine, ["manga"], pause=0)] == [(2, "2003-08-14", "9781591169703"), (3, "2004-06-10", "9781591169710")]
    assert asked == ["Kekkai chapters volumes manga"]
    assert volumes.later(Web(), [mine[0] | {"volume": 2}], ["manga"], pause=0) == []  # their first is the second here, so it is another edition
    assert volumes.later(Web(), [mine[0] | {"isbn": "9780000000002"}], ["manga"], pause=0) == []
    page = "".join(row(n, "May 3, 2003", i) for n, i in ((1, "978-1-59116-968-0"), (2, "978-1-59116-968-0"), (3, "978-1-59116-970-3"), (4, "978-1-59116-970-3")))
    assert volumes.later(Web(), mine, ["manga"], pause=0) == []  # two in one, so the next is not their second
    assert volumes.wiki_rows(row(1, "June 10, 2006 (digital)", "978-1-59116-973-4"))[0]["isbn"] == ""
    # Numbered as in Japan, with every other English book beside it: their third is the fifth here.
    page = "".join(row(n, f"June 10, {2024 + n}", i) for n, i in ((1, "978-1-59116-968-0"), (2, "978-1-59116-970-3"), (3, "978-1-59116-971-0")))
    shop = [dict(lookup._book("Kekkai, Vol. 5", publisher="VIZ Media LLC", released="2026", cats="Comics", language="en"), isbn="9781591169710")]
    monkeypatch.setattr(lookup, "google_feed", lambda client, q: shop if q == "isbn:9781591169710" else [])
    assert volumes.later(Web(), mine, ["manga"], pause=0) == []
    status = 429
    with pytest.raises(volumes.Partly):
        volumes.later(Web(), mine, ["manga"], pause=0)


def test_a_book_with_a_maker_goes_before_one_without(sites, monkeypatch):
    book = lambda who, day, isbn: dict(lookup._book("House Cat, Vol. 2", publisher=who, released=day, cats="Comics", language="en"), isbn=isbn)
    monkeypatch.setattr(lookup, "google_feed", lambda *a: [book("", "2020-07-27", "9798670065368"), book("VIZ Media LLC", "2020-09-15", "9781974717675")])
    mine = [dict(title="House Cat, Vol. 1", series="House Cat", volume=1, publisher="VIZ Media LLC", isbn="9781974709403")]
    assert [v["isbn"] for v in volumes.later(None, mine, ["manga"], pause=0)] == ["9781974717675"]


def test_a_list_that_stops_early_is_noticed():
    """How Kekkaishi stopped at 16 of 35, and Drops of God went on to 41, without anybody knowing."""
    v = lambda *ns, day="2009-01-01": [{"volume": n, "released": day, "title": "", "isbn": str(n)} for n in ns]
    seen = {"from": "Google Books", "by": "ANN", "url": "", "other": v(2, 3, 4, 5), "gone": []}
    say = lambda now, **more: [d["say"] for d in lists.doubts(now, seen | more, lists.EMPTY | more.get("r", {}))]
    assert say(v(2, 3, 4, 5)) == [] and say(v(2, 3, 4, 5) + v(6, day="2999-01-01")) == []
    assert say(v(2)) == ["ANN also lists 3 to 5."] and say(v(2), r={"right": ["ANN also lists 3 to 5."]}) == []
    assert say(v(2), r={"never": [3]}) == ["ANN also lists 4 and 5."] and say(v(2), r={"last": 2, "on": "2026-01-01"}) == []
    assert lists.doubts(v(2, 3), seen, lists.EMPTY)[0]["add"] == v(4, 5)
    assert say(v(2, 3, 4, 5, 6)) == [] and lists.alone(v(2, 3, 4, 5, 6), seen) == {6}
    assert say(v(2, 3, 4, 5), gone=v(2, 8)) == ["8 was listed before, and no longer is."]
    same = [{"volume": n, "released": day, "title": "", "isbn": isbn} for n, day, isbn in ((2, "2009-01-01", "a"), (3, "2999-01-01", "b"), (4, "2009-01-01", "c"), (5, "2009-01-01", "b"))]
    assert say(same) == ["3 is said to be still to come, but 5 is out.", "3 and 5 are one and the same book."]
    nobody = {"by": "", "from": "", "other": []}
    assert len(say([], **nobody)) == 1 and say([], **nobody | {"from": "Yen Press"}) == [] and say([], **nobody, r={"last": 1}) == []


def test_another_source_is_asked_about_the_same_edition(sites):
    sold = lambda n, form="GN", name="Kekkai": f'<release date="2009-01-{n:02d}" href="https://x" ean="97800000000{n:02d}">{name} ({form} {n})</release>'
    sites[volumes.NEWS + "Kekkai"] = '<ann><manga id="7">other</manga><manga id="5008" gid="1">' + "".join(map(sold, range(1, 4))) + sold(4, "eBook") + sold(5, name="Kekkai [UK]") + "</manga></ann>"
    mine = [dict(title="Kekkai, Vol. 1", series="Kekkai", volume=1, publisher="VIZ", isbn="9780000000001")]
    seen = volumes.second_look(None, mine, [])
    assert [x["volume"] for x in seen["other"]] == [2, 3] and seen["by"] == "Anime News Network" and seen["url"].endswith("manga.php?id=5008")
    assert volumes.second_look(None, [mine[0] | {"volume": 2}], []) == {"by": "", "other": [], "url": ""}  # counted differently there


def test_what_the_person_says_goes_before_every_source(api, monkeypatch):
    home = lib(api, "Manga")
    for n in (1, 2, 5):
        api.post("/api/items", json={"library_id": home, "title": f"Zel, Vol. {n}", "series": "Zel", "volume": n})
    v = lambda *ns, day="2009-01-01": [{"volume": n, "released": day, "title": "", "isbn": f"x{n}"} for n in ns]
    found = [v(6, 7, 8) + v(11, day="2999-01-01")]
    monkeypatch.setattr(volumes, "later", lambda *a, said, **k: said.append("Google Books") or found[0])
    monkeypatch.setattr(volumes, "second_look", lambda *a: {"by": "ANN", "url": "https://ann", "other": v(6, 7, 8, 9)})
    monkeypatch.setattr(main, "preview_covers", lambda: None)
    main.newer(pause=0)
    at = {"library_id": home, "series": "Zel"}
    get = lambda: api.get("/api/volumes", params=at).json()
    says = lambda **k: api.put("/api/volumes", json=at | k)
    nums = lambda: [x["volume"] for x in get()["later"]]
    assert nums() == [6, 7, 8, 11] and get()["missing"] == [3, 4] and get()["source"] == "Google Books" and get()["url"] == "https://ann"
    assert [d["say"] for d in get()["doubts"]] == ["ANN also lists 9."] and api.get("/api/summary").json()["unsure"][home]["zel"] == ["ANN also lists 9."]
    assert api.get("/api/volumes").json()["series"][0]["series"] == "Zel"  # those to look at come first
    add = {x["volume"]: {"released": x["released"], "source": "ANN"} for x in get()["doubts"][0]["add"]}
    assert says(own=add).json()["doubts"] == [] and nums() == [6, 7, 8, 9, 11] and get()["later"][-2]["source"] == "ANN"
    assert says(never=[3, 7]).status_code == 200 and nums() == [6, 8, 11] and get()["missing"] == [4]
    summary = api.get("/api/summary").json()
    assert summary["never"][home]["zel"] == [3, 7] and [x["volume"] for x in summary["newer"][home]["zel"]] == [6, 8, 11]
    says(last=7)  # announced ones still show, and so does whatever comes out from now on
    assert nums() == [6, 7, 11]
    says(last=12, ended=True)
    assert nums() == [6, 7, 8, 9, 10, 11, 12]
    says(last=7, ended=True)
    assert nums() == [6, 7] and get()["doubts"] == []
    with db.session() as con:  # the sources change their mind, and it makes no difference
        con.execute("UPDATE lookup_cache SET at='2020' WHERE code LIKE 'newer:%:zel'")
    found[0] = v(6, 7, 8, 9, 10, 11)
    main.newer(pause=0)
    assert nums() == [6, 7]
    monkeypatch.setattr(lookup, "by_code", lambda con, code: ({"released": "2018-05-01"}, False))
    assert says(own={"6": {"isbn": "0-306-40615-2"}}).json()["later"][0] | {"cover": ""} == {"volume": 6, "released": "2018-05-01", "title": "", "isbn": "9780306406157", "cover": ""}
    for bad in (dict(own={"6": {"isbn": "12"}}), dict(own={"6": {"released": "May"}}), dict(last=0)):
        assert says(**bad).status_code == 422
    says()
    assert nums() == [6, 7, 8, 9, 10, 11] and api.get("/api/volumes", params=at | {"series": "Nothing"}).status_code == 404
    with db.session() as con:
        assert not con.execute("SELECT 1 FROM rulings").fetchone()
    found[0] = v(6)
    assert api.post("/api/volumes/look", json=at).json()["looking"] is True
    while get()["looking"]:
        time.sleep(.02)
    assert nums() == [6] and get()["doubts"][0]["say"] == "ANN also lists 7 to 9."
    lists.main(["right", "zel"])
    assert get()["doubts"] == []
    lists.main(["set", "zel", '{"last": 8}'])
    assert nums() == [6, 7, 8] and problems.volume_lists()["looked_at"] >= 1


def test_an_answer_that_was_cut_short_is_asked_for_again(api, monkeypatch):
    home = lib(api, "Manga")
    api.post("/api/items", json={"library_id": home, "title": "Blue, Vol. 1", "series": "Blue", "volume": 1})
    v = lambda n: {"volume": n, "released": "2020-01-01", "title": "", "isbn": ""}
    def part(*a, **k):
        raise volumes.Partly([v(2)])
    with db.session() as con:
        con.execute("DELETE FROM lookup_cache WHERE code LIKE 'newer:%'")
        con.execute("INSERT INTO lookup_cache VALUES(?,?,?)", (f"newer:{home}:blue", json.dumps([v(3)]), ""))
    monkeypatch.setattr(volumes, "later", part)
    main.newer(pause=0)
    known = lambda: [x["volume"] for x in api.get("/api/summary").json()["newer"][home]["blue"]]
    assert known() == [2, 3]
    with db.session() as con:
        assert con.execute("SELECT at FROM lookup_cache WHERE code LIKE 'newer:%:blue'").fetchone()["at"] < db.now()[:10]
        con.execute("UPDATE lookup_cache SET at='2020' WHERE code LIKE 'newer:%:blue'")
    monkeypatch.setattr(volumes, "later", lambda *a, **k: [v(2)])
    main.newer(pause=0)
    assert known() == [2]


def test_kodansha_knows_when_a_series_has_ended(sites, monkeypatch):
    maker = ["Cells"]  # announced once and never made
    monkeypatch.setattr(lookup, "google_feed", lambda *a: [dict(lookup._book("Cells 3", publisher=maker[0], released="2019", cats="Manga", language="en"), isbn="9781990778957")])
    at = "https://kodansha.us/"
    sites[at + "wp-sitemap-catalog-series-1.xml"] = "<loc>https://kodansha.us/series/cells/</loc><loc>https://kodansha.us/series/cells-lady/</loc>"
    listed = lambda *n: "".join(f'"url": "https:\\/\\/kodansha.us\\/series\\/cells\\/volume-{k}\\/" ' for k in n)
    volume = lambda day, isbn: f"<p>Digital Release {day} ISBN 9780000000999 <b>Print Release</b> {day} ISBN {isbn}</p>"
    sites[at + "series/cells/"] = listed(1, 2)
    sites[at + "series/cells/volume-2/"] = volume("08.31.2021", "9781632364272")
    own = dict(title="Cells 2", series="Cells", volume=2, publisher="Cells", isbn="9781632364272")
    assert volumes.later(None, [own], ["manga"], pause=0) == []
    maker[0] = "National Geographic Books"
    assert volumes.later(None, [own], ["manga"], pause=0) == []
    maker[0] = "Kodansha Comics"  # sold as a file alone, or it would be on their list by now
    assert volumes.later(None, [own], ["manga"], pause=0) == []
    sites[at + "series/cells/"] = listed(1, 2, 3)
    sites[at + "series/cells/volume-3/"] = volume("01.26.2999", "9798888779880")
    assert volumes.later(None, [own], ["manga"], pause=0) == [{"volume": 3, "released": "2999-01-26", "title": "", "isbn": "9798888779880"}]
    sites[at + "series/cells/"] = listed(1, 2, 3, 4, 5)
    for n in (4, 5):  # sold as files so far, which a shop has as if they were books
        sites[at + f"series/cells/volume-{n}/"] = f"<p>Digital Release 11.24.2026 ISBN 979889830330{n}</p>"
    soon = datetime.now().date().isoformat()
    with monkeypatch.context() as m:
        m.setattr(lookup, "google_feed", lambda *a: [dict(lookup._book(f"Cells {n}", publisher="Kodansha", released=soon, cats="Manga", language="en"), isbn=f"979889830330{n}") for n in (4, 5)])
        assert [v["volume"] for v in volumes.later(None, [own], ["manga"], pause=0)] == [3]
    def busy(*a):
        raise lookup.SourceBusy("no answer")
    with monkeypatch.context() as m:
        m.setattr(lookup, "google_feed", busy)  # what the publisher said still counts
        with pytest.raises(volumes.Partly) as some:
            volumes.later(None, [own], ["manga"], pause=0)
        assert [v["volume"] for v in some.value.found] == [3]
    sites[at + "wp-sitemap-catalog-series-1.xml"] = "<loc>https://kodansha.us/series/cells-print-omnibus/</loc>"
    volumes._lists.clear()
    sites[at + "series/cells-print-omnibus/"] = listed(2, 3).replace("cells", "cells-print-omnibus")
    sites[at + "series/cells-print-omnibus/volume-2/"] = volume("08.31.2021", "9781632364272")
    sites[at + "series/cells-print-omnibus/volume-3/"] = volume("01.13.2026", "9781647294762")
    assert [v["released"] for v in volumes.later(None, [own], ["manga"], pause=0)] == ["2026-01-13"]
    assert [v["released"] for v in volumes.later(None, [own | {"isbn": "9780000000002"}], ["manga"], pause=0)] == ["2019"]  # another edition, so theirs says nothing about it


def test_a_volume_to_buy_shows_its_own_cover_or_none(api, monkeypatch):
    home = lib(api, "Manga")
    for n in (1, 3):
        api.post("/api/items", json={"library_id": home, "title": f"Blue, Vol. {n}", "series": "Blue", "volume": n})
    api.put("/api/wants", json={"library_id": home, "series": "Blue", "volume": 2, "state": "ordered"})
    noise = lambda seed: Image.effect_noise((300, 440), 90).convert("RGB")
    def file(img):
        img.save(out := BytesIO(), "PNG")
        return out.getvalue()
    pictures, asked = {"9780000000002": file(noise(1)), "9780000000004": file(noise(2))}, []
    with db.session() as con:
        con.execute("DELETE FROM lookup_cache WHERE code LIKE 'newer:%'")
        con.execute("INSERT INTO lookup_cache VALUES(?,?,?)", (f"newer:{home}:blue", json.dumps([dict(volume=n, released="2999-01-01", title="", isbn=f"978000000000{n}") for n in (4, 5)]), "2999"))
    monkeypatch.setattr(volumes, "numbers", lambda client, mine, kinds, n: [f"978000000000{n}"])
    monkeypatch.setattr(main, "better_cover", lambda client, me, isbns, kind: asked.append(isbns[0]) or (pictures.get(isbns[0]), ""))
    main.real_previews(pause=0)
    assert asked == ["9780000000002", "9780000000004", "9780000000005"]
    s = api.get("/api/summary").json()
    two, (four, five) = s["wants"][0], s["newer"][home]["blue"]
    assert two["cover"] and four["cover"] and two["cover"] != four["cover"] and "cover" not in five
    assert (db.COVERS / two["cover"]).is_file()
    main.real_previews(pause=0)
    assert len(asked) == 3  # not asked again for some days
    api.post("/api/items", json={"library_id": home, "title": "Blue, Vol. 2", "series": "Blue", "volume": 2})
    main.real_previews(pause=0)
    assert not (db.COVERS / two["cover"]).exists() and (db.COVERS / four["cover"]).is_file()
    # The same picture as a volume that is here says nothing about this one, and a square one is of an audiobook.
    with db.session() as con:
        con.execute("DELETE FROM previews")
        con.execute("UPDATE items SET cover=? WHERE volume=1", (four["cover"],))
    pictures["9780000000005"] = file(Image.effect_noise((400, 400), 90).convert("RGB"))
    main.real_previews(pause=0)
    assert all("cover" not in v for v in api.get("/api/summary").json()["newer"][home]["blue"])


def test_a_series_is_known_by_its_name_edition_and_maker(sites, monkeypatch):
    book_ = lambda title, publisher="", cats="", **more: dict(lookup._book(title, publisher=publisher, released="2024-04-30", cats=cats, language="en"), isbn="9781990778957", **more)
    def later(mine, *found, kinds=("manga",)):
        monkeypatch.setattr(lookup, "google_feed", lambda *a: [dict(f) for f in found])
        return [v["volume"] for v in volumes.later(None, [dict(dict(series="", publisher="", isbn=""), **mine)], list(kinds), pause=0)]
    comic = "Comics & Graphic Novels"
    assert later(dict(title="Noblesse Volume One", series="Noblesse", volume=1, publisher="WEBTOON Unscrolled"), book_("Noblesse, Vol. 2", "Wattpad Webtoon Book Group", comic)) == [2]
    assert later(dict(title="Shangri-La 1", series="Shangri-La", volume=1, publisher="Shangri-La"), book_("Shangri-La 2", "Kodansha America", comic)) == [2]
    assert later(dict(title="Pokémon, Vol. 2", series="Pokémon", volume=2, publisher="VIZ"), book_("Pokémon, Vol. 3", "VIZ Media LLC", "Juvenile Fiction")) == [3]
    omnibus = dict(title="One Piece (Omnibus Edition), Vol. 32", series="One Piece: Omnibus", volume=32, publisher="VIZ Media LLC")
    assert later(omnibus, book_("One Piece, Vol. 33", "VIZ Media LLC", comic)) == []
    assert later(omnibus, book_("One Piece (Omnibus Edition), Vol. 33", "VIZ Media LLC", comic)) == [33]
    novel = dict(title="Cats, Vol. 1", series="Cats", volume=1, publisher="Yen On")
    assert later(novel, book_("Cats, Vol. 2 (manga)", "Yen Press", comic), kinds=["light_novel"]) == []
    assert later(novel, book_("Cats, Vol. 2", "Yen On", comic), kinds=["light_novel"]) == [2]
    assert later(dict(title="Steel, Vol. 1", series="Steel: Light Novels", volume=1), book_("Steel, Vol. 2", "VIZ", comic), kinds=["light_novel"]) == []
    assert lookup.book_kind("Cats, Vol. 2", comic, "Yen On") == "light_novel" and lookup.book_kind("Cats, Vol. 2 (manga)", comic, "Yen On") == "manga"


def test_a_first_volume_without_a_number_gets_one(api, sites, monkeypatch):
    monkeypatch.setattr(lookup, "google_feed", lambda *a: [])
    sites["https://yenpress.com/sitemap.xml"] = "".join(f"<loc>https://yenpress.com/titles/{t}</loc>" for t in ("9781975379988-a-witchs-day-vol-1", "9798855424478-a-witchs-day-vol-2"))
    api.post("/api/items", json=dict(library_id=lib(api, "Light Novels"), title="A Witchs Day: The Tale of Tears", code="9781975379988"))
    main.newer(pause=0)
    assert [(i["series"], i["volume"]) for i in api.get("/api/sync").json()["items"]] == [("A Witchs Day", 1)]


def test_newer_volumes_of_a_series_are_found(api, monkeypatch, sites):
    def shelf(client, q, hint=""):
        n = int(re.findall(r"\d+", q)[-1])
        def one(title, publisher, released, isbn, cats="Comics & Graphic Novels", language="en"):
            return dict(lookup._book(title, publisher=publisher, released=released, cats=cats, language=language), isbn=isbn)
        return [one(f"Mynoghra, Volume {n}", "Cross Infinite World", "2022-04-22", "9781945341694", cats="Fiction"),  # the novel
                one(f"Mynoghra Tome {n}", "Kana", "2023-01-01", "9782505000000", language="fr"),
                one(f"Mynoghra, Vol. {n + 7}", "Yen Press LLC", "2024-01-01", "9780316399159"),
                *([one(f"Mynoghra, Vol. {n} (manga)", "Yen Press LLC", f"202{n + 2}-04-22", "9781975376017")] if n in (3, 4, 6) else [])]
    monkeypatch.setattr(lookup, "google_feed", shelf)
    for n in (1, 2):
        api.post("/api/items", json={"library_id": lib(api, "Manga"), "title": f"Mynoghra, Vol. {n}", "series": "Mynoghra", "volume": n, "publisher": "Yen Press"})
    main.newer(pause=0)
    found = api.get("/api/summary").json()["newer"][lib(api, "Manga")]["mynoghra"]
    assert [(v["volume"], v["released"][:4]) for v in found] == [(3, "2025"), (4, "2026"), (6, "2028")]
    mine = [dict(title="Negima! 30", series="Negima!", volume=30, publisher="")]
    monkeypatch.setattr(lookup, "google_feed", lambda client, q: [
        dict(lookup._book(q, released={"31": "2011-09-20", "33": "2012-01-31", "35": "2999-01-01"}[q[-2:]], cats="Manga", language="en"), isbn=MANGA)] if q[-2:] in ("31", "33", "35") else [])
    assert [(v["volume"], v["released"][:4]) for v in volumes.later(None, mine, ["manga"], pause=0)] == [(31, "2011"), (32, ""), (33, "2012"), (35, "2999")]
    monkeypatch.setattr(lookup, "google_feed", lambda *a: 1 / 0)
    main.newer(pause=0)  # asked once a week, not every time
    assert lookup.split_volume("The Apothecary Diaries 05 (Manga)") == ("The Apothecary Diaries", 5)
    assert lookup.form(dict(title="Solo Leveling, Vol. 2 (novel)", subtitle="", kind="manga")) == "light_novel"


def test_a_card_saying_there_is_no_picture_is_not_a_cover(api, monkeypatch):
    import httpx
    from io import BytesIO
    from PIL import Image, ImageDraw
    card = Image.new("RGB", (575, 750), "white")
    ImageDraw.Draw(card).rectangle((90, 180, 480, 580), fill=(190, 190, 190))
    out = BytesIO()
    card.save(out, "PNG")
    large, none, less = photo_of(1280, 1900), out.getvalue(), BytesIO()
    Image.open(BytesIO(large)).resize((128, 190)).save(less, "PNG")
    small = less.getvalue()
    has = {"9781975376017": large, "9780316399159": none}

    def web(r):
        if "google" not in r.url.host:
            return httpx.Response(404)
        isbn = r.url.params["vid"][4:]
        return httpx.Response(200, content=small if r.url.params["zoom"] == "1" else has[isbn])
    lookup._no_cover.clear()
    with httpx.Client(transport=httpx.MockTransport(web)) as client:
        assert "zoom=0" in lookup.isbn_cover(client, "9781975376017")
        assert "zoom=1" in lookup.isbn_cover(client, "9780316399159")
    lookup._no_cover.clear()


def quiet(monkeypatch):
    monkeypatch.setattr(main, "dress", lambda ids: None)


def rows(api, **where):
    return [i for i in api.get("/api/sync").json()["items"] if all(i[k] == v for k, v in where.items())]


def test_a_box_set_is_its_volumes(api, monkeypatch):
    quiet(monkeypatch)
    manga = lib(api, "Manga")
    box = api.post("/api/items", json=dict(library_id=manga, title="Solo Leveling, Vol. 1 - 5 B&N Exclusive Comic Box Set", code="9781975349899", creators="Chugong", acquired_on="2025-03-04")).json()
    assert (box["holds"], box["series"], box["volume"]) == ("1-5", "Solo Leveling", None)
    inside = sorted(rows(api, box=box["id"]), key=lambda i: i["volume"])
    assert [(i["title"], i["creators"], i["acquired_on"]) for i in inside] == [(f"Solo Leveling, Vol. {n}", "Chugong", "2025-03-04") for n in range(1, 6)]
    assert api.get(f"/api/libraries/{manga}/check").json()["left"] == [{"id": box["id"], "why": ["It has no cover"], "saw": ""}] + [
        {"id": i["id"], "why": ["It has no cover"], "saw": ""} for i in inside]  # no barcode of their own is as it should be
    # The volume count can be put right, and what was read stays read.
    api.patch(f"/api/items/{inside[1]['id']}", json={"status": "done"})
    api.post(f"/api/items/{box['id']}/box", json={"first": 1, "last": 3, "series": "Solo Leveling Deluxe"})
    now = sorted(rows(api, box=box["id"]), key=lambda i: i["volume"])
    assert [(i["title"], i["status"]) for i in now] == [("Solo Leveling Deluxe, Vol. 1", "unread"), ("Solo Leveling Deluxe, Vol. 2", "done"), ("Solo Leveling Deluxe, Vol. 3", "unread")]
    assert api.post(f"/api/items/{now[0]['id']}/box", json={"first": 1, "last": 2}).status_code == 422
    api.delete(f"/api/items/{box['id']}")
    assert rows(api) == []


def test_a_box_that_doesnt_say_what_is_inside_is_asked_about(api, monkeypatch):
    quiet(monkeypatch)
    manga = lib(api, "Manga")
    box = api.post("/api/items", json=dict(library_id=manga, title="Wotakoi Complete Manga Box Set", code="9781646516360")).json()["id"]
    assert "Say which volumes are inside" in api.get(f"/api/libraries/{manga}/check").json()["left"][0]["why"][0]
    api.post(f"/api/items/{box}/box", json={"first": 1, "last": 6})
    assert len(rows(api, series="Wotakoi")) == 7
    api.post(f"/api/items/{box}/box", json={})  # it wasn't one after all
    assert len(rows(api)) == 1 and rows(api)[0]["holds"] == ""
    assert main.boxed_series("The Promised Neverland Complete Box Set") == "The Promised Neverland"
    assert main.boxed_series("Death Note Box Set (Vol.s 1-13)") == "Death Note"


def test_a_box_goes_where_its_volumes_go(api, monkeypatch):
    quiet(monkeypatch)
    manga, books = lib(api, "Manga"), lib(api, "Books")
    api.post("/api/items", json=dict(library_id=manga, title="Fox Box Set, Vol. 1-2"))
    two = [i["id"] for i in rows(api) if i["box"]]
    api.post("/api/items/move", json={"library_id": books, "ids": two[:1]})
    assert len(rows(api, library_id=books)) == 1
    api.post("/api/items/move", json={"library_id": books, "ids": two})
    assert len(rows(api, library_id=books)) == 3
    api.post("/api/items/many", json={"ids": two, "delete": True})
    assert rows(api) == []


def test_wanted_volumes_leave_the_list_when_they_come_in(api, monkeypatch):
    manga = lib(api, "Manga")
    put = lambda volume, state, series="Demon Slayer": api.put("/api/wants", json=dict(library_id=manga, series=series, volume=volume, state=state))
    put(1, "want")
    put(2, "want")
    assert [(w["volume"], w["state"]) for w in put(2, "ordered").json()["wants"]] == [(1, "want"), (2, "ordered")]
    assert put(3, "stolen").status_code == 422
    api.post("/api/scan", json={"code": MANGA})  # volume 1
    assert [w["volume"] for w in api.get("/api/summary").json()["wants"]] == [2]
    assert put(2, "", series="The Demon Slayer").json()["wants"] == []


def test_shelves(api):
    manga = lib(api, "Manga")
    add = lambda n: api.post("/api/items", json=dict(library_id=manga, title=f"Bleach {n}", series="Bleach", volume=n)).json()
    one, two = add(1)["id"], add(2)["id"]
    for name in ("Shelf 10", "Shelf 2,  top"):
        api.post("/api/places", json={"name": name})
    assert api.get("/api/summary").json()["places"] == ["Shelf 2 top", "Shelf 10"]
    api.post("/api/items/many", json={"ids": [one, two], "location": "Shelf 10"})
    assert add(3)["copies"][0]["location"] == "Shelf 10"  # a new volume goes beside the others
    api.post("/api/places", json={"name": "Shelf 10", "to": "Bedroom"})
    assert {i["places"] for i in rows(api)} == {"Bedroom"}
    assert api.delete("/api/places?name=Bedroom").json()["places"] == ["Shelf 2 top"] and len(rows(api)) == 3


def test_several_things_change_at_once(api):
    manga = lib(api, "Manga")
    ids = [api.post("/api/items", json=dict(library_id=manga, title=f"Bleach {n}", labels="signed,  signed , old")).json()["id"] for n in (1, 2, 3)]
    assert rows(api)[0]["labels"] == "signed, old"
    r = api.post("/api/items/many", json={"ids": ids[:2] + ["gone"], "series": "Bleach", "status": "done", "tag": ["for sale", "Signed"], "untag": ["old"]})
    assert r.json() == {"changed": 2}
    first, last = api.get(f"/api/items/{ids[0]}").json(), api.get(f"/api/items/{ids[2]}").json()
    assert (first["series"], first["labels"], bool(first["finished_on"])) == ("Bleach", "for sale, Signed", True)
    assert (last["series"], last["labels"], last["status"]) == ("", "signed, old", "unread")
    assert api.post("/api/items/many", json={"ids": ids, "status": "eaten"}).status_code == 422
    api.post("/api/items/many", json={"ids": ids[:2], "delete": True})
    assert [i["id"] for i in rows(api)] == ids[2:]


def test_the_collection_opens_as_a_spreadsheet(api):
    import csv
    import io
    api.post("/api/scan", json={"code": MANGA})
    api.post("/api/items", json=dict(library_id=lib(api, "Manga"), title="=HYPERLINK(1)", creators="Ōtomo, Katsuhiro", volume=2.5))
    r = api.get("/api/export.csv")
    assert "attachment" in r.headers["content-disposition"] and r.text.startswith("\ufeff")
    table = list(csv.DictReader(io.StringIO(r.text[1:])))
    slayer, other = next(x for x in table if x["Title"] == "Demon Slayer"), next(x for x in table if x["Title"] != "Demon Slayer")
    assert (slayer["Barcode"], slayer["Volume"], slayer["Copies"]) == (f'="{MANGA}"', "1", "1")
    assert slayer["Platform"] == slayer["Shelf"] == ""
    assert (other["Title"], other["Author or developer"], other["Volume"]) == ("'=HYPERLINK(1)", "Ōtomo, Katsuhiro", "2.5")
    assert "price" not in r.text.lower()
    assert len(api.get("/api/export.csv", params={"library": lib(api, "Books")}).text.splitlines()) == 1
    assert backup.run()["ok"] and MANGA in (TMP / "backups" / "collection.csv").read_text(encoding="utf-8")


def test_a_library_from_before_box_sets_opens(api):
    with db.session() as con:
        con.execute("DROP TRIGGER empty_box")
        for c in ("labels", "box", "holds"):
            con.execute(f"ALTER TABLE items DROP COLUMN {c}")
        con.execute("DROP TABLE wants")
    db.init()
    assert api.post("/api/scan", json={"code": MANGA}).json()["item"]["labels"] == ""
def test_a_console_shows_its_photo(api, monkeypatch):
    assert gear.photo("Nintendo Switch OLED [Pokemon Edition]").endswith("Nintendo%20Switch%20OLED.png?width=960")
    assert "Switch%202" in gear.photo("Nintendo Switch 2 [Bundle]") and "3DS-XL" in gear.photo("Nintendo 3DS Silver Mario & Luigi Edition", "Nintendo 3DS")
    assert "PS4" in gear.photo("Slim, 500 GB", "PlayStation 4") and gear.photo("Retroid Pocket") == ""
    new = api.post("/api/items", json={"library_id": lib(api, "Consoles"), "title": "PS Vita 3G"}).json()
    with db.session() as con:
        assert "Vita" in con.execute("SELECT cover_url FROM items WHERE id=?", (new["id"],)).fetchone()[0]
        con.execute("UPDATE items SET cover_url='' WHERE id=?", (new["id"],))
    saved = []
    monkeypatch.setattr(main, "save_cover", saved.append)
    main.console_photos(pause=0)
    main.console_photos(pause=0)  # once is enough, or a photo someone took away would come back
    assert saved == [new["id"]]

    def file(img):
        img.save(out := BytesIO(), "PNG")
        return out.getvalue()
    noise = Image.effect_noise((900, 400), 60).convert("RGB")
    cut, white = Image.new("RGBA", (1200, 1200)), Image.new("RGB", (1200, 1200), "white")
    cut.paste(noise, (150, 400))
    white.paste(noise, (150, 400))
    for data in (file(cut), file(white), file(noise)):
        img = Image.open(BytesIO(main.shrink(data, wide="photo")))
        assert img.size == (640, 480) and min(img.getpixel((3, 3))) > 20  # never on black
    assert max(Image.open(BytesIO(main.shrink(file(cut), wide="logo"))).getpixel((320, 470))) < 80


def test_cards_are_sorted_by_the_deck_they_came_in(api, monkeypatch):
    names = [f"Card {n}" for n in range(1, 41)]
    deck = lambda first, face, foil=False: {"data": {"commander": [], "mainBoard": [
        {"setCode": "FIC", "number": str(first + n), "name": name, "count": 1, "isFoil": foil, "rarity": "mythic" if n == face else "common", "artist": "Ana", "identifiers": {"scryfallId": f"ab{n}"}}
        for n, name in enumerate(names)] + [{"setCode": "FIC", "number": "900", "name": "Island", "count": 20, "identifiers": {}}]}}
    web = {"DeckList.json": {"data": [
        dict(code="FIC", fileName="Revival_FIC", name="Revival Trance (FINAL FANTASY VI)", releaseDate="2025-06-13", type="Commander Deck"),
        dict(code="FIC", fileName="Fancy_FIC", name="Revival Trance Collector's Edition (FINAL FANTASY VI)", releaseDate="2025-06-13", type="Commander Deck"),
        dict(code="FIC", fileName="Blue_FIC", name="Blue-Black", releaseDate="2025-06-13", type="Starter Kit"),
        dict(code="FIC", fileName="Online_FIC", name="Online", releaseDate="2025-06-13", type="MTGO Theme Deck")]},
        "decks/Revival_FIC.json": deck(1, 3), "decks/Fancy_FIC.json": deck(1, 3, foil=True), "decks/Blue_FIC.json": deck(201, 5)}
    monkeypatch.setattr(lookup, "_get", lambda client, url, **kw: web.get(url.removeprefix(decks.URL)))
    monkeypatch.setattr(lookup, "card_sets", lambda con, game: [dict(id="fic", name="Final Fantasy Commander")])
    monkeypatch.setattr(main, "download", lambda url, trusted: photo_of(626, 457))
    home = lib(api, "Magic Cards")
    with db.session() as con:
        con.execute("DELETE FROM lookup_cache")
        for n, name in enumerate(names[:37], 1):
            main.insert(con, dict(title=name, series="Final Fantasy Commander", number=f"FIC {n}", tags="rare"), home, f"mtg:fic:{n}" + (":foil" if n == 4 else ""))
    main.spot_decks(pause=0)
    s = api.get("/api/summary").json()
    (one,) = s["decks"]  # not the collector's edition, where every card is foil
    assert (one["name"], one["about"], one["credit"]) == ("Revival Trance", "Final Fantasy VI, Commander Deck, 2025", "Ana") and one["cover"]
    assert ["mtg:fic:1", "Card 1", 1] in one["cards"] and len(one["cards"]) == 41
    choices = api.get(f"/api/decks?library_id={home}").json()["decks"]
    assert [d["name"] for d in choices] == ["Revival Trance Collector's Edition", "Starter Kit: Blue-Black"]
    assert api.delete(f"/api/decks?library_id={home}&file=Revival_FIC").json() == {"decks": []}
    with db.session() as con:
        con.execute("DELETE FROM lookup_cache WHERE code LIKE 'spotted:%'")
    main.spot_decks(pause=0)
    assert api.get("/api/summary").json()["decks"] == []  # taken away for good, unless the person adds it
    asked = []
    monkeypatch.setattr(main, "cards_add", lambda body, later: asked.append({c.code: c.count for c in body.cards}) or {"added": 23, "unknown": []})
    back = api.post("/api/decks", json={"library_id": home, "file": "Revival_FIC", "add": True}).json()
    assert back["added"] == 23 and len(back["decks"]) == 1 and asked == [{"mtg:fic:38": 1, "mtg:fic:39": 1, "mtg:fic:40": 1, "mtg:fic:900": 20}]
    assert api.post("/api/decks", json={"library_id": home, "file": "Nope"}).status_code == 404


def test_a_card_set_has_a_picture(api, monkeypatch):
    with db.session() as con:
        main.insert(con, dict(title="Pikachu", series="Surging Sparks", number="57/191"), lib(api, "Pokémon Cards"), "pkm:sv08:57")
        main.insert(con, dict(title="Bus", series="Spider-Man", number="SPM 1", tags="common"), lib(api, "Magic Cards"), "mtg:spm:1")
        main.insert(con, dict(title="Hero", series="Spider-Man", number="SPM 2", tags="mythic"), lib(api, "Magic Cards"), "mtg:spm:2")
    asked = []
    monkeypatch.setattr(lookup, "_get", lambda client, url, **kw: {"logo": "https://assets.tcgdex.net/en/sv/sv08/logo"} if "sv08" in url else {"image_uris": {"art_crop": url}})
    monkeypatch.setattr(main, "download", lambda url, trusted: asked.append(url) or photo_of(626, 457))
    main.set_faces(pause=0)
    main.set_faces(pause=0)
    assert sorted(asked) == ["https://api.scryfall.com/cards/spm/2", "https://assets.tcgdex.net/en/sv/sv08/logo.webp"]
    faces = api.get("/api/summary").json()["faces"]
    assert faces[lib(api, "Pokémon Cards")]["surgingsparks"] and faces[lib(api, "Magic Cards")]["spiderman"]


def test_guides_and_lore_go_with_the_art_books():
    for title, publisher in (("Encyclopaedia Eorzea Volume II", "Square Enix Books"), ("Final Fantasy XIV", "Square Enix Books"), ("Elden Ring: Official Strategy Guide", "Future Press"), ("The Legend of Zelda: Hyrule Historia", "Dark Horse")):
        assert lookup.book_kind(title, "Games", publisher) == "art_book", title
    assert lookup.book_kind("The Hitchhiker's Guide to the Galaxy", "Fiction", "Del Rey") == "book"
    assert lookup.book_kind("NieR:Automata World Guide", "Comics & Graphic Novels / Manga", "Dark Horse") == "manga"


def test_what_was_sold_leaves_and_can_come_back(api):
    home = lib(api, "Consoles")
    made = api.post("/api/items", json={"library_id": home, "title": "Deck [64 GB]", "notes": "bigger drive", "code": "0711719556817", "cover_url": ""}).json()
    two = api.post(f"/api/items/{made['id']}/copies", json={"completeness": "sealed"}).json()
    count = lambda: next(x["count"] for x in api.get("/api/summary").json()["libraries"] if x["id"] == home)
    before = count()
    assert api.post(f"/api/copies/{two['copies'][0]['id']}/gone", json={"how": "eaten"}).status_code == 422
    api.post(f"/api/copies/{two['copies'][0]['id']}/gone", json={"how": "sold", "left_on": "2026-12-01"})
    assert len(api.get(f"/api/items/{made['id']}").json()["copies"]) == 1 and count() == before
    assert api.post("/api/items/many", json={"ids": [made["id"]], "gone": "given"}).json()["changed"] == 1
    assert api.get(f"/api/items/{made['id']}").status_code == 404 and count() == before - 1 and api.get("/api/summary").json()["gone"] == 2
    left = api.get("/api/gone").json()["gone"]
    assert {g["how"] for g in left} == {"sold", "given"} and left[0]["item"]["title"] == "Deck [64 GB]"
    seen = api.post("/api/scan", json={"code": "0711719556817", "add": False}).json()
    assert seen["result"] != "owned"
    for g in left:
        back = api.post(f"/api/gone/{g['id']}/back").json()
    assert back["notes"] == "bigger drive" and back["barcodes"] == ["0711719556817"] and sorted(c["completeness"] for c in back["copies"]) == ["", "sealed"]
    assert count() == before and api.get("/api/gone").json()["gone"] == [] and api.post(f"/api/gone/{g['id']}/back").status_code == 404


def test_what_there_is_of_a_game(api):
    home = lib(api, "Video Games")
    ids = [api.post("/api/items", json={"library_id": home, "title": f"Quest {n}", "platform": "Nintendo Switch 2"}).json()["id"] for n in (1, 2)]
    row = lambda i: next(x for x in api.get("/api/items", params={"library": home, "limit": 1000}).json()["items"] if x["id"] == i)
    assert row(ids[0])["media"] == "" and not row(ids[0])["collector"]
    api.post("/api/items/many", json={"ids": ids, "media": "key_card", "completeness": "no_manual"})
    api.post("/api/items/many", json={"ids": ids[:1], "media": "digital", "collector": True})
    assert (row(ids[0])["media"], row(ids[0])["collector"], row(ids[0])["completeness"]) == ("digital", 1, "no_manual")
    assert (row(ids[1])["media"], row(ids[1])["collector"]) == ("key_card", 0)
    assert api.post("/api/items/many", json={"ids": ids, "media": "stone"}).status_code == 422


def test_a_game_shows_the_box_it_was_sold_in(sites, monkeypatch):
    boxes._lists.clear()
    jpg = b"x" * 3000
    web = {"https://www.gametdb.com/switchtdb.txt?LANG=EN": "TITLES\nABCDA = The Legend of Quest: Dawn\nABCDB = Legend of Quest - Dawn".encode(), "https://art.gametdb.com/switch/coverM/EN/ABCDA.jpg": jpg,
           "https://thumbnails.libretro.com/Sony%20-%20PlayStation%20Portable/Named_Boxarts/": b'<a href="Quest%20(Europe).png"><a href="Quest%20(USA).png"><a href="Quest%202%20(USA).png">'}
    monkeypatch.setattr(lookup, "_picture", lambda client, url, missing=(): web.get(url, b""))
    assert list(boxes.find(None, "Legend of Quest: Dawn [Day One Edition]", "Nintendo Switch")) == [("https://art.gametdb.com/switch/coverM/EN/ABCDA.jpg", "GameTDB")]
    assert [u.rsplit("/", 1)[1] for u, _ in boxes.find(None, "Quest", "PSP")] == ["Quest%20%28USA%29.png"]
    assert list(boxes.find(None, "Quest", "PlayStation 5")) == []


def test_the_list_of_boxes_is_made_from_one_large_file(api, monkeypatch, tmp_path):
    import zipfile
    from app import launchbox
    game = lambda n, name, on: f"<Game><Name>{name}</Name><DatabaseID>{n}</DatabaseID><Platform>{on}</Platform></Game>"
    image = lambda n, where, file, kind="Box - Front": f"<GameImage><DatabaseID>{n}</DatabaseID><FileName>{file}</FileName><Type>{kind}</Type><Region>{where}</Region></GameImage>"
    with zipfile.ZipFile(tmp_path / "all.zip", "w") as z:
        z.writestr("Metadata.xml", "<LaunchBox>" + game(1, "Quest VII", "Sony Playstation 5") + game(2, "Quest VII", "Nintendo Switch 2") + game(3, "Far Land", "Sony Playstation 5") + game(4, "Twin", "Sony PSP")
                   + game(5, "Twin", "Sony PSP") + game(6, "Old One", "Commodore 64") + "<Emulator><Name>x</Name></Emulator>"
                   + "<GameAlternateName><DatabaseID>1</DatabaseID><AlternateName>Quest: The Seventh</AlternateName></GameAlternateName>"
                   + image(1, "Europe", "eu.jpg") + image(1, "North America", "us.jpg") + image(1, "North America", "back.jpg", "Box - Back") + image(2, "", "two.jpg") + image(3, "Japan", "jp.jpg")
                   + image(4, "", "a.jpg") + image(5, "", "b.jpg") + image(6, "", "c.jpg") + "</LaunchBox>")
    assert not launchbox.ready() and launchbox.fronts("Quest VII", "PlayStation 5") == []
    monkeypatch.setattr(launchbox, "_file", lambda: tmp_path / "boxes.db")
    assert launchbox.build(tmp_path / "all.zip", tmp_path / "boxes.db") == 6
    short = lambda *a, **k: [u.rsplit("/", 1)[1] for u in launchbox.fronts(*a, **k)]
    assert short("Quest 7 [Deluxe Edition]", "PlayStation 5") == ["us.jpg", "eu.jpg"] == short("Quest: The Seventh", "PlayStation 5") and short("Quest VII", "Nintendo Switch 2") == ["two.jpg"]
    assert short("Far Land", "PlayStation 5") == [] and short("Far Land", "PlayStation 5", anywhere=True) == ["jp.jpg"]
    assert short("Twin", "PSP") == []  # nobody can say which
    boxes._lists.clear()
    monkeypatch.setattr(lookup, "_picture", lambda *a, **k: b"")
    assert next(boxes.find(None, "Quest VII", "PlayStation 5")) == ("https://images.launchbox-app.com/us.jpg", "LaunchBox")
    me = {"id": "box-me", "title": "Quest VII", "platform": "PlayStation 5", "front": ""}
    with db.session() as con:
        con.execute("INSERT OR REPLACE INTO lookup_cache VALUES('box:box-me',?,?)", (json.dumps({"asked": "Quest VII|PlayStation 5|False|2", "from": ""}), db.now()))
        con.commit()
    assert main.box_due(me) == (True, False) and main.box_due(me | {"front": "x"}) == (False, False) and main.box_due(me | {"front": "x", "title": "Other"}) == (True, True)


def test_the_english_box_goes_first_and_a_shop_card_is_no_box(monkeypatch):
    from PIL import Image
    from app import boxes, covers
    have = {"JA/FIRSTA", "US/SECNDB"}
    def get(client, url, missing=()):
        if url.endswith("LANG=EN"):
            return b"TITLES\nFIRSTA = Two Worlds\nSECNDB = Two Worlds"
        return b"x" * 3000 if any(h in url for h in have) else b""
    monkeypatch.setattr(lookup, "_picture", get)
    monkeypatch.setattr(boxes, "_lists", {})
    assert next(boxes.find(None, "Two Worlds", "Nintendo Switch"))[0].endswith("/US/SECNDB.jpg")
    have.remove("US/SECNDB")
    assert not list(boxes.find(None, "Two Worlds", "Nintendo Switch")) and len(list(boxes.find(None, "Two Worlds", "Nintendo Switch", anywhere=True))) == 1
    card = Image.new("RGB", (160, 260), (198, 0, 17))
    card.paste((90, 220, 220), (20, 80, 140, 150))  # the eShop's card, with a small picture in it
    assert covers.stand_in(card)
    card.paste((240, 240, 240), (0, 0, 160, 120))
    assert not covers.stand_in(card)


def test_a_game_has_a_box_and_a_poster(api, monkeypatch):
    from io import BytesIO
    from PIL import Image
    def picture(color, size=(300, 486)):
        img = Image.new("RGB", size, color)
        img.paste((250, 250, 250), (20, 20, 90, 200))
        img.save(out := BytesIO(), "PNG", compress_level=0)
        return out.getvalue()
    home, web = lib(api, "Video Games"), {"https://art.gametdb.com/a.jpg": picture((20, 140, 20)), "https://images.igdb.com/p.jpg": picture((20, 20, 200), (300, 400))}
    boxes_ = {"Quest": "https://art.gametdb.com/a.jpg"}
    monkeypatch.setattr(main, "download", lambda url, *a: web[url])
    monkeypatch.setattr(main.boxes, "find", lambda client, title, platform, *a: [(boxes_[title], "GameTDB")] if title in boxes_ else [])
    monkeypatch.setattr(lookup, "by_title", lambda *a, **k: [])
    me = api.post("/api/items", json={"library_id": home, "title": "Quest", "platform": "Nintendo Switch", "cover_url": "https://images.igdb.com/p.jpg"}).json()
    poster = api.get(f"/api/items/{me['id']}").json()["cover"]
    main.tend(me["id"], None)
    now = api.get(f"/api/items/{me['id']}").json()
    assert now["cover"] == poster and now["front"] not in ("", poster)  # the poster stays for where it is wanted
    assert next(i for i in api.get("/api/sync").json()["items"] if i["id"] == me["id"])["front"] == now["front"]
    there = lambda name: (main.db.COVERS / name).is_file()
    photo = base64.b64encode(picture((20, 200, 20))).decode()
    mine = api.post(f"/api/items/{me['id']}/cover", json={"photo": photo, "place": "box"}).json()
    assert mine["cover"] == poster and mine["front"] != now["front"] and not there(now["front"])
    with main.db.session() as con:
        con.execute("DELETE FROM lookup_cache WHERE code LIKE 'box:%'")
    main.tend(me["id"], None)
    assert api.get(f"/api/items/{me['id']}").json()["front"] == mine["front"]  # a box they picked stays
    one = api.post(f"/api/items/{me['id']}/cover", json={"photo": photo}).json()  # from the app before this one: the same everywhere
    assert one["front"] == "" and there(one["cover"])
    main.tend(me["id"], None)
    assert api.get(f"/api/items/{me['id']}").json()["front"] == ""
    other = api.post("/api/items", json={"library_id": home, "title": "Quest", "platform": "Nintendo Switch"}).json()["id"]
    main.tend(other, None)
    front = api.get(f"/api/items/{other}").json()["front"]
    api.patch(f"/api/items/{other}", json={"title": "Something Else"})
    main.tend(other, None)
    assert front and api.get(f"/api/items/{other}").json()["front"] == "" and not there(front)


def test_the_sharpest_of_a_publishers_pictures_comes_first(monkeypatch):
    from io import BytesIO
    from PIL import Image
    def picture(width, color=(200, 30, 30)):
        img = Image.effect_noise((width, round(width * 1.5)), 90).convert("RGB")
        img.paste(color, (0, 0, width, width // 2))
        img.save(out := BytesIO(), "JPEG")
        return out.getvalue()
    web = {"https://images.penguinrandomhouse.com/cover/700jpg/9781974771950": picture(267), "https://dw9to29mmj727.cloudfront.net/products/1974771954.jpg": picture(320)}
    monkeypatch.setattr(lookup, "_picture", lambda client, url, missing=(): web.get(url, b""))
    monkeypatch.setattr(lookup, "_no_cover", {"publisher": b"none"})
    monkeypatch.setattr(volumes, "yen_cover", lambda *a: "")
    assert ["cloudfront" in u for u in lookup.publisher_covers(None, "9781974771950")] == [True, False]


def test_a_cover_to_come_is_looked_at_again(api, monkeypatch):
    from io import BytesIO
    from PIL import Image
    home = lib(api, "Manga")
    api.post("/api/items", json={"library_id": home, "title": "Soon, Vol. 1", "series": "Soon", "volume": 1})
    later_ = [{"volume": 2, "released": "2999-01-01", "title": "", "isbn": "a"}, {"volume": 3, "released": "2020-01-01", "title": "", "isbn": "b"}]
    monkeypatch.setattr(lists, "newer", lambda con: {(home, "soon"): later_})
    shade, asked = [40], []
    def cover(client, me, isbns, kind=""):
        asked.append((me["volume"], isbns))
        img = Image.new("RGB", (400, 600), (shade[0], 90, 200))
        img.paste((255, 255, shade[0]), (0, 0, shade[0], 300))
        img.save(out := BytesIO(), "WEBP")
        return out.getvalue(), ""
    monkeypatch.setattr(main, "better_cover", cover)
    with db.session() as con:
        con.execute("DELETE FROM previews")
        con.execute("INSERT OR REPLACE INTO wants(library_id, family, volume, series, state, at) VALUES(?,?,?,?,?,?)", (home, "soon", 3, "Soon", "want", db.now()))
    get = lambda: {r["volume"]: r["cover"] for r in db.connect().execute("SELECT * FROM previews WHERE family='soon'")}
    main.real_previews(pause=0)
    first = get()
    assert first[2] and first[3] and len(asked) == 2
    main.real_previews(pause=0)
    assert len(asked) == 2
    with db.session() as con:
        con.execute("UPDATE previews SET at='2020'")
    shade[0] = 200
    main.real_previews(pause=0)
    assert asked[2:] == [(2.0, ["a"])] and get()[2] != first[2] and get()[3] == first[3]  # one that has been out for long is settled
    later_[1]["isbn"] = "c"
    main.real_previews(pause=0)
    assert asked[3:] == [(3.0, ["c"])]  # its number is known only now
    with db.session() as con:
        con.execute("DELETE FROM wants WHERE family='soon'")
        con.execute("DELETE FROM previews")


def test_a_special_edition_never_gets_the_picture_of_the_plain_one():
    assert gear.plainly("PlayStation 3 System 80GB") and not gear.plainly("PSP-1000 Ceramic White") and not gear.plainly("Nintendo 3DS Silver Mario & Luigi Limited Edition")


# What is coming ----------------------------------------------------------------------------------------------------------------

def test_what_is_coming_is_put_together_from_every_place_that_says(api, monkeypatch):
    from app import soon
    ahead = lambda days: (date.today() + timedelta(days)).isoformat()
    seas = f"""<tr><td>{ahead(9)}</td><td><a href="https://sevenseasentertainment.com/books/quiet/">Quiet Hill Vol. 3</a></td><td>Manga</td><td>979-8-88843-424-6</td></tr>
               <tr><td>{ahead(9)}</td><td><a href="/x">Quiet Hill (Light Novel) Vol. 8 [Ebook]</a></td><td>Light Novel</td><td></td></tr>"""
    ann = f"""<a href="releases.php?id=5"><font size="2"><b>Quiet Hill - [Hardcover] (GN 3)</b></font></a> <a title="Seven Seas">S</a> {ahead(9)}
              <a href="releases.php?id=6"><font size="2"><b>Loud Valley (GN 2)</b></font></a> <a title="Viz Media">V</a> {ahead(20)}
              <a href="releases.php?id=7"><font size="2"><b>Loud Valley (Blu-ray)</b></font></a> <a title="Viz Media">V</a> {ahead(20)}"""
    row = lambda name, place, form, day="2025-01-01": f'<tr data-compatible="0" data-game="{name}" data-region="{place}" data-format="{form}" ><th scope="row">{name}</th><td><time datetime="{day}">x</time></td></tr>'
    fans = "".join([row("Big Port", "USA", "GKC"), row("Big Port", "JPN", "GC"), row("Star Trip: Nintendo Switch 2 Edition", "EUR", "GKC"), row("Star Trip: Nintendo Switch 2 Edition", "USA", "GC", ahead(6)),
                    row("Only There", "EUR", "GKC"), row("Torn", "USA", "GC"), row("Not On Any List", "USA", "GC", ahead(40)), *(row(f"Old {n}", "USA", "GC") for n in range(120))])
    deku = "All Game-Key Card Games " + "".join(f"<a class='x' href='/items/a{n}'>\n<h6 class='y'>{t}</h6></a>" for n, t in enumerate(["Torn", "Sold Here", *(f"Key {n}" for n in range(60))]))
    def answer(req):
        u = str(req.url)
        for part, text in ((("release-dates", seas), ("releases.php", ann), ("yenpress", ""), ("isgamekeycard", fans), ("game-key-card-games", deku))):
            if part in u:
                return httpx.Response(200, text=text)
        if "ranobedb" in u:
            return httpx.Response(200, json={"totalPages": 1, "releases": [{"id": 1, "release_date": int(ahead(12).replace("-", "")), "title": "Calm Sea, Vol. 2: Waves", "isbn13": "9798855404050", "image": None}]})
        return httpx.Response(404)
    client = httpx.Client(transport=httpx.MockTransport(answer))
    monkeypatch.setattr(soon.time, "sleep", lambda s: None)
    soon.look_books(client)
    manga, novels = soon.ask(["manga"])["items"], soon.ask(["light_novel"])["items"]
    assert [(i["title"], i["volume"], i["publisher"]) for i in manga] == [("Quiet Hill", 3, "Seven Seas"), ("Loud Valley", 2, "Viz Media")]  # one of each, and no discs
    assert [(i["title"], i["volume"]) for i in novels] == [("Calm Sea", 2)]  # and no files

    t = int(time.time())
    made = lambda n, name, **more: {"date": t + n * 86400, "date_format": 0, "release_region": {"region": "worldwide"}, "game": {"id": n, "name": name, "hypes": 9, "cover": {"image_id": "x"}, **more}}
    monkeypatch.setattr(lookup, "igdb", lambda client, what, ask: [made(5, "Big Port"), made(6, "Star Trip"), made(7, "Small Download", hypes=0), made(8, "Boxed"), made(9, "More Levels", game_type={"type": "DLC"}), made(10, "Only There"), made(11, "Torn"), made(12, "Sold Here: Deluxe Edition")])
    soon.look_games(client, "Nintendo Switch 2")
    media = lambda: {i["title"]: i["media"] for i in soon.ask(["Nintendo Switch 2"])["items"]}
    assert media() == {"Big Port": "key_card", "Star Trip": "physical", "Boxed": "", "Only There": "box", "Torn": "box", "Sold Here: Deluxe Edition": "key_card", "Not On Any List": "physical"}
    hints = {i["title"]: i["hint"] for i in soon.ask(["Nintendo Switch 2"])["items"]}
    assert hints["Only There"] == "Key card in Europe" and "another key card" in hints["Torn"] and hints["Big Port"] == ""
    asked = []
    def shop(req):
        asked.append(req.url.params["s"])
        return httpx.Response(200, json={"code": "OK", "items": [{"title": "Boxed - Nintendo Switch 2"}] if "Boxed" in asked[-1] else []})
    shops = httpx.Client(transport=httpx.MockTransport(shop))
    soon.look_boxes(shops, ["Nintendo Switch 2"], pause=0)
    soon.look_boxes(shops, ["Nintendo Switch 2"], pause=0)
    assert sorted(asked) == ["Boxed Nintendo Switch 2", "Small Download Nintendo Switch 2"]  # once each, and not for what is known
    assert media()["Boxed"] == "box"  # a box, but nobody has said what is on the card

    # A source that is away keeps what it said
    monkeypatch.setattr(soon, "seven_seas", lambda c: (_ for _ in ()).throw(lookup.SourceBusy("away")))
    soon.seven_seas.__name__ = "seven_seas"
    soon.look_books(client)
    assert len(soon.ask(["manga"])["items"]) == 2 and soon.ask(["manga"])["away"] == []  # a day is nothing
    with db.session() as con:
        con.execute("UPDATE lookup_cache SET body=replace(body, ?, '2026-01-01') WHERE code='soon:away'", (date.today().isoformat(),))
        con.commit()
    assert soon.ask(["manga"])["away"] == [{"source": "Seven Seas", "since": "2026-01-01", "ever": True}] and soon.ask(["Nintendo Switch 2"])["away"] == []
    gone = httpx.Client(transport=httpx.MockTransport(lambda req: httpx.Response(403)))
    soon.look_games(gone, "Nintendo Switch 2")
    assert media()["Big Port"] == "key_card"  # it keeps what it knew
    monkeypatch.undo()


def test_only_what_is_followed_is_looked_up(api, monkeypatch):
    from app import soon
    with db.session() as con:
        con.execute("DELETE FROM lookup_cache WHERE code LIKE 'soon:%'")
        con.commit()
    looked = []
    monkeypatch.setattr(soon, "look_books", lambda c: looked.append("books"))
    monkeypatch.setattr(soon, "look_games", lambda c, p: looked.append(p))
    monkeypatch.setattr(soon, "look_boxes", lambda c, w: None)
    soon.look()
    assert looked == []
    started = []
    monkeypatch.setattr(main.threading, "Thread", lambda target, args=(), daemon=True: type("T", (), {"start": lambda self: started.append(args)})())
    r = api.get("/api/soon?what=light_novel,Nintendo Switch 2,Bogus").json()
    assert (r["items"], r["first"], started) == ([], ["light_novel", "Nintendo Switch 2"], [(["light_novel", "Nintendo Switch 2"],)])
    soon.look()
    assert looked == ["books", "Nintendo Switch 2"]


def test_a_game_to_come_can_be_on_the_list_until_it_is_here(api):
    home = lib(api, "Video Games")
    body = {"library_id": home, "series": "Star Trip", "volume": 0, "platform": "Nintendo Switch 2", "released": "2099-03", "cover": "up-" + "a" * 14 + ".jpg", "state": "ordered"}
    w = api.put("/api/wants", json=body).json()["wants"]
    assert [(x["series"], x["platform"], x["released"], x["state"]) for x in w] == [("Star Trip", "Nintendo Switch 2", "2099-03", "ordered")]
    api.post("/api/items", json={"library_id": home, "title": "Star Trip", "platform": "PlayStation 5"})
    assert len(api.get("/api/summary").json()["wants"]) == 1  # for another console
    api.post("/api/items", json={"library_id": home, "title": "Star Trip", "platform": "Nintendo Switch 2"})
    assert api.get("/api/summary").json()["wants"] == []
    assert api.put("/api/wants", json={**body, "cover": "../../etc"}).status_code == 422
    assert api.get("/api/covers/up-" + "b" * 14 + ".jpg").status_code == 404


def test_the_white_bars_of_a_shop_go_and_white_of_the_cover_stays():
    from PIL import Image
    from app import covers
    shop = Image.new("RGB", (480, 480), "white")
    shop.paste((30, 60, 50), (0, 105, 480, 380))
    assert abs(covers.trim(shop).height - 272) < 8 and covers.trim(shop).width == 480
    tall = Image.new("RGB", (480, 480), "white")
    tall.paste((30, 60, 50), (60, 0, 360, 480))
    got = covers.trim(tall)
    assert abs(got.width - 297) < 8 and got.height == 480 and got.getpixel((2, 200)) == got.getpixel((got.width - 3, 200)) == (30, 60, 50)
    logo = Image.new("RGB", (480, 640), "white")
    logo.paste((200, 20, 20), (120, 200, 360, 300))
    assert covers.trim(logo).size == (480, 640)


def test_a_photo_of_everything_in_the_box_gives_way_to_the_poster(api, monkeypatch):
    from io import BytesIO
    from PIL import Image
    def picture(size):
        Image.effect_noise(size, 60).convert("RGB").save(out := BytesIO(), "PNG")
        return out.getvalue()
    web = {"https://images.igdb.com/shop.jpg": picture((480, 300)), "https://images.igdb.com/p.jpg": picture((300, 400))}
    monkeypatch.setattr(main, "download", lambda url, *a: web[url])
    monkeypatch.setattr(main.boxes, "find", lambda *a, **k: [])
    monkeypatch.setattr(lookup, "by_title", lambda *a, **k: [])
    monkeypatch.setattr(main.keys, "status", lambda: {"igdb": {"on": True}})
    monkeypatch.setattr(lookup, "igdb_search", lambda client, q, exact=False: [dict(title="Gate 1.5 + 2.5", names=[], platforms=["Nintendo Switch 2"], cover_url="https://images.igdb.com/p.jpg")] if q == "Gate 1.5 + 2.5" else [])
    me = api.post("/api/items", json={"library_id": lib(api, "Video Games"), "title": "Gate I.5 + II.5: SteelBook Edition", "platform": "Nintendo Switch 2"}).json()["id"]
    was = main.keep_cover(me, "", main.shrink(web["https://images.igdb.com/shop.jpg"]))
    main.tend(me, None)
    now = api.get(f"/api/items/{me}").json()["cover"]
    assert was and now != was and Image.open(main.db.COVERS / now).size == (300, 400)
    main.tend(me, None)
    assert api.get(f"/api/items/{me}").json()["cover"] == now


def test_dot_hack_is_spelled_two_ways():
    assert boxes.called(".hack//G.U. Vol. 1: Saitan") == boxes.called("Dot Hack G.U. Vol. 1 - Saitan (Japan)")
    assert boxes.called(".hack//G.U. Vol. 3: Aruku Youna Hayasa de") == boxes.called("Dot Hack G.U. Vol. 3 - Aruku You na Hayasa de (Japan) (v1.00)")


def test_a_steam_library_comes_in_once(api, monkeypatch):
    import httpx
    from app import keys, steam
    home, games = lib(api, "Video Games"), [{"appid": 1, "name": "Quest™"}, {"appid": 2, "name": "Here Already"}, {"appid": 3, "name": "Third"}]
    def site(request):
        q = request.url.params
        if q["key"] != "good":
            return httpx.Response(403)
        if "ResolveVanityURL" in request.url.path:
            return httpx.Response(200, json={"response": {"steamid": "76561197972495328"} if q["vanityurl"] == "someone" else {"success": 42}})
        assert q["steamid"] == "76561197972495328"
        return httpx.Response(200, json={"response": {"games": games} if games else {}})
    real = httpx.Client
    monkeypatch.setattr(steam.httpx, "Client", lambda **k: real(transport=httpx.MockTransport(site)))
    saved = {"STEAM_KEY": "good", "STEAM_PROFILE": "https://steamcommunity.com/id/someone/"}
    monkeypatch.setattr(keys, "get", lambda name: saved.get(name, ""))
    api.post("/api/items", json={"library_id": home, "title": "Here already", "platform": "PC"})
    assert steam.look() == 2 and steam.look() == 0
    mine = {i["title"]: i for i in api.get("/api/sync").json()["items"] if i["platform"] == "PC"}
    assert set(mine) == {"Quest", "Third", "Here already"} and mine["Quest"]["media"] == "digital"
    assert api.get(f"/api/items/{mine['Quest']['id']}").json()["copies"][0]["acquired_on"] is None
    api.delete(f"/api/items/{mine['Third']['id']}")
    games.append({"appid": 4, "name": "Bought Later"})
    with main.db.session() as con:
        con.execute("UPDATE meta SET value='2020-01-01 '||? WHERE key='steam'", (saved["STEAM_PROFILE"],))
    assert steam.look() == 1  # the one taken out stays out
    late = next(i for i in api.get("/api/sync").json()["items"] if i["title"] == "Bought Later")
    assert api.get(f"/api/items/{late['id']}").json()["copies"][0]["acquired_on"]
    with pytest.raises(keys.Rejected, match="valid"):
        keys.verify("steam", saved | {"STEAM_KEY": "bad"})
    with pytest.raises(keys.Rejected, match="profile"):
        keys.verify("steam", saved | {"STEAM_PROFILE": "nobody"})
    games.clear()
    with pytest.raises(keys.Rejected, match="Game details"):
        keys.verify("steam", saved)


def test_scanning_the_right_game_offers_to_correct_the_wrong_entry(api, monkeypatch):
    home = lib(api, "Video Games")
    wrong = api.post("/api/items", json={"library_id": home, "title": "Dissidia 012 Prologus: Final Fantasy", "platform": "PSP"}).json()["id"]
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(kind="game", title="Dissidia 012 [duodecim] Final Fantasy", subtitle="", series="", volume=None, creators="", publisher="", released="",
                                                                           pages=None, description="", cover_url="", language="", platform="PSP", source="UPCitemdb"), False))
    got = api.post("/api/scan", json={"code": "662248910369", "add": True, "ask": True}).json()
    assert got["result"] == "twin" and got["item"]["id"] == wrong


def test_something_ordered_by_name_keeps_its_day_and_its_cover_until_it_arrives(api, monkeypatch):
    from io import BytesIO
    from PIL import Image
    Image.effect_noise((300, 400), 60).convert("RGB").save(out := BytesIO(), "PNG")
    monkeypatch.setattr(main, "download", lambda url, *a: out.getvalue())
    monkeypatch.setattr(main.keys, "status", lambda: {"igdb": {"on": True}})
    monkeypatch.setattr(lookup, "igdb_search", lambda client, q, exact=False: [dict(title="Star Trip", names=[], platforms=["Nintendo Switch 2"], released="2099-05-01", cover_url="https://images.igdb.com/p.jpg")])
    home = lib(api, "Video Games")
    body = {"library_id": home, "series": "Star Trip: Collector's Edition", "volume": 0, "platform": "Nintendo Switch 2", "state": "ordered"}
    api.post("/api/items", json={"library_id": home, "title": "Star Trip", "platform": "Nintendo Switch 2"})
    with main.db.session() as con:
        con.execute("UPDATE items SET created_at='2020-01-01T00:00:00+00:00' WHERE title='Star Trip'")
    assert len(api.put("/api/wants", json={**body, "due": "2099-06-30", "note": " Limited Run Games "}).json()["wants"]) == 1  # the plain one was here before
    w = api.get("/api/summary").json()["wants"][0]
    assert (w["due"], w["note"], w["released"]) == ("2099-06-30", "Limited Run Games", "2099-05-01") and (main.db.COVERS / w["cover"]).is_file()
    w2 = api.put("/api/wants", json={**body, "state": "want"}).json()["wants"][0]  # an older app says nothing of the day or the shop
    assert (w2["due"], w2["note"], w2["cover"], w2["at"], w2["state"]) == (w["due"], w["note"], w["cover"], w["at"], "want")
    assert api.put("/api/wants", json={**body, "due": "", "note": ""}).json()["wants"][0]["due"] == ""
    assert api.put("/api/wants", json={**body, "due": "soon"}).status_code == 422
    api.post("/api/items", json={"library_id": home, "title": "Star Trip [Collector's Edition]", "platform": "Nintendo Switch 2"})
    assert api.get("/api/summary").json()["wants"] == [] and not (main.db.COVERS / w["cover"]).exists()
    api.put("/api/wants", json={**body, "series": "Star Trip 2"})
    cover = api.get("/api/summary").json()["wants"][0]["cover"]
    api.put("/api/wants", json={**body, "series": "Star Trip 2", "state": ""})
    assert not cover or not (main.db.COVERS / cover).exists()


def test_games_found_by_name_say_their_consoles_our_way(monkeypatch):
    monkeypatch.setattr(lookup.keys, "get", lambda name: "x")
    monkeypatch.setattr(lookup, "igdb_search", lambda client, q, exact=False: [dict(title="A", platforms=["PlayStation Portable", "Nintendo Switch 2", "Web browser"])])
    assert lookup.by_title(None, "a", "game")[0]["consoles"] == ["Nintendo Switch 2", "PSP"]
