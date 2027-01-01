"""Photos for consoles. People have photographed nearly every model for Wikipedia, free for anyone to use, so none have to be kept here."""
import re

from . import lookup

FILES = "https://commons.wikimedia.org/wiki/Special:FilePath/"

# What a console is called, in any spelling, and the photo of it. The first that fits is used, so special models come before the plain one.
PHOTOS = [(re.compile(rf"\b(?:{words})\b", re.I), photo) for words, photo in (
    (r"switch 2", "Nintendo Switch 2 console in handheld mode.png"),
    (r"switch.*\boled|oled.*\bswitch", "Nintendo Switch OLED.png"),
    (r"nintendo switch|switch", "Nintendo-Switch-wJoyCons-BlRd-Standing-FL.jpg"),
    (r"steam ?deck", "Steam Deck (front).png"),
    (r"3ds.*\b(?:xl|ll|mario (?:&|and) luigi)", "Nintendo-3DS-XL-angled.png"),
    (r"(?:nintendo )?3ds", "Nintendo-3DS-AquaOpen.png"),
    (r"dsi", "Nintendo-DSi-Bl-Open.png"),
    (r"nintendo ds|ds lite|nds", "Nintendo-DS-Lite-Black-Open.png"),
    (r"wii ?u", "Wii U Console and Gamepad.png"),
    (r"wii", "Wii-Console.png"),
    (r"game ?cube|ngc", "GameCube-Console-Set.png"),
    (r"nintendo 64|n64", "N64-Console-Set.png"),
    (r"super nintendo|super famicom|snes", "SNES-Mod1-Console-Set.png"),
    (r"nes|nintendo entertainment system", "NES-Console-Set.png"),
    (r"game ?boy advance|gba", "Nintendo-Game-Boy-Advance-Purple-FL.png"),
    (r"game ?boy colou?r|gbc", "Nintendo-Game-Boy-Color-FL.png"),
    (r"game ?boy", "Game-Boy-FL.png"),
    (r"(?:ps|playstation) ?vita", "PlayStation-Vita-1101-FL.png"),
    (r"psp|playstation portable", "PSP-1000.png"),
    (r"(?:ps|playstation) ?4", "PS4-Console-wDS4.png"),
    (r"(?:ps|playstation) ?3.*\bslim", "PS3-slim-console.png"),
    (r"(?:ps|playstation) ?3", "Ps3-fat-console.png"),
    (r"(?:ps|playstation) ?2", "Sony-PlayStation-2-30001-wController-L.jpg"),
    (r"ps ?1|psx|playstation(?! ?\d)", "PSX-Console-wController.png"),
    (r"xbox one", "Microsoft-Xbox-One-Console-Set-wKinect.jpg"),
    (r"xbox 360", "Xbox-360-Pro-wController.jpg"),
    (r"xbox(?! series)", "Xbox-Console-wDuke-L.jpg"),
    (r"dreamcast", "Dreamcast-Console-Set.png"),
    (r"saturn", "Sega-Saturn-Console-Set-Mk2.png"),
    (r"mega ?drive|sega genesis", "Sega-Mega-Drive-JP-Mk1-Console-Set.png"),
)]


def address(name: str) -> str:
    return f"{FILES}{lookup.quote(name)}?width=960"


def photo(title: str, platform="") -> str:
    """The photo for a console, going by its own name before the platform it plays."""
    return next((address(p) for text in (title, platform) for words, p in PHOTOS if words.search(text or "")), "")


# Words that say which one of a model it is.
EDITION = re.compile(r"\b(white|black|red|blue|silver|gold|pink|gr[ae]y|green|purple|yellow|orange|ceramic|pearl|crystal|limited|special|edition|bundle|luigi|zelda|pok[eé]mon|pikachu)\b", re.I)


def plainly(title: str) -> bool:
    """Whether the usual photo of the model will do. A special edition or a color of its own needs its own picture."""
    return not EDITION.search(title)


def more(client, title: str) -> list[tuple[str, str]]:
    """Photos to choose from, of this very edition where there are any: (address, name). From shops, then from people who let others use theirs."""
    words = " ".join(re.sub(r"[\[\](){}]", " ", title).split())
    model = re.sub(r"\s*[\[(].*", "", title)
    out = []
    def ask(url: str, **params) -> dict:
        """One that is busy doesn't keep the others from answering."""
        try:
            return lookup._get(client, url, params=params) or {}
        except lookup.SourceBusy:
            return {}
    shops = ask("https://api.upcitemdb.com/prod/trial/search", s=words, match_mode=1, type="product")
    for item in shops.get("items", [])[:6]:
        out += [(u.replace("http://", "https://"), item["title"][:60]) for u in item.get("images", [])[:2]]
    people = ask("https://api.openverse.org/v1/images/", q=words, page_size=8)
    out += [(p["url"], f"{p['title'] or model} by {p['creator'] or 'someone'}"[:60]) for p in people.get("results", []) if p.get("url")]
    for name in dict.fromkeys((words, model)):
        found = ask("https://commons.wikimedia.org/w/api.php", action="query", format="json", list="search", srsearch=f"{name} filetype:bitmap", srnamespace=6, srlimit=8)
        names = [r["title"].removeprefix("File:") for r in (found.get("query") or {}).get("search", [])]
        out += [(address(n), n.rsplit(".", 1)[0].replace("-", " ")[:60]) for n in names if n.lower().endswith((".png", ".jpg", ".jpeg"))]
    return list({u: (u, n) for u, n in reversed(out)}.values())[::-1]
