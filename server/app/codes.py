"""Barcode clean-up. Phones report the same product several ways; store one form."""
import re


def _ean_check(d12: str) -> str:
    s = sum(int(c) * (3 if i % 2 else 1) for i, c in enumerate(d12))
    return str((10 - s % 10) % 10)


def isbn10_to_13(code: str) -> str:
    core = "978" + code[:9]
    return core + _ean_check(core)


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
    if len(code) == 12:
        code = "0" + code
    if len(code) != 13 or _ean_check(code[:12]) != code[12]:
        return ""
    return code


def is_isbn(code: str) -> bool:
    return code.startswith(("978", "979")) and not code.startswith("9790")


def is_japanese_price_code(code: str) -> bool:
    """Japanese books carry a second barcode (191/192...) holding only price and category."""
    return code.startswith(("191", "192"))
