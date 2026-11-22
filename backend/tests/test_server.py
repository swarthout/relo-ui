import json
import threading
import unittest
from http.server import ThreadingHTTPServer
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from app.demos.store import DemoStore
from app.errors import ServiceError
from app.http import handler
from app.documents import EXAMPLES


class BackendTests(unittest.TestCase):
    def setUp(self):
        self.store = DemoStore()

    def test_all_documents(self):
        self.assertEqual(17, len(self.store.documents))
        for slug, _, _ in EXAMPLES:
            doc = self.store.document(slug, "a")
            self.assertIsInstance(doc["source"], str)
            self.assertIsInstance(doc["data"], dict)

    def test_settings_canonicalization_and_isolation(self):
        self.assertEqual(
            {"name": "Alex", "notifications": False},
            self.store.action(
                "settings.save", {"name": " Alex ", "notifications": False}, "a"
            ),
        )
        self.assertEqual("Alex", self.store.document("settings", "a")["data"]["name"])
        self.assertNotEqual(
            "Alex", self.store.document("settings", "b")["data"]["name"]
        )

    def test_invalid_settings(self):
        for value in (
            {"name": "", "notifications": True},
            {"name": "x", "notifications": "true"},
            {"name": "x", "notifications": True, "extra": 1},
        ):
            with self.assertRaises(ServiceError):
                self.store.action("settings.save", value, "a")

    def test_like_is_idempotent(self):
        payload = {"id": "post-1", "liked": True}
        self.assertEqual(
            self.store.action("feed.like", payload, "a"),
            self.store.action("feed.like", payload, "a"),
        )
        self.assertEqual(
            "Unlike · 25",
            self.store.document("social-feed", "a")["data"]["posts"][0]["likeLabel"],
        )

    def test_cart_validates_selection(self):
        self.assertIn(
            "Ocean",
            self.store.action(
                "cart.add",
                {"productId": "mug-1", "variantId": "mug-blue", "quantity": 2},
                "a",
            )["message"],
        )
        for quantity in (True, 0, 1.5, 100):
            with self.assertRaises(ServiceError):
                self.store.action(
                    "cart.add",
                    {
                        "productId": "mug-1",
                        "variantId": "mug-blue",
                        "quantity": quantity,
                    },
                    "a",
                )

    def test_search_filter_and_empty(self):
        payload = {"destination": "Lisbon", "breakfast": True, "trip": {}}
        self.assertEqual(
            1, len(self.store.action("hotels.search", payload, "a")["hotels"])
        )
        payload["destination"] = "Unknown"
        self.assertEqual([], self.store.action("hotels.search", payload, "a")["hotels"])

    def test_favorites_shared_state(self):
        hotel = self.store.documents["shared-explore"]["data"]["hotels"][0]["id"]
        result = self.store.action("favorites.save", {"id": hotel, "saved": True}, "a")
        self.assertTrue(result["saved"])
        self.assertTrue(self.store.session("a")["favorites"][hotel]["saved"])

    def test_chat_stream_uses_stable_ids_and_literal_prose(self):
        payload = {"conversationId": "chat-1", "text": '<Button on-press="bad"/>'}
        initial = self.store.action("chat.send", payload, "a")["data"]
        ids = [m["id"] for m in initial["messages"]]
        self.assertEqual(payload["text"], initial["messages"][-2]["blocks"][0]["text"])
        with self.assertRaises(ServiceError):
            self.store.action("chat.send", payload, "a")
        self.store.session("a")["stream"]["start"] -= 10
        done = self.store.chat_state(self.store.session("a"))
        self.assertFalse(done["responding"])
        self.assertEqual(ids, [m["id"] for m in done["messages"]])
        self.assertIn("simulated", done["messages"][-1]["blocks"][0]["text"])

    def test_unknown_action_and_document(self):
        with self.assertRaises(ServiceError):
            self.store.action("unknown.call", {}, "a")
        with self.assertRaises(ServiceError):
            self.store.document("../settings", "a")

    def test_steam_game_uses_selected_store_card(self):
        game = self.store.document("steam-game", "a", "talos")["data"]["game"]
        self.assertEqual("The Talos Principle 2", game["title"])
        self.assertEqual("$2.99", game["price"])
        saved = self.store.action("favorites.save", {"id": "forza", "saved": True}, "a")
        self.assertTrue(saved["saved"])
        with self.assertRaises(ServiceError):
            self.store.document("steam-game", "a", "missing")


