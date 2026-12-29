"""Stands in front of every request: checks the key before a body is read, caps its size, and sets safe headers."""
import hmac
import json
from http.cookies import SimpleCookie
from urllib.parse import unquote

LIMIT = 8_000_000  # far above the largest list of cards, far below the container's memory
HEADERS = [(b"x-content-type-options", b"nosniff"), (b"referrer-policy", b"no-referrer"), (b"x-frame-options", b"DENY")]


class TooBig(Exception):
    pass


class Gate:
    def __init__(self, app, token: str):
        self.app, self.token = app, token.encode()

    def allowed(self, scope) -> bool:
        headers = {k: v.decode("latin-1") for k, v in scope["headers"]}
        given = headers.get(b"authorization", "").removeprefix("Bearer ")
        if not given and scope["method"] == "GET" and scope["path"].startswith("/api/covers/"):
            # The web page shows covers as plain pictures, which can't carry a header. The cookie works for nothing else.
            jar = SimpleCookie(headers.get(b"cookie", ""))
            given = unquote(jar["key"].value) if "key" in jar else ""
        return bool(self.token) and hmac.compare_digest(given.encode(), self.token)

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)

        async def reply(status: int, detail: str):
            body = json.dumps({"detail": detail}).encode()
            await send({"type": "http.response.start", "status": status,
                        "headers": [(b"content-type", b"application/json"), (b"content-length", str(len(body)).encode()), (b"connection", b"close"), *HEADERS]})
            await send({"type": "http.response.body", "body": body})

        if scope["path"].startswith("/api/") and scope["path"] != "/api/health" and not self.allowed(scope):
            return await reply(401, "Wrong or missing access key")
        size = next((v for k, v in scope["headers"] if k == b"content-length"), b"0")
        if not size.isdigit() or int(size) > LIMIT:
            return await reply(413, "That is too much to send at once")
        seen, started = 0, False

        async def counted():
            nonlocal seen
            message = await receive()
            seen += len(message.get("body", b""))
            if seen > LIMIT:  # sent in pieces without saying how large it is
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
