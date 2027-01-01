"""Someone's Steam library, added to their games for PC. Their own key asks, from their own server, and nothing goes to Steam."""
import re

import httpx

from . import db, keys, lookup

API = "https://api.steampowered.com"
COVER = "https://cdn.cloudflare.steamstatic.com/steam/apps/{}/library_600x900_2x.jpg"


def _ask(client, path: str, **params) -> dict:
    try:
        r = client.get(f"{API}/{path}", params=params)
    except httpx.HTTPError:
        raise lookup.SourceBusy("no answer from Steam") from None  # the address in the error has the key in it
    if r.status_code in (401, 403):
        raise keys.Rejected("Steam says this key isn't valid.")
    if r.status_code != 200:
        raise lookup.SourceBusy(f"Steam said {r.status_code}")
    return r.json().get("response") or {}


def owned(client, key: str, who: str) -> list[dict]:
    """The games of an account, given as its number, its own name in the address, or the whole address of the profile."""
    who = re.sub(r"^.*steamcommunity\.com/(?:id|profiles)/", "", who.strip()).strip("/").split("/")[0]
    if not re.fullmatch(r"7656\d{13}", who):
        who = _ask(client, "ISteamUser/ResolveVanityURL/v1/", key=key, vanityurl=who).get("steamid") or ""
        if not who:
            raise keys.Rejected("Steam doesn't know that profile. Paste the address of your profile page.")
    got = _ask(client, "IPlayerService/GetOwnedGames/v1/", key=key, steamid=who, include_appinfo=1, include_played_free_games=0)
    if "games" not in got:
        raise keys.Rejected("Steam knows the profile but shows no games. In Steam's privacy settings, set “Game details” to public.")
    return got["games"]


def look() -> int:
    """Add what is new, once a day. What was here before the first look has no date, and a game taken out here stays out."""
    from .main import insert
    key, who = keys.get("STEAM_KEY"), keys.get("STEAM_PROFILE")
    if not (key and who):
        return 0
    with db.session() as con:
        home = con.execute("SELECT id FROM libraries WHERE format='game' ORDER BY position LIMIT 1").fetchone()
        last = con.execute("SELECT value FROM meta WHERE key='steam'").fetchone()
    today = db.now()[:10]
    if not home or last and last["value"] == f"{today} {who}":
        return 0
    with httpx.Client(timeout=30, headers=lookup.UA) as client:
        games = owned(client, key, who)
    added, first = 0, not last or not last["value"].endswith(f" {who}")
    with db.session() as con:
        seen = {r[0] for r in con.execute("SELECT app FROM steam")}
        here = {db.family(r[0]) for r in con.execute("SELECT title FROM items WHERE library_id=? AND platform='PC'", (home["id"],))}
        for g in games:
            title = re.sub(r"[™®©]", "", g.get("name") or "").strip()
            if g["appid"] in seen or not title:
                continue
            con.execute("INSERT INTO steam VALUES(?)", (g["appid"],))
            if db.family(title) not in here:
                here.add(db.family(title))
                item = insert(con, {"title": title, "platform": "PC", "cover_url": COVER.format(g["appid"]), "source": "Steam"}, home["id"], on=today, media="digital")
                if first:
                    con.execute("UPDATE copies SET acquired_on=NULL WHERE item_id=?", (item,))
                added += 1
        con.execute("INSERT OR REPLACE INTO meta VALUES('steam',?)", (f"{today} {who}",))
    return added
