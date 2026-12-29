"""Who may come in. One person, any number of devices, each with its own session that can be ended on its own.

A new device needs the password, and then a yes from a device that is already signed in: it shows a number, and
the other device picks the same number out of three. The key in .env sets the password up, and is the way back in
if it is forgotten or no other device is at hand. Nothing secret is stored as it is, only fingerprints of it."""
import hashlib
import hmac
import json
import os
import secrets
import sqlite3
import sys
import threading
import time
from contextlib import contextmanager

from . import db, problems

FILE = db.DATA / "signin.db"  # not in the backups, which leave this machine
TRIES, LOCK = 5, 15 * 60  # wrong passwords before a pause, and how long it lasts
ASKING = 5 * 60  # how long a new device waits for a yes
IDLE = 180 * 86400  # a device unused this long has to sign in again
SHORTEST = 10
SCHEMA = """
CREATE TABLE IF NOT EXISTS account(one INTEGER PRIMARY KEY CHECK(one=1), username TEXT, password TEXT, wrong INTEGER DEFAULT 0, until REAL DEFAULT 0);
CREATE TABLE IF NOT EXISTS sessions(id TEXT PRIMARY KEY, token TEXT UNIQUE, covers TEXT UNIQUE, device TEXT, created REAL, seen REAL);
"""
_one = threading.Lock()  # one password at a time: checking one takes 32 MB, and wrong tries must be counted in order
_asking: dict[str, dict] = {}  # new devices waiting for a yes, by the fingerprint of their secret


class No(Exception):
    def __init__(self, message: str, status: int = 403):
        super().__init__(message)
        self.status = status


@contextmanager
def session():
    con = sqlite3.connect(FILE, timeout=5)
    con.row_factory = sqlite3.Row
    try:
        with con:
            yield con
    finally:
        con.close()


def init() -> None:
    FILE.touch(mode=0o600)
    with session() as con:
        con.executescript(SCHEMA)


def _print(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()


def _hash(password: str, salt: str) -> str:
    return hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt), n=2**15, r=8, p=1, maxmem=2**26).hex()


def _note(what: str, device: str = "") -> None:
    problems.note("signin", what, {"device": device})


def ready() -> bool:
    with session() as con:
        return con.execute("SELECT 1 FROM account").fetchone() is not None


def _open(con: sqlite3.Connection, device: str) -> dict:
    token, covers, now = secrets.token_urlsafe(32), secrets.token_urlsafe(32), time.time()
    con.execute("INSERT INTO sessions VALUES(?,?,?,?,?,?)", (db.new_id(), _print(token), _print(covers), device, now, now))
    return {"token": token, "covers": covers}  # covers opens pictures only, for the web page's cookie


def allowed(token: str, covers: bool = False) -> str | None:
    """The session a request belongs to, or None."""
    if not token:
        return None
    with session() as con:
        row = con.execute(f"SELECT id, seen FROM sessions WHERE {'covers' if covers else 'token'}=?", (_print(token),)).fetchone()
        now = time.time()
        if not row or now - row["seen"] > IDLE:
            return None
        if now - row["seen"] > 600:
            con.execute("UPDATE sessions SET seen=? WHERE id=?", (now, row["id"]))
        return row["id"]


def _set(con: sqlite3.Connection, username: str, password: str) -> None:
    username = username.strip()
    if not username:
        raise No("Choose a username.", 422)
    if len(password) < SHORTEST:
        raise No(f"Use at least {SHORTEST} characters for the password.", 422)
    if password.casefold() in (username.casefold(), username.casefold() * 2) or len(set(password)) < 5:
        raise No("That password is too easy to guess.", 422)
    salt = secrets.token_hex(16)
    con.execute("INSERT OR REPLACE INTO account(one,username,password) VALUES(1,?,?)", (username, f"{salt}:{_hash(password, salt)}"))


def is_owner(login: str) -> bool:
    """Whether Tailscale says this is the owner's own account. Tailscale Serve removes any copy of the header that a
    visitor adds, and the port is only open to this machine, so the name can be trusted."""
    owner = os.environ.get("TAILSCALE_OWNER", "").strip().casefold()
    return bool(owner) and hmac.compare_digest(login.strip().casefold().encode(), owner.encode())


def set_up(key: str, username: str, password: str, device: str, owner: bool = False) -> dict:
    """First use, or starting over with the key from .env. Every other device is signed out.
    The owner's own Tailscale account needs no key, but only while there is no sign-in yet."""
    real = os.environ.get("API_TOKEN", "")
    with _one, session() as con:
        by_key = bool(real) and hmac.compare_digest(key.strip().encode(), real.encode())
        if not by_key and not (owner and not con.execute("SELECT 1 FROM account").fetchone()):
            _note("Wrong recovery key", device)
            raise No("That recovery key is not right.")
        _set(con, username, password)
        con.execute("DELETE FROM sessions")
        _asking.clear()
        _note(f"Sign-in created {'with the recovery key' if by_key else 'by the owner'}", device)
        return _open(con, device)


