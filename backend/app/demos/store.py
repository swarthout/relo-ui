"""In-memory demo persistence, isolated by the request session header."""

from copy import deepcopy
import json
from pathlib import Path
import threading
import time
from ..documents import load_documents
from ..errors import ServiceError
from .services import ACTIONS


class DemoStore:
    def __init__(self, *, assistant_fixtures=False):
        self.documents = load_documents()
        self.products = {"mug-1": self.documents["ecommerce"]["data"]}
        for path in (Path(__file__).parents[1] / "data/products").glob("*.json"):
            product = json.loads(path.read_text(encoding="utf-8"))
            self.products[product["product"]["id"]] = product
        self.sessions = {}
        self.lock = threading.RLock()
        self._assistant = None
        self._assistant_lock = threading.Lock()
        self._assistant_fixtures = assistant_fixtures

    @property
    def assistant(self):
        with self._assistant_lock:
            if self._assistant is None:
                from ..assistant.service import AssistantService
                self._assistant = AssistantService(allow_fixtures=self._assistant_fixtures)
            return self._assistant

    def close(self):
        if self._assistant:
            self._assistant.close()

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
            if slug == "airbnb-explore":
                for section in ("stays", "banff", "activities"):
                    for item in result["data"][section]:
                        item["saved"] = session["favorites"].get(item["id"], {}).get("saved", False)
            if slug == "airbnb-saved":
                showcase = self.documents["airbnb-explore"]["data"]
                all_stays = showcase["stays"] + showcase["banff"]
                for section, source in (("stays", all_stays), ("activities", showcase["activities"])):
                    result["data"][section] = [
                        dict(item, saved=True) for item in source
                        if session["favorites"].get(item["id"], {}).get("saved", False)
                    ]
            if slug == "airbnb-stay" and resource_id:
                source = self.documents["airbnb-explore"]["data"]
                item = next((value for value in source["stays"] + source["banff"] if value["id"] == resource_id), None)
                if item is None:
                    raise ServiceError("Unknown stay", "unavailable", 404)
                result["data"]["id"] = item["id"]
                result["data"]["title"] = item["title"]
                result["data"]["shareURL"] = item["shareURL"]
                result["data"]["booking"]["price"] = item["subtitle"].split(" · ")[0]
                result["data"].update(deepcopy(item.get("detail", {})))
                result["data"]["photos"][0]["image"] = item["image"]
            if slug == "airbnb-activity" and resource_id:
                source = self.documents["airbnb-explore"]["data"]["activities"]
                item = next((value for value in source if value["id"] == resource_id), None)
                if item is None:
                    raise ServiceError("Unknown activity", "unavailable", 404)
                result["data"]["id"] = item["id"]
                result["data"]["title"] = item["title"]
                result["data"]["shareURL"] = item["shareURL"]
                result["data"]["booking"]["price"] = item["subtitle"].split(" · ")[0]
                result["data"].update(deepcopy(item.get("detail", {})))
                result["data"]["photos"][0]["image"] = item["image"]
            if slug == "steam-game" and resource_id:
                home = self.documents["steam-home"]["data"]
                items = home["featured"] + home["discounts"] + home["recommended"]
                item = next((value for value in items if value["id"] == resource_id), None)
                if item is None:
                    raise ServiceError("Unknown game", "unavailable", 404)
                game = result["data"]["game"]
                game.update(deepcopy(item))
                result["data"]["media"][0]["image"] = item["image"]
                result["data"]["tags"] = deepcopy(item["tags"])
            if slug == "steam-game":
                from .services.component_demos import state
                result["data"]["owned"] = result["data"]["game"]["id"] in state(session)["library"]
            if slug == "steam-home":
                from .services.component_demos import search
                result["data"]["wishlist"] = search(self, session, {"brand":"steam", "mode":"wishlist"})["items"]
                result["data"]["library"] = search(self, session, {"brand":"steam", "mode":"library"})["items"]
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
        if name.startswith("assistant."):
            return self.assistant.action(name.removeprefix("assistant."), key, payload)
        operation = ACTIONS.get(name)
        if operation is None:
            raise ServiceError("Unknown action", "unavailable", 404)
        with self.lock:
            return operation(self, self.session(key), payload)
