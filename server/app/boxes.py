"""The box a game was sold in, for the very console it is for. Collectors scanned nearly all of them, and let programs like this one use them."""
import html
import re
import time
from urllib.parse import quote, unquote

from . import db, launchbox, lookup

# Each source, and what it calls a console.
GAMETDB = {"Nintendo Switch": "switch", "Nintendo 3DS": "3ds", "Nintendo DS": "ds", "Wii U": "wiiu", "Wii": "wii", "GameCube": "wii", "PlayStation 3": "ps3"}
LIBRETRO = {"PSP": "Sony - PlayStation Portable", "PS Vita": "Sony - PlayStation Vita", "PlayStation": "Sony - PlayStation", "PlayStation 2": "Sony - PlayStation 2", "PlayStation 3": "Sony - PlayStation 3",
            "PlayStation 4": "Sony - PlayStation 4", "Nintendo DS": "Nintendo - Nintendo DS", "Nintendo 3DS": "Nintendo - Nintendo 3DS", "Wii": "Nintendo - Wii", "Wii U": "Nintendo - Wii U",
            "GameCube": "Nintendo - GameCube", "Nintendo 64": "Nintendo - Nintendo 64", "SNES": "Nintendo - Super Nintendo Entertainment System", "NES": "Nintendo - Nintendo Entertainment System",
            "Game Boy Advance": "Nintendo - Game Boy Advance", "Game Boy Color": "Nintendo - Game Boy Color", "Game Boy": "Nintendo - Game Boy", "Dreamcast": "Sega - Dreamcast", "Saturn": "Sega - Saturn",
            "Genesis": "Sega - Mega Drive - Genesis", "Xbox": "Microsoft - Xbox", "Xbox 360": "Microsoft - Xbox 360"}

_lists: dict[str, tuple[float, dict]] = {}


def _kept(name: str, make) -> dict:
    """A list of titles, asked for once a day."""
    at, had = _lists.get(name, (0, {}))
    if not had or at < time.time() - 86400:
        _lists[name] = at, had = time.time(), make()
    return had


def called(title: str) -> str:
    """A title without what sources write differently: editions in brackets, "The", and punctuation."""
    t = re.sub(r"\s*[\[(].*", "", re.sub(r"\bdot hack\b", ".hack", html.unescape(title), flags=re.I))
    return db.plain(re.sub(r"^(?:the|a|an) |, (?:the|a|an)\b", "", t.strip(), flags=re.I)) or db.plain(title)


def _text(client, url: str) -> str:
    return lookup._picture(client, url, missing=(403,)).decode("utf-8", "replace")


def _gametdb(client, title: str, platform: str, anywhere=False):
    if not (console := GAMETDB.get(platform)):
        return
    def titles():
        out: dict[str, list[str]] = {}
        for line in _text(client, f"https://www.gametdb.com/{console}tdb.txt?LANG=EN").splitlines():
            if " = " in line:
                number, name = line.split(" = ", 1)
                out.setdefault(called(name), []).append(number.strip())
        return out
    western = lambda n: (not (n[:2] in ("BL", "BC") and n[2] == "U" or len(n) != 9 and n[3:4] == "E"), n)
    numbers = sorted(_kept(console, titles).get(called(title), []), key=western)[:6]
    there = lambda url: len(lookup._picture(client, url, missing=(403,))) > 2000
    for region in ("US", "EN", *(("JA",) if anywhere else ())):  # a game can have a number for each part of the world
        for number in numbers:
            at = f"https://art.gametdb.com/{console}/{{}}/{region}/{number}.jpg".format
            if there(at("coverM")):
                yield at("coverHQ") if there(at("coverHQ")) else at("coverM"), "GameTDB"


def _libretro(client, title: str, platform: str, anywhere=False):
    if not (console := LIBRETRO.get(platform)):
        return
    at = f"https://thumbnails.libretro.com/{quote(console)}/Named_Boxarts/"
    def titles():
        out: dict[str, list[str]] = {}
        for name in re.findall(r'href="([^"/]+\.png)"', _text(client, at)):
            out.setdefault(called(unquote(name)[:-4]), []).append(unquote(name))
        return out
    place = lambda n: next((k for k, where in enumerate(("(USA", "(World", "(Europe", "(Japan")) if where in n), 9)
    for name in sorted(_kept(platform, titles).get(called(title), []), key=lambda n: (place(n), len(n)))[:1]:
        yield at + quote(name), "Libretro"


def _launchbox(client, title: str, platform: str, anywhere=False):
    for url in launchbox.fronts(title, platform, anywhere):
        yield url, "LaunchBox"


def find(client, title: str, platform: str, anywhere=False, names=()):
    """(address, whose it is), best first. Collectors may have it under one of its other [names]. A Japanese box only when asked for boxes from [anywhere]: the poster in English is closer to the one on the shelf."""
    every = list({called(n): n for n in reversed([title, *(n for n in names if n.isascii())])}.values())[::-1]
    for source in (_gametdb, _libretro, _launchbox):
        for name in every:
            yield from source(client, name, platform, anywhere)
