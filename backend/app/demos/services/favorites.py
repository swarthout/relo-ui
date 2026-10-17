"""Favorites application operations."""

from ...errors import ServiceError, require


def save_favorite(store, session, payload):
    require(payload, {"id": str, "saved": bool})
    known = {h["id"] for h in store.documents["shared-explore"]["data"]["hotels"]}
    known.add(store.documents["shared-hotel-details"]["data"]["hotel"]["id"])
    showcase = store.documents["airbnb-explore"]["data"]
    known.update(item["id"] for section in ("stays", "banff", "activities") for item in showcase[section])
    steam = store.documents["steam-home"]["data"]
    known.update(item["id"] for section in ("featured", "discounts", "recommended") for item in steam[section])
    if payload["id"] not in known:
        raise ServiceError("Unknown favorite")
    result = {
        "id": payload["id"],
        "saved": payload["saved"],
        "label": "Saved" if payload["saved"] else "Save hotel",
    }
    session["favorites"][payload["id"]] = {
        "saved": result["saved"],
        "label": result["label"],
    }
    return result
