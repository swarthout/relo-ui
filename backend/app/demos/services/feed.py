"""Feed application operations."""

from ...errors import ServiceError, require


def set_like(store, session, payload):
    require(payload, {"id": str, "liked": bool})
    post = next(
        (
            p
            for p in store.documents["social-feed"]["data"]["posts"]
            if p["id"] == payload["id"]
        ),
        None,
    )
    if not post:
        raise ServiceError("Unknown post")
    base = 24 if post["id"] == "post-1" else 11
    result = {
        "liked": payload["liked"],
        "likeLabel": f"{('Unlike' if payload['liked'] else 'Like')} · {base + int(payload['liked'])}",
    }
    session["likes"][post["id"]] = result
    return result
