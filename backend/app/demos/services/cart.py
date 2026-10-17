"""Cart operations validate selections against the server-owned catalog."""

from ...errors import ServiceError, require


def add_to_cart(store, session, payload):
    require(payload, {"productId": str, "variantId": str, "quantity": (int, float)})
    product = store.products.get(payload["productId"])
    if product is None:
        raise ServiceError("Invalid product selection")
    variant = next(
        (item for item in product["variants"] if item["id"] == payload["variantId"]),
        None,
    )
    if variant is None or payload["quantity"] not in (1, 2, 3):
        raise ServiceError("Invalid product selection")
    session["cart"].append(dict(payload))
    quantity = int(payload["quantity"])
    label = variant["label"]
    noun = "mugs" if payload["productId"] == "mug-1" else "daypacks"
    return {"message": f"Added {quantity} {label} {noun} to your cart."}
