"""Stands in front of every request: checks who is asking before a body is read, caps its size, and sets safe headers."""
import json
from http.cookies import CookieError, SimpleCookie
from urllib.parse import unquote

from . import signin

LIMIT = 8_000_000  # far above the largest list of cards, far below the container's memory
# What a device that isn't signed in can reach, with little room to say anything.
OPEN = {"/api/health", "/api/signin", "/api/signin/wait", "/api/setup"}
SMALL = 10_000
HEADERS = [(b"x-content-type-options", b"nosniff"), (b"referrer-policy", b"no-referrer"), (b"x-frame-options", b"DENY")]


class TooBig(Exception):
    pass


class Gate:
    def __init__(self, app):
        self.app = app

    def who(self, scope) -> str | None:
        headers = {k: v.decode("latin-1") for k, v in scope["headers"]}
        given = headers.get(b"authorization", "").removeprefix("Bearer ")
        if not given and scope["method"] == "GET" and scope["path"].startswith("/api/covers/"):
            # The web page shows covers as plain pictures, which can't carry a header. The cookie works for nothing else.
            try:
                jar = SimpleCookie(headers.get(b"cookie", ""))
            except CookieError:
                return None
            return signin.allowed(unquote(jar["covers"].value), covers=True) if "covers" in jar else None
        return signin.allowed(given)

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)

        async def reply(status: int, detail: str):
            body = json.dumps({"detail": detail}).encode()
            await send({"type": "http.response.start", "status": status,
                        "headers": [(b"content-type", b"application/json"), (b"content-length", str(len(body)).encode()), (b"connection", b"close"), *HEADERS]})
            await send({"type": "http.response.body", "body": body})

        limit = SMALL
        if scope["path"].startswith("/api/") and scope["path"] not in OPEN:
            if not (me := self.who(scope)):
                return await reply(401, "Sign in first")
            scope.setdefault("state", {})["me"] = me
            limit = LIMIT
        size = next((v for k, v in scope["headers"] if k == b"content-length"), b"0")
        if not size.isdigit() or int(size) > limit:
            return await reply(413, "That is too much to send at once")
        seen, started = 0, False

        async def counted():
            nonlocal seen
            message = await receive()
            seen += len(message.get("body", b""))
            if seen > limit:  # sent in pieces without saying how large it is
                raise TooBig
            return message

        async def dressed(message):
            nonlocal started
            if message["type"] == "http.response.start":
                started = True
                message = {**message, "headers": [*message.get("headers", []), *HEADERS]}
            await send(message)

        try:
            await self.app(scope, counted, dressed)
        except TooBig:
            if not started:
                await reply(413, "That is too much to send at once")
