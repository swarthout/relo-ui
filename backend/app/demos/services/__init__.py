"""Explicit action-to-service routing."""

from .settings import save_settings
from .feed import set_like
from .cart import add_to_cart
from .hotels import search_hotels
from .favorites import save_favorite
from .chat import send_message

from . import component_demos

ACTIONS = {
    **{f"demo.{name}": getattr(component_demos, name) for name in ("snapshot", "search", "quote", "book", "cancel", "cart", "checkout")},
    "settings.save": save_settings,
    "feed.like": set_like,
    "cart.add": add_to_cart,
    "hotels.search": search_hotels,
    "favorites.save": save_favorite,
    "chat.send": send_message,
}
