from copy import deepcopy
import json
import math
from pathlib import Path
import uuid
from ..errors import ServiceError

CATALOG = json.loads(Path(__file__).with_name("catalog.json").read_text())


def money(value):
    return f"${value:.2f}"


def lookup_products(query="", category="", max_price=0):
    words = query.lower().split()
    products = []
    for original in CATALOG["products"]:
        product = deepcopy(original)
        haystack = json.dumps(product).lower()
        if category and product["category"] != category:
            continue
        if max_price and product["price"] > max_price:
            continue
        if words and not any(word in haystack for word in words):
            continue
        product["priceLabel"] = money(product["price"])
        products.append(product)
    return {"products": products, "demo": True, "currency": "USD", "note": "Curated demo catalog; prices and availability are illustrative."}


def lookup_places(city="", kind=""):
    places = [deepcopy(p) for p in CATALOG["places"] if (not city or city.lower() in p["city"].lower()) and (not kind or p["kind"] == kind)]
    for place in places:
        place["summary"] = place["detail"].removeprefix("Demo · ")
    return {"places": places, "demo": True, "note": "Curated fictional demo places, not live recommendations or availability."}


class ChatDomain:
    def __init__(self, storage):
        self.storage = storage

    def cart_snapshot(self, owner, chat):
        rows = self.storage.resource(owner, chat, "cart", [])
        products = {p["id"]: p for p in CATALOG["products"]}
        items = []
        for row in rows:
            product = products[row["productId"]]
            variant = next(v for v in product["variants"] if v["id"] == row["variantId"])
            total = product["price"] * row["quantity"]
            items.append(dict(row, id=row["productId"] + ":" + row["variantId"], name=product["name"],
                              image=product["image"], imageLabel=product["imageLabel"], summary=product["summary"],
                              variantLabel=variant["label"], priceLabel=money(product["price"]), totalLabel=money(total)))
        total = sum(products[r["productId"]]["price"] * r["quantity"] for r in rows)
        return {"items": items, "total": total, "totalLabel": money(total), "count": sum(r["quantity"] for r in rows),
                "message": "Your demo cart is empty." if not rows else "Demo cart updated.", "demo": True}

    def cart(self, owner, chat, payload):
        operation = payload.get("operation", "add")
        product_id, variant_id = payload.get("productId"), payload.get("variantId")
        product = next((p for p in CATALOG["products"] if p["id"] == product_id), None)
        quantity = payload.get("quantity", 1)
        if operation not in {"add", "set", "remove"} or not product or not any(v["id"] == variant_id for v in product["variants"]):
            raise ServiceError("Choose a valid product and variant")
        if type(quantity) not in {int, float} or not math.isfinite(quantity) or quantity != int(quantity) or not 1 <= quantity <= 20:
            raise ServiceError("Quantity must be a whole number from 1 to 20")
        quantity = int(quantity)
        with self.storage.lock:
            rows = self.storage.resource(owner, chat, "cart", [])
            index = next((i for i, row in enumerate(rows) if row["productId"] == product_id and row["variantId"] == variant_id), None)
            if operation == "remove":
                if index is not None:
                    rows.pop(index)
            elif index is None:
                if len(rows) >= 30:
                    raise ServiceError("Demo cart limit reached")
                rows.append({"productId": product_id, "variantId": variant_id, "quantity": quantity})
            else:
                count = rows[index]["quantity"] + quantity if operation == "add" else quantity
                if count > 20:
                    raise ServiceError("Maximum 20 of each variant")
                rows[index]["quantity"] = count
            self.storage.put_resource(owner, chat, "cart", rows)
            return self.cart_snapshot(owner, chat)

    def checkout(self, owner, chat, message_id, payload):
        if payload.get("confirmed") is not True:
            raise ServiceError("Confirm the simulated checkout first")
        with self.storage.lock:
            key = "checkout:" + message_id
            receipt = self.storage.resource(owner, chat, key, None)
            if receipt:
                return receipt
            cart = self.cart_snapshot(owner, chat)
            if not cart["items"]:
                raise ServiceError("Your demo cart is empty")
            receipt = {"orderId": "DEMO-" + uuid.uuid4().hex[:8].upper(), "items": cart["items"], "totalLabel": cart["totalLabel"],
                       "message": "Demo order confirmed. No payment was taken.", "demo": True}
            # Receipt and cart clearing are one database commit.
            with self.storage.transaction() as db:
                from .storage import encode
                db.execute("INSERT INTO resources VALUES(?,?,?)", (chat, key, encode(receipt)))
                db.execute("UPDATE resources SET value='[]' WHERE chat=? AND key='cart'", (chat,))
            return receipt

    def create_list(self, owner, chat, title, items):
        if not isinstance(title, str) or not 1 <= len(title) <= 120 or not isinstance(items, list) or len(items) > 50:
            raise ServiceError("A list needs a short title and at most 50 items")
        if not all(isinstance(item, str) and 0 < len(item.strip()) <= 160 for item in items):
            raise ServiceError("List items must be nonempty text of at most 160 characters")
        value = {"listId": uuid.uuid4().hex, "title": title,
                 "items": [{"id": uuid.uuid4().hex, "text": text.strip(), "checked": False} for text in items]}
        value["summary"] = f"0 of {len(items)} completed"
        return self.storage.put_resource(owner, chat, "list:" + value["listId"], value)

    def list_action(self, owner, chat, payload):
        list_id = payload.get("listId")
        if not isinstance(list_id, str) or len(list_id) > 64:
            raise ServiceError("Invalid list")
        with self.storage.lock:
            value = self.storage.resource(owner, chat, "list:" + list_id, None)
            if value is None:
                raise ServiceError("List not found", "unavailable", 404)
            operation = payload.get("operation", "snapshot")
            if operation == "add":
                text = payload.get("text")
                if not isinstance(text, str) or not 0 < len(text.strip()) <= 160 or len(value["items"]) >= 50:
                    raise ServiceError("Enter a short item; lists support at most 50 items")
                value["items"].append({"id": uuid.uuid4().hex, "text": text.strip(), "checked": False})
            elif operation in {"toggle", "remove"}:
                item = next((i for i in value["items"] if i["id"] == payload.get("itemId")), None)
                if item is None:
                    raise ServiceError("Item not found")
                if operation == "remove":
                    value["items"].remove(item)
                else:
                    if type(payload.get("checked")) is not bool:
                        raise ServiceError("Provide the desired checked state")
                    item["checked"] = payload["checked"]
            elif operation != "snapshot":
                raise ServiceError("Unknown list operation")
            done = sum(i["checked"] for i in value["items"])
            value["summary"] = f"{done} of {len(value['items'])} completed"
            return self.storage.put_resource(owner, chat, "list:" + list_id, value)
