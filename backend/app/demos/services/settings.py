"""Settings application operations."""

from copy import deepcopy
from ...errors import ServiceError, require


def save_settings(store, session, payload):
    require(payload, {"name": str, "notifications": bool})
    name_value = payload["name"].strip()
    if not name_value:
        raise ServiceError("Display name cannot be empty")
    if len(name_value) > 100:
        raise ServiceError("Display name is too long")
    session["settings"] = {
        "name": name_value,
        "notifications": payload["notifications"],
    }
    return deepcopy(session["settings"])
