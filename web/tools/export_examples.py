#!/usr/bin/env python3
"""Export shared authoring sources; never maintain a browser backend/template fork."""
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
sys.path.insert(0, str(ROOT / "components/cli"))
from app.documents import CATALOG, UI_ROOT, assemble_screen
from relo_components.cli import assemble


def export():
    target = ROOT / "web/playground/build/examples"
    target.mkdir(parents=True, exist_ok=True)
    catalog = []
    for name, title in [("counter", "Local state"), ("settings", "Settings · bundled API"),
                        ("bindings", "Host binding"), ("custom", "Custom DOM component"),
                        ("components", "Shared XML components")]:
        origins = {}
        if name == "settings":
            item = next(item for item in CATALOG if item["id"] == name)
            source = assemble_screen(item)
            data = json.loads((UI_ROOT / "screens/settings/data.json").read_text())
            origins = {component: f"backend/app/ui/components/{component}.xml" for component in item["components"]}
        else:
            entry = ROOT / f"examples/playground/{name}.xml"
            source, origins = assemble(ROOT / "components/xml", entry) if name == "components" else (entry.read_text(), {})
            origins = {key: f"components/xml/{value}" for key, value in origins.items()}
            data = {}
        (target / f"{name}.json").write_text(json.dumps({"source": source, "data": data}, ensure_ascii=False, indent=2) + "\n")
        (target / f"{name}.origins.json").write_text(json.dumps(origins, indent=2) + "\n")
        catalog.append({"id": name, "title": title, "document": f"{name}.json"})
    (target / "index.json").write_text(json.dumps(catalog, indent=2) + "\n")
    (target.parent / "_headers").write_text((ROOT / "web/playground/_headers").read_text())
    print(f"Exported {len(catalog)} shared examples to {target}")


if __name__ == "__main__":
    export()
