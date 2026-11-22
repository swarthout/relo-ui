"""HTTP transport: routes, JSON validation, caching and error responses."""

from copy import deepcopy
from pathlib import Path
import hashlib
import json
import math
from http.server import BaseHTTPRequestHandler
from urllib.parse import parse_qs, urlparse
from .documents import EXAMPLES
from .errors import ServiceError


def reject_nonfinite(value):
    raise ValueError("Nonfinite number")


def finite_float(value):
    number = float(value)
    if not math.isfinite(number):
        reject_nonfinite(value)
    return number


def handler(store):
    class Handler(BaseHTTPRequestHandler):
        server_version = "ReloDemo/0.1"
        timeout = 10

        def log_message(self, format, *args):
            print(
                f"{self.command} {urlparse(self.path).path} {(args[1] if len(args) > 1 else '')}",
                flush=True,
            )

        def respond(self, status, value=None, etag=None):
            body = (
                b""
                if value is None
                else json.dumps(value, ensure_ascii=False, allow_nan=False).encode()
            )
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "private, no-cache")
            self.send_header("Vary", "X-Demo-Session")
            self.send_header("Content-Length", str(len(body)))
            if etag:
                self.send_header("ETag", etag)
            self.end_headers()
            if body:
                self.wfile.write(body)

        def do_GET(self):
            try:
                path = urlparse(self.path).path
                key = self.headers.get("X-Demo-Session", "default")
                if path.startswith("/images/"):
                    name = path.removeprefix("/images/")
                    is_demo_photo = name.startswith("airbnb/") and name.removeprefix("airbnb/") in {
                        "1018.jpg", "1015.jpg", "1016.jpg", "1036.jpg", "1040.jpg",
                        "1043.jpg", "1050.jpg", "1051.jpg", "1056.jpg", "1067.jpg",
                        "nyc-1.jpg", "nyc-2.jpg", "nyc-3.jpg",
                        "tahoe-pool.png", "tahoe-lodge.png", "tahoe-room.png", "tahoe-lake.png",
                    }
                    is_steam_photo = name.startswith("steam/") and name.removeprefix("steam/") in {
                        "racer.jpg", "car-road.jpg", "mountains.jpg", "forest.jpg",
                        "space.jpg", "controller.jpg", "city.jpg", "adventure.jpg",
                    }
                    is_documentation_photo = name in {
                        "documentation/fieldtrip-coast.jpg", "documentation/fieldtrip-country.jpg",
                        "documentation/fieldtrip-harbor.jpg", "documentation/fieldtrip-village.jpg", "documentation/orbitfall.png",
                        "documentation/sidequest-city.jpg", "documentation/sidequest-forest.jpg",
                        "documentation/sidequest-space.jpg", "documentation/sidequest-mountains.jpg",
                    }
                    if name not in {"coast.png", "hotel.png", "mug.png", "bag.png"} and not (is_demo_photo or is_steam_photo or is_documentation_photo):
                        raise ServiceError("Not found", "unavailable", 404)
                    body = (
                        Path(__file__).parent / "static" / "images" / name
                    ).read_bytes()
                    self.send_response(200)
                    self.send_header("Content-Type", "image/jpeg" if name.endswith(".jpg") else "image/png")
                    self.send_header("Content-Length", str(len(body)))
                    self.send_header("Cache-Control", "public, max-age=3600")
                    self.end_headers()
                    self.wfile.write(body)
                    return
                if path == "/health":
                    value = {"status": "ok"}
                elif path == "/examples":
                    value = {
                        "examples": [
                            {
                                "id": identifier,
                                "title": title,
                                "description": description,
                            }
                            for identifier, title, description in EXAMPLES
                        ]
                    }
                elif path.startswith("/api/assistant/"):
                    value = store.assistant.get(path.removeprefix("/api/assistant/"), key, parse_qs(urlparse(self.path).query))
                elif path.startswith("/ui/"):
                    query = parse_qs(urlparse(self.path).query)
                    resource_id = query.get("id", [None])[0]
                    value = store.document(path[4:], key, resource_id)
                elif path == "/api/chat-state":
                    with store.lock:
                        value = store.chat_state(store.session(key))
                elif path == "/api/host-state":
                    with store.lock:
                        session = store.session(key)
                        value = deepcopy(
                            {"favorites": session["favorites"], "cart": session["cart"]}
                        )
                else:
                    raise ServiceError("Not found", "unavailable", 404)
                canonical = json.dumps(
                    value, ensure_ascii=False, sort_keys=True, separators=(",", ":")
                ).encode()
                etag = '"' + hashlib.sha256(canonical).hexdigest() + '"'
                if self.headers.get("If-None-Match") == etag:
                    self.respond(304, etag=etag)
                else:
                    self.respond(200, value, etag)
            except ServiceError as error:
                self.respond(
                    error.status,
                    {"error": {"code": error.code, "message": error.message}},
                )

        def do_POST(self):
            try:
                path = urlparse(self.path).path
                if not path.startswith("/api/"):
                    raise ServiceError("Not found", "unavailable", 404)
                if self.headers.get_content_type() != "application/json":
                    raise ServiceError("Expected application/json", "invalidArguments", 415)
                try:
                    length = int(self.headers.get("Content-Length", "0"))
                except ValueError:
                    raise ServiceError("Invalid content length")
                if not 0 < length <= 65536:
                    raise ServiceError("Request size limit")

                def unique(pairs):
                    result = {}
                    for key, value in pairs:
                        if key in result:
                            raise ValueError("Duplicate JSON key")
                        result[key] = value
                    return result

                try:
                    body = self.rfile.read(length)
                    if len(body) != length:
                        raise ValueError("Incomplete request body")
                    payload = json.loads(
                        body,
                        object_pairs_hook=unique,
                        parse_constant=reject_nonfinite,
                        parse_float=finite_float,
                    )
                except TimeoutError:
                    raise ServiceError("Request timed out", "unavailable", 408)
                except (ValueError, UnicodeError, RecursionError):
                    raise ServiceError("Invalid JSON")
                result = store.action(
                    path[5:], payload, self.headers.get("X-Demo-Session", "default")
                )
                self.respond(200, result)
            except ServiceError as error:
                self.respond(
                    error.status,
                    {"error": {"code": error.code, "message": error.message}},
                )

    return Handler
