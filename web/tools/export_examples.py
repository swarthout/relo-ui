#!/usr/bin/env python3
"""Export shared authoring sources; never maintain a browser backend/template fork."""
import json
from pathlib import Path
import sys
import shutil
import runpy

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
sys.path.insert(0, str(ROOT / "components/cli"))
from app.documents import CATALOG, UI_ROOT, screen_bundle
from relo_components.cli import assemble
from editor import preview_inputs


def export():
    target = ROOT / "web/playground/build/examples"
    target.mkdir(parents=True, exist_ok=True)
    catalog = []
    motion_origins = {}
    motion_directory = runpy.run_path(str(ROOT / "examples/motion/bundle.py"))["build"](motion_origins)
    for name, title in [("counter", "Local state"), ("settings", "Settings · bundled API"),
                        ("bindings", "Host binding"), ("custom", "Custom DOM component"),
                        ("components", "Shared XML components"), ("components-controls", "Components gallery"),
                        ("motion-transforms", "Motion · transforms"), ("motion-presence", "Motion · presence"),
                        ("motion-layout", "Motion · layout"), ("airbnb-explore", "Airbnb reference"), ("steam-home", "Steam reference"),
                        ("components-fieldtrip", "Fieldtrip · slow travel"), ("components-sidequest", "Sidequest · independent games")]:
        origins = {}
        if name in {"settings", "components-controls", "airbnb-explore", "steam-home", "components-fieldtrip", "components-sidequest"}:
            item = next(item for item in CATALOG if item["id"] == name)
            source, origins = screen_bundle(item)
            entry = UI_ROOT / f"screens/{name}/screen.xml"
            data = json.loads((UI_ROOT / f"screens/{name}/data.json").read_text())
        elif name.startswith("motion-"):
            motion_name = name.removeprefix('motion-')
            source = (motion_directory / f"{motion_name}.xml").read_text()
            origins = motion_origins[motion_name]
            entry = ROOT / f"examples/motion/{motion_name}.xml"
            data = {}
        else:
            entry = ROOT / f"examples/playground/{name}.xml"
            source, origins = assemble(ROOT, entry, native=("CounterBadge",)) if "xmlns:" in entry.read_text() else (entry.read_text(), {})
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
        (target / f"{name}.json").write_text(json.dumps({**preview_inputs(source, entry.read_text(), origins), "data": assets(data)}, ensure_ascii=False, indent=2) + "\n")
        for record in origins.values():
            record["path"] = str(Path(record["path"]).relative_to(ROOT))
        (target / f"{name}.origins.json").write_text(json.dumps(origins, indent=2) + "\n")
        catalog.append({"id": name, "title": title, "document": f"{name}.json"})
    for item in json.loads((ROOT / "examples/docs/catalog.json").read_text()):
        entry = ROOT / f"examples/docs/{item['id']}.xml"
        authored = entry.read_text()
        source, origins = assemble(ROOT, entry) if "xmlns:" in authored else (authored, {})
        (target / f"{item['id']}.json").write_text(json.dumps({**preview_inputs(source, authored, origins), "data": item['data']}, ensure_ascii=False, indent=2) + "\n")
        catalog.append({**{key: item[key] for key in ('id', 'title', 'topic', 'guide', 'reference')},
                        "document": item['id'] + '.json', "origin": str(entry.relative_to(ROOT))})
    (target / "index.json").write_text(json.dumps(catalog, indent=2) + "\n")
    (target.parent / "_headers").write_text((ROOT / "web/playground/_headers").read_text())
    print(f"Exported {len(catalog)} shared examples to {target}")


if __name__ == "__main__":
    export()