def _check(con: sqlite3.Connection, username: str, password: str, device: str) -> None:
    """Raises unless both are right. A wrong name takes as long as a wrong password and says the same."""
    row = con.execute("SELECT * FROM account").fetchone()
    if not row:
        raise No("Create your sign-in first.", 409)
    if (wait := row["until"] - time.time()) > 0:
        raise No(f"Too many wrong tries. Try again in {int(wait // 60) + 1} minutes.", 429)
    salt, real = row["password"].split(":")
    right = hmac.compare_digest(_hash(password, salt), real)
    if not (hmac.compare_digest(username.strip().casefold().encode(), row["username"].casefold().encode()) and right):
        wrong = row["wrong"] + 1
        con.execute("UPDATE account SET wrong=?, until=?", (0, time.time() + LOCK) if wrong >= TRIES else (wrong, 0))
        con.commit()  # counted even though this ends in an error
        _note("Locked after too many wrong passwords" if wrong >= TRIES else "Wrong username or password", device)
        raise No("Too many wrong tries. Try again in 15 minutes." if wrong >= TRIES else "Wrong username or password.")
    con.execute("UPDATE account SET wrong=0, until=0")


def sign_in(username: str, password: str, device: str) -> dict:
    with _one, session() as con:
        _check(con, username, password, device)
        others = con.execute("SELECT count(*) FROM sessions WHERE seen>?", (time.time() - IDLE,)).fetchone()[0]
        if not others:
            _note("Signed in", device)
            return _open(con, device)
        secret, numbers = secrets.token_urlsafe(32), secrets.SystemRandom().sample(range(10, 100), 3)
        _asking.clear()  # one at a time, the newest
        _asking[_print(secret)] = {"id": db.new_id(), "device": device, "number": numbers[0], "options": sorted(numbers), "until": time.time() + ASKING, "answer": None}
        _note("A new device asked to sign in", device)
        return {"ask": secret, "number": numbers[0]}


def poll(secret: str) -> dict:
    """What the new device hears while it waits."""
    with _one:
        a = _asking.get(_print(secret))
        if not a or a["until"] < time.time():
            raise No("Nobody answered in time. Sign in again.", 410)
        if a["answer"] is False:
            raise No("The other device said no.")
        return a["answer"] or {}  # stays until it runs out, in case the first reply is lost on the way


def waiting() -> dict | None:
    """What the signed-in devices are asked. Never says which number is right."""
    a = next((a for a in list(_asking.values()) if a["answer"] is None and a["until"] > time.time()), None)
    return a and {k: a[k] for k in ("id", "device", "options")}


def answer(ask: str, number: int | None) -> bool:
    """A number that matches lets the new device in. Another number, or none, turns it away."""
    with _one:
        a = next((a for a in list(_asking.values()) if a["id"] == ask and a["answer"] is None and a["until"] > time.time()), None)
        if not a:
            raise No("That request has run out.", 410)
        if number != a["number"]:
            a["answer"] = False
            _note("A new device was turned away" if number is None else "Wrong number picked for a new device", a["device"])
            return False
        with session() as con:
            a["answer"] = _open(con, a["device"])
        _note("A new device was let in", a["device"])
        return True


def devices(mine: str) -> dict:
    with session() as con:
        rows = con.execute("SELECT id, device, created, seen FROM sessions WHERE seen>? ORDER BY seen DESC", (time.time() - IDLE,)).fetchall()
        name = con.execute("SELECT username FROM account").fetchone()
    return {"username": name[0] if name else "", "devices": [{**r, "this": r["id"] == mine} for r in map(dict, rows)]}


def sign_out(device: str) -> None:
    with session() as con:
        con.execute("DELETE FROM sessions WHERE id=?", (device,))


def change(mine: str, current: str, new: str) -> None:
    """A new password signs every other device out."""
    with _one, session() as con:
        row = con.execute("SELECT username FROM account").fetchone()
        _check(con, row[0] if row else "", current, "")
        _set(con, row[0], new)
        con.execute("DELETE FROM sessions WHERE id<>?", (mine,))
        _asking.clear()
        _note("Password changed")


if __name__ == "__main__":
    init()
    if sys.argv[1:] == ["sign-out-all"]:
        with session() as c:
            print(f"Signed out {c.execute('DELETE FROM sessions').rowcount} devices.")
    elif sys.argv[1:] == ["start-over"]:
        with session() as c:
            c.execute("DELETE FROM sessions")
            c.execute("DELETE FROM account")
        print("The sign-in is gone. Open the library to create a new one. The catalog is untouched.")
    else:
        print(json.dumps({"set up": ready(), "devices": devices("")["devices"]}, indent=1))
