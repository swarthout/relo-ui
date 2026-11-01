#!/usr/bin/env python3
"""Export shared authoring sources; never maintain a browser backend/template fork."""
import json
from pathlib import Path
import sys
import shutil
import runpy
import xml.etree.ElementTree as ET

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
                        ("components", "Shared XML components"), ("components-controls", "Components gallery"),
                        ("motion-transforms", "Motion · transforms"), ("motion-presence", "Motion · presence"),
                        ("motion-layout", "Motion · layout"), ("airbnb-explore", "Airbnb reference"), ("steam-home", "Steam reference"),
                        ("components-fieldtrip", "Fieldtrip · slow travel"), ("components-sidequest", "Sidequest · independent games")]:
        origins = {}
        if name in {"settings", "components-controls", "airbnb-explore", "steam-home", "components-fieldtrip", "components-sidequest"}:
            item = next(item for item in CATALOG if item["id"] == name)
            source = assemble_screen(item)
            data = json.loads((UI_ROOT / f"screens/{name}/data.json").read_text())
            origins = {component: f"backend/app/ui/components/{component}.xml" for component in item["components"]}
        elif name.startswith("motion-"):
            bundled = runpy.run_path(str(ROOT / "examples/motion/bundle.py"))["build"]()
            source = (bundled / f"{name.removeprefix('motion-')}.xml").read_text()
            data = {}
        else:
            entry = ROOT / f"examples/playground/{name}.xml"
            source, origins = assemble(ROOT / "components/xml", entry) if name == "components" else (entry.read_text(), {})
            origins = {key: f"components/xml/{value}" for key, value in origins.items()}
            data = {}
        def assets(value):
            if isinstance(value, dict):
                return {key: assets(item) for key, item in value.items()}
            if isinstance(value, list):
                return [assets(item) for item in value]
            prefix = "http://127.0.0.1:8080/images/"
            if isinstance(value, str) and value.startswith(prefix):
                path = Path(value.removeprefix(prefix))
                original = (ROOT / "backend/app/static/images" / path).resolve()
                if not original.is_relative_to(ROOT / "backend/app/static/images"):
                    raise ValueError("Image escapes shared assets")
                destination = target.parent / "images" / path
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(original, destination)
                return f"images/{path.as_posix()}"
            return value
        (target / f"{name}.json").write_text(json.dumps({"source": source, "data": assets(data)}, ensure_ascii=False, indent=2) + "\n")
        (target / f"{name}.origins.json").write_text(json.dumps(origins, indent=2) + "\n")
        catalog.append({"id": name, "title": title, "document": f"{name}.json"})
    for item in json.loads((ROOT / "examples/docs/catalog.json").read_text()):
        entry = ROOT / f"examples/docs/{item['id']}.xml"
        # The definition lessons are already self-contained UI documents.
        source, origins = (entry.read_text(), {}) if ET.parse(entry).getroot().tag == "UI" else assemble(ROOT / "components/xml", entry)
        (target / f"{item['id']}.json").write_text(json.dumps({"source": source, "data": item['data']}, ensure_ascii=False, indent=2) + "\n")
        catalog.append({**{key: item[key] for key in ('id', 'title', 'topic', 'guide', 'reference')},
                        "document": item['id'] + '.json', "origin": str(entry.relative_to(ROOT))})
    (target / "index.json").write_text(json.dumps(catalog, indent=2) + "\n")
    (target.parent / "_headers").write_text((ROOT / "web/playground/_headers").read_text())
    print(f"Exported {len(catalog)} shared examples to {target}")


if __name__ == "__main__":
    export()
