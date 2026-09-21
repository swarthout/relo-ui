"""Python-side partial composition; XML contains only Relo components."""
from pathlib import Path

HERE = Path(__file__).parent

card = (HERE / "Card.xml",)
rating = (HERE / "Rating.xml",)
save_hotel = (HERE / "SaveHotel.xml",)
hotel_map = (HERE / "HotelMap.xml",)

# A reusable group carries the partials it uses. Ordinary Python tuple expansion
# composes the group; there is no Relo import language or dependency descriptor.
hotel_card = (*card, *rating, *save_hotel, HERE / "HotelCard.xml")