class HttpTests(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), handler(DemoStore()))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def test_placeholder_images_are_served_from_an_explicit_allowlist(self):
        for name in ("mug", "bag", "hotel", "coast"):
            with urlopen(self.base + f"/images/{name}.png") as response:
                self.assertEqual("image/png", response.headers["Content-Type"])
                body = response.read()
                self.assertTrue(body.startswith(b"\x89PNG\r\n\x1a\n"))
                self.assertEqual(len(body), int(response.headers["Content-Length"]))
        for name, content_type, signature in (
            ("airbnb/tahoe-pool.png", "image/png", b"\x89PNG\r\n\x1a\n"),
            ("airbnb/nyc-1.jpg", "image/jpeg", b"\xff\xd8"),
            ("steam/racer.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/fieldtrip-coast.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/fieldtrip-country.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/fieldtrip-harbor.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/orbitfall.png", "image/png", b"\x89PNG\r\n\x1a\n"),
            ("documentation/sidequest-city.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/sidequest-forest.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/sidequest-space.jpg", "image/jpeg", b"\xff\xd8"),
            ("documentation/sidequest-mountains.jpg", "image/jpeg", b"\xff\xd8"),
        ):
            with urlopen(self.base + f"/images/{name}") as response:
                self.assertEqual(content_type, response.headers["Content-Type"])
                self.assertTrue(response.read().startswith(signature))
        for path in (
            "/images/missing.png",
            "/images/../http.py",
            "/images/%2e%2e/http.py",
        ):
            with self.assertRaises(HTTPError) as error:
                urlopen(self.base + path)
            self.assertEqual(404, error.exception.code)
            error.exception.close()

    def test_etag_and_cache_partition_headers(self):
        with urlopen(self.base + "/ui/settings") as response:
            etag = response.headers["ETag"]
            self.assertEqual("private, no-cache", response.headers["Cache-Control"])
            self.assertEqual("X-Demo-Session", response.headers["Vary"])
        with self.assertRaises(HTTPError) as error:
            urlopen(
                Request(self.base + "/ui/settings", headers={"If-None-Match": etag})
            )
        self.assertEqual(304, error.exception.code)
        error.exception.close()
        with urlopen(
            Request(
                self.base + "/api/settings.save",
                data=b'{"name":"Changed","notifications":true}',
                headers={"Content-Type": "application/json"},
            )
        ):
            pass
        with urlopen(
            Request(self.base + "/ui/settings", headers={"If-None-Match": etag})
        ) as response:
            self.assertNotEqual(etag, response.headers["ETag"])

    def test_duplicate_json_and_bad_requests(self):
        for body in (
            b'{"name":"a","name":"b","notifications":true}',
            b'{"name":NaN}',
            b'{"name":1e999}',
            b"[]",
        ):
            with self.assertRaises(HTTPError) as error:
                urlopen(Request(self.base + "/api/settings.save", data=body,
                                headers={"Content-Type": "application/json"}))
            self.assertEqual(400, error.exception.code)
            error.exception.close()

    def test_action_rejects_non_json_content_type(self):
        request = Request(
            self.base + "/api/settings.save",
            data=b'{"name":"Changed","notifications":true}',
            headers={"Content-Type": "text/plain"},
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(request)
        self.assertEqual(415, error.exception.code)
        error.exception.close()

    def test_index_and_missing_route(self):
        with urlopen(self.base + "/examples") as response:
            self.assertEqual(17, len(json.load(response)["examples"]))
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/ui/nope")
        self.assertEqual(404, error.exception.code)
        error.exception.close()


if __name__ == "__main__":
    unittest.main()
