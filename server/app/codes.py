"""Barcode clean-up. Phones report the same product several ways; store one form."""
import re


def _ean_check(d12: str) -> str:
    s = sum(int(c) * (3 if i % 2 else 1) for i, c in enumerate(d12))
    return str((10 - s % 10) % 10)


def isbn10_to_13(code: str) -> str:
    core = "978" + code[:9]
    return core + _ean_check(core)


def isbn13_to_10(code: str) -> str:
    """The older form, which some publishers still name their pictures by."""
    n = -sum(int(c) * (10 - i) for i, c in enumerate(code[3:12])) % 11
    return code[3:12] + ("X" if n == 10 else str(n))


def valid_isbn10(code: str) -> bool:
    if not re.fullmatch(r"\d{9}[\dX]", code):
        return False
    return sum((10 if c == "X" else int(c)) * (10 - i) for i, c in enumerate(code)) % 11 == 0


CARD = re.compile(r"(mtg|pkm):([a-z0-9._-]+):0*([^\s:/]+)(?::([a-z]+))?")


def is_card(code: str) -> bool:
    return code.startswith(("mtg:", "pkm:"))


def split_card(code: str) -> tuple[str, str, str, str]:
    """'mtg:fic:404:foil' -> game, set, collector number, finish. Cards have no barcode, so this is theirs."""
    game, set_id, number, finish = CARD.fullmatch(code).groups()
    return game, set_id, number, finish or ""


def normalize(raw: str) -> str:
    """One form for every code: a card's set and number, or a 13-digit EAN. '' if it is neither."""
    if m := CARD.fullmatch((raw or "").strip().lower()):
        return ":".join(filter(None, m.groups()))
    code = re.sub(r"[^0-9Xx]", "", raw or "").upper()
    if valid_isbn10(code):
        return isbn10_to_13(code)
    if not code.isdigit():
        return ""
    if len(code) in (15, 18):  # EAN with a price add-on glued on the end
        code = code[:13]
    if len(code) in (14, 17):  # UPC-A with an add-on
        code = code[:12]
    if len(code) == 8 and code[0] in "01":  # UPC-E, the short barcode on small boxes. Its last digits say where the zeros went
        n, d, x = code[0], code[1:6], code[6]
        code = n + (d[:2] + x + "0000" + d[2:] if x in "012" else d[:3] + "00000" + d[3:] if x == "3" else d[:4] + "00000" + d[4] if x == "4" else d + "0000" + x) + code[7]
    if len(code) == 12:
        code = "0" + code
    if len(code) != 13 or _ean_check(code[:12]) != code[12]:
        return ""
    return code


def is_isbn(code: str) -> bool:
    return code.startswith(("978", "979")) and not code.startswith("9790")


# The digits after 978 or 979 say where a book was published. Longest first, so 987 isn't read as 9.
EDITIONS = {"978": {"0": "", "1": "", "2": "French", "3": "German", "4": "Japanese", "5": "Russian", "7": "Chinese", "65": "Portuguese", "85": "Portuguese",
                    "80": "Czech", "83": "Polish", "84": "Spanish", "87": "Danish", "88": "Italian", "89": "Korean", "90": "Dutch", "91": "Swedish", "94": "Dutch",
                    "602": "Indonesian", "623": "Indonesian", "979": "Indonesian", "604": "Vietnamese", "616": "Thai", "974": "Thai", "607": "Spanish", "950": "Spanish",
                    "956": "Spanish", "81": "", "93": "", "962": "", "981": "", "988": "", "968": "Spanish", "970": "Spanish", "987": "Spanish", "957": "Chinese", "986": "Chinese", "626": "Chinese", "967": "Malaysian",
                    "983": "Malaysian", "972": "Portuguese", "989": "Portuguese"},
            "979": {"8": "", "10": "French", "11": "Korean", "12": "Italian", "13": "Spanish"}}


def edition(code: str) -> str:
    """'' for an English-language ISBN or anything that isn't a book, else what kind of edition it is."""
    if not is_isbn(code):
        return ""
    groups, rest = EDITIONS[code[:3]], code[3:]
    return next((groups[rest[:n]] for n in (3, 2, 1) if rest[:n] in groups), "foreign")


def is_japanese_price_code(code: str) -> bool:
    """Japanese books carry a second barcode (191/192...) holding only price and category."""
    return code.startswith(("191", "192"))
