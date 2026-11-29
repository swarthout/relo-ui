"""Load app-owned screen templates, reusable components and seed data.

The catalog lists screen metadata and unqualified app templates. Namespaced
components are resolved from the screen and included transitively.
"""

import json
import xml.etree.ElementTree as ET
from pathlib import Path
from .component_source import Resolver, definition, xml_text

UI_ROOT = Path(__file__).parent / "ui"
CATALOG = json.loads((UI_ROOT / "catalog.json").read_text(encoding="utf-8"))
EXAMPLES = [
    (screen["id"], screen["title"], screen["description"]) for screen in CATALOG
]


def assemble_screen(screen, ui_root=UI_ROOT):
    return screen_bundle(screen, ui_root)[0]


def screen_bundle(screen, ui_root=UI_ROOT, resolver=None):
    """Build a screen and its component origins from the same source graph."""
    resolver = resolver or Resolver(ui_root, native=("Map", "NativeRating"))
    inline = {}
    for component in screen["components"]:
        path = ui_root / "components" / f"{component}.xml"
        element = resolver.read(path)
        name = definition(path, element)
        if name in inline:
            raise ValueError(f"Duplicate component {name}: {path}")
        inline[name] = (path, element)
    screen_path = ui_root / "screens" / screen["id"] / "screen.xml"
    document, origins, _ = resolver.graph(resolver.read(screen_path), inline)
    if document.tag != "UI":
        wrapper = ET.Element("UI")
        wrapper.append(document)
        document = wrapper
    return xml_text(document), origins


def load_documents(ui_root=UI_ROOT):
    """Read immutable templates and seed data once when the server starts."""
    catalog = json.loads((ui_root / "catalog.json").read_text(encoding="utf-8"))
    documents = {}
    resolver = Resolver(ui_root, native=("Map", "NativeRating"))
    for screen in catalog:
        data_path = ui_root / "screens" / screen["id"] / "data.json"
        documents[screen["id"]] = {
            "source": screen_bundle(screen, ui_root, resolver)[0],
            "data": json.loads(data_path.read_text(encoding="utf-8")),
        }
    return documents
