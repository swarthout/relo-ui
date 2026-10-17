"""Hotels application operations."""

from copy import deepcopy
from ...errors import require


def search_hotels(store, session, payload):
    require(payload, {"destination": str, "breakfast": bool, "trip": dict})
    hotels = (
        deepcopy(store.documents["travel-hotels"]["data"]["hotels"])
        if payload["destination"].strip().lower() == "lisbon"
        else []
    )
    if payload["breakfast"]:
        hotels = [h for h in hotels if "Breakfast included" in h["amenities"]]
    return {"hotels": hotels}
