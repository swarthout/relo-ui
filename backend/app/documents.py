"""Load app-owned screen templates, reusable components and seed data.

The catalog explicitly selects each screen's components. This is backend
composition, not a client-side import mechanism. Nothing reads examples/.
"""

import json
from pathlib import Path
import xml.etree.ElementTree as ET

UI_ROOT = Path(__file__).parent / "ui"
CATALOG = json.loads((UI_ROOT / "catalog.json").read_text(encoding="utf-8"))
EXAMPLES = [
    (screen["id"], screen["title"], screen["description"]) for screen in CATALOG
]


def assemble_screen(screen, ui_root=UI_ROOT):
    """Build one Relo document from trusted, application-owned XML files."""
    document = ET.Element("UI")
    names = set()
    for component in screen["components"]:
        path = ui_root / "components" / f"{component}.xml"
        definition = ET.parse(path).getroot()
        name = definition.get("name")
        if definition.tag != "Component" or not name or name in names:
            raise ValueError(f"Invalid or duplicate component: {path}")
        names.add(name)
        document.append(definition)

    screen_path = ui_root / "screens" / screen["id"] / "screen.xml"
    document.append(ET.parse(screen_path).getroot())
    ET.indent(document, space="  ")
    return ET.tostring(document, encoding="unicode")


def load_documents(ui_root=UI_ROOT):
    """Read immutable templates and seed data once when the server starts."""
    catalog = json.loads((ui_root / "catalog.json").read_text(encoding="utf-8"))
    documents = {}
    for screen in catalog:
        data_path = ui_root / "screens" / screen["id"] / "data.json"
        documents[screen["id"]] = {
            "source": assemble_screen(screen, ui_root),
            "data": json.loads(data_path.read_text(encoding="utf-8")),
        }
    return documents
