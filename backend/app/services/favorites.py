"""Favorites application operations."""

from ..errors import ServiceError, require


def save_favorite(store, session, payload):
    require(payload, {"id": str, "saved": bool})
    known = {h["id"] for h in store.documents["shared-explore"]["data"]["hotels"]}
    known.add(store.documents["shared-hotel-details"]["data"]["hotel"]["id"])
    if payload["id"] not in known:
        raise ServiceError("Unknown hotel")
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
