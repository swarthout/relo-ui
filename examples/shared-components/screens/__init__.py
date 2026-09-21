"""Screen recipes owned by this Python server example."""
from pathlib import Path
from components import card, hotel_card, hotel_map, rating, save_hotel

HERE = Path(__file__).parent

# Each recipe is (root template, component files). Another server could expose
# ordinary handler functions instead; this table is just convenient for the CLI.
SCREENS = {
    "Explore": (HERE / "Explore.xml", (*hotel_card, *card)),
    "HotelDetails": (
        HERE / "HotelDetails.xml",
        (*card, *rating, *save_hotel, *hotel_map),
    ),
}
