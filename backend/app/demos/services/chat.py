"""Chat application operations."""

import time
from ...errors import ServiceError, require


def send_message(store, session, payload):
    require(payload, {"conversationId": str, "text": str})
    store.chat_state(session)
    if session["chat"]["responding"]:
        raise ServiceError("A response is already in progress")
    if (
        payload["conversationId"] != session["chat"]["conversationId"]
        or not payload["text"].strip()
        or len(payload["text"]) > 4000
    ):
        raise ServiceError("Invalid message")
    if len(session["chat"]["messages"]) >= 100:
        raise ServiceError("Demo conversation limit reached")
    n = len(session["chat"]["messages"]) + 1
    session["chat"]["messages"].append(
        {
            "id": f"message-{n}",
            "roleLabel": "You",
            "blocks": [
                {"id": f"block-user-{n}", "kind": "text", "text": payload["text"]}
            ],
        }
    )
    session["chat"]["messages"].append(
        {
            "id": f"message-{n + 1}",
            "roleLabel": "Assistant · demo",
            "blocks": [{"id": f"block-demo-{n + 1}", "kind": "text", "text": ""}],
        }
    )
    session["chat"]["responding"] = True
    session["stream"] = {
        "start": time.monotonic(),
        "text": "This is a simulated response from the local Python service. Garden House is a quiet Lisbon option. Open the hotel card above to explore its details.",
    }
    return {"data": store.chat_state(session)}
