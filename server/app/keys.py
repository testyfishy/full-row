"""API keys typed into Settings. Kept in their own file, so they never end up in a backup."""
import json
import os

import httpx

from . import db

FILE = db.DATA / "keys.json"
SERVICES = {"google_books": ["GOOGLE_BOOKS_KEY"], "igdb": ["IGDB_CLIENT_ID", "IGDB_CLIENT_SECRET"], "thegamesdb": ["THEGAMESDB_KEY"],
            "steam": ["STEAM_KEY", "STEAM_PROFILE"]}


class Rejected(Exception):
    """The service was reached and said no to this key."""


def _saved() -> dict:
    try:
        return json.loads(FILE.read_text())
    except (OSError, ValueError):
        return {}


def get(name: str) -> str:
    return _saved().get(name) or os.environ.get(name, "")


def save(values: dict) -> None:
    part = FILE.with_suffix(".part")
    part.touch(mode=0o600)
    part.write_text(json.dumps({k: v for k, v in {**_saved(), **values}.items() if v}))
    part.replace(FILE)


def status() -> dict:
    """Which services are on. Only the last few characters ever leave the server."""
    return {s: {"on": all(map(get, names)), "hint": get(names[0])[-4:]} for s, names in SERVICES.items()}


def verify(service: str, values: dict) -> bool:
    """Try the key for real. True if it works, False if the service could not be reached."""
    try:
        if service == "google_books":
            r = httpx.get("https://www.googleapis.com/books/v1/volumes", timeout=12,
                          params={"q": "isbn:9780441013593", "maxResults": 1, "key": values["GOOGLE_BOOKS_KEY"]})
            if r.status_code == 403:
                raise Rejected("Google knows this key, but the Books API isn't turned on for it.")
            if r.status_code in (400, 401):
                raise Rejected("Google says this key isn't valid.")
        elif service == "steam":
            from . import lookup, steam
            try:
                with httpx.Client(timeout=20) as client:
                    steam.owned(client, values["STEAM_KEY"], values["STEAM_PROFILE"])
            except lookup.SourceBusy:
                return False
            return True
        elif service == "thegamesdb":
            r = httpx.get("https://api.thegamesdb.net/v1/Platforms", timeout=12, params={"apikey": values["THEGAMESDB_KEY"]})
            if r.status_code in (400, 401, 403):
                raise Rejected("TheGamesDB says this key isn't valid, or that it is used up for this month.")
        else:
            r = httpx.post("https://id.twitch.tv/oauth2/token", timeout=12, data={
                "client_id": values["IGDB_CLIENT_ID"], "client_secret": values["IGDB_CLIENT_SECRET"],
                "grant_type": "client_credentials"})
            if r.status_code in (400, 401, 403):
                raise Rejected("Twitch didn't accept that client ID and secret.")
        return r.status_code == 200
    except httpx.HTTPError:
        return False
