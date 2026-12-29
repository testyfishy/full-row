"""Run with: pytest. No network is used; lookups are replaced with fixed answers."""
import os
import tempfile
from datetime import datetime, timedelta
from pathlib import Path

TMP = Path(tempfile.mkdtemp())
os.environ.update(DATA_DIR=str(TMP / "data"), BACKUP_DIR=str(TMP / "backups"), API_TOKEN="test-token-0123456789")
(TMP / "backups").mkdir()

import pytest
from fastapi.testclient import TestClient

from app import backup, codes, db, keys, lookup, main

H = {"Authorization": "Bearer test-token-0123456789"}
MANGA = "9781974700523"


@pytest.fixture
def api(monkeypatch):
    monkeypatch.setattr(backup, "start", lambda: None)
    monkeypatch.setattr(main, "save_cover", lambda *a, **k: None)
    book = lookup._book("Demon Slayer", "Kimetsu no Yaiba, Vol. 1", "Koyoharu Gotouge", cats="Manga")
    monkeypatch.setattr(lookup, "by_code", lambda con, code, hint="": (dict(book) if code == MANGA else None, False))
    with TestClient(main.app, headers=H) as c:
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


def test_access_key_is_required(api):
    assert api.get("/api/items", headers={"Authorization": "Bearer no"}).status_code == 401
    assert api.get("/api/health", headers={"Authorization": ""}).status_code == 200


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
    assert names[api.post("/api/scan", json={"code": "9781506703817"}).json()["item"]["library_id"]] == "Art Books"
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
    assert libs["Game Art"]["sorts"] == ["art_book"] and libs["Art Books"]["sorts"] == []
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
    api.post("/api/items/move", json={"ids": [item["id"]], "library_id": lib(api, "Art Books")})
    s = api.get("/api/sync", params={"epoch": s["epoch"], "since": s["rev"]}).json()
    assert s["items"][0]["library_id"] == lib(api, "Art Books")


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
