"""In-memory demo persistence, isolated by the request session header."""

from copy import deepcopy
import json
from pathlib import Path
import threading
import time
from .documents import load_documents
from .errors import ServiceError
from .services import ACTIONS


class DemoStore:
    def __init__(self):
        self.documents = load_documents()
        self.products = {"mug-1": self.documents["ecommerce"]["data"]}
        for path in (Path(__file__).parent / "data/products").glob("*.json"):
            product = json.loads(path.read_text(encoding="utf-8"))
            self.products[product["product"]["id"]] = product
        self.sessions = {}
        self.lock = threading.RLock()

    def session(self, key):
        if len(key) > 128:
            raise ServiceError("Invalid demo session")
        if key not in self.sessions:
            if len(self.sessions) >= 100:
                raise ServiceError("Demo session limit reached", "unavailable", 503)
            self.sessions[key] = {
                "settings": deepcopy(self.documents["settings"]["data"]),
                "favorites": {},
                "likes": {},
                "cart": [],
                "chat": deepcopy(self.documents["ai-chat"]["data"]),
                "stream": None,
            }
        return self.sessions[key]

    def document(self, slug, key, resource_id=None):
        with self.lock:
            if slug not in self.documents:
                raise ServiceError("Example not found", "unavailable", 404)
            result = deepcopy(self.documents[slug])
            session = self.session(key)
            if slug == "settings":
                result["data"] = deepcopy(session["settings"])
            if slug == "ai-chat":
                result["data"] = self.chat_state(session)
            if slug == "social-feed":
                for post in result["data"]["posts"]:
                    if post["id"] in session["likes"]:
                        post.update(session["likes"][post["id"]])
            if slug == "ecommerce":
                product_id = resource_id or "mug-1"
                if product_id not in self.products:
                    raise ServiceError("Unknown product", "unavailable", 404)
                result["data"] = deepcopy(self.products[product_id])
            if slug == "shared-hotel-details" and resource_id:
                hotels = self.documents["shared-explore"]["data"]["hotels"]
                hotel = next(
                    (item for item in hotels if item["id"] == resource_id), None
                )
                if hotel is None:
                    raise ServiceError("Unknown hotel", "unavailable", 404)
                # Both demo properties use a map region near Lisbon.
                result["data"]["hotel"].update(deepcopy(hotel))
            return result

    def chat_state(self, session):
        stream = session["stream"]
        if stream:
            elapsed = time.monotonic() - stream["start"]
            count = min(len(stream["text"]), max(1, int(elapsed * 45)))
            session["chat"]["messages"][-1]["blocks"][0]["text"] = stream["text"][
                :count
            ]
            if count == len(stream["text"]):
                session["chat"]["responding"] = False
                session["stream"] = None
        return deepcopy(session["chat"])

    def action(self, name, payload, key):
        if not isinstance(payload, dict):
            raise ServiceError("Expected an object")
        operation = ACTIONS.get(name)
        if operation is None:
            raise ServiceError("Unknown action", "unavailable", 404)
        with self.lock:
            return operation(self, self.session(key), payload)
