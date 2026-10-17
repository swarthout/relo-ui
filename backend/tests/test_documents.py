"""The backend must run from its own assets, without the documentation checkout."""

import json
from pathlib import Path
import shutil
import tempfile
import unittest
import xml.etree.ElementTree as ET

from app.documents import UI_ROOT, load_documents


class DocumentTests(unittest.TestCase):
    def test_assets_are_self_contained_and_preserve_handler_source(self):
        with tempfile.TemporaryDirectory() as directory:
            copied_ui = Path(directory) / "ui"
            shutil.copytree(UI_ROOT, copied_ui)
            documents = load_documents(copied_ui)
            self.assertEqual(15, len(documents))
            for document in documents.values():
                root = ET.fromstring(document["source"])
                self.assertEqual("UI", root.tag)
                self.assertEqual(
                    1, len([child for child in root if child.tag != "Component"])
                )
            settings = ET.fromstring(documents["settings"]["source"])
            button = settings.find(".//Button[@title='Save']")
            self.assertIn(
                "call settings.save with draft into saved", button.get("on-press")
            )

    def test_editing_backend_seed_changes_served_document(self):
        with tempfile.TemporaryDirectory() as directory:
            copied_ui = Path(directory) / "ui"
            shutil.copytree(UI_ROOT, copied_ui)
            path = copied_ui / "screens/settings/data.json"
            path.write_text(
                json.dumps({"name": "Backend-owned", "notifications": False})
            )
            self.assertEqual(
                "Backend-owned", load_documents(copied_ui)["settings"]["data"]["name"]
            )

    def test_resource_selection_uses_requested_hotel_and_product(self):
        from app.demos.store import DemoStore
        from app.errors import ServiceError

        store = DemoStore()
        hotel = store.document("shared-hotel-details", "a", "riverside")
        self.assertEqual("Riverside Rooms", hotel["data"]["hotel"]["name"])
        product = store.document("ecommerce", "a", "bag-1")
        self.assertEqual("Daypack", product["data"]["product"]["name"])
        result = store.action(
            "cart.add",
            {"productId": "bag-1", "variantId": "bag-moss", "quantity": 2},
            "a",
        )
        self.assertEqual("Added 2 Moss daypacks to your cart.", result["message"])
        with self.assertRaises(ServiceError):
            store.document("ecommerce", "a", "missing")

    def test_shared_templates_are_selected_explicitly(self):
        documents = load_documents()
        for slug in ("shared-explore", "shared-hotel-details"):
            root = ET.fromstring(documents[slug]["source"])
            names = [node.get("name") for node in root.findall("Component")]
            self.assertEqual(len(names), len(set(names)))
            self.assertIn("SaveHotel", names)
            self.assertIn("favorites.save", documents[slug]["source"])


if __name__ == "__main__":
    unittest.main()
