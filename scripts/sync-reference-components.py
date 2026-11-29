#!/usr/bin/env python3
"""Refresh the app-owned unqualified dependencies of reference screens."""
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "components/cli"))
from relo_components.authoring import Resolver, definition_map

ui = root / "backend/app/ui"
catalog = json.loads((ui / "catalog.json").read_text())
resolver = Resolver(ui)
inline = {}
for group in ("reference", "airbnb", "steam"):
    for name, source in definition_map(ui / "components" / group, resolver.locations).items():
        if name in inline:
            raise ValueError(f"Duplicate reference export {name}: {source[0]}")
        inline[name] = source
for screen in catalog:
    if not screen["id"].startswith(("airbnb-", "steam-")):
        continue
    entry = ui / "screens" / screen["id"] / "screen.xml"
    _, origins = resolver.assemble(resolver.read(entry), inline)
    screen["components"] = [
        str(Path(record["path"]).relative_to(ui / "components").with_suffix(""))
        for record in origins.values() if not record["namespace"]
    ]
(ui / "catalog.json").write_text(json.dumps(catalog, indent=2) + "\n")
