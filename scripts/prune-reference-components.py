#!/usr/bin/env python3
"""Prune copied reference components while retaining all shared consumers."""
import argparse
import os
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(root / "backend"), str(root / "components/cli")]
from app.assistant.ui import ALLOWED_COMPONENTS, resolver
from app.component_source import COPIED_COMPONENTS, ui_tag
from app.documents import CATALOG, UI_ROOT, screen_bundle
from relo_components.cli import main
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--dry-run", action="store_true")
options = parser.parse_args()
os.chdir(UI_ROOT)
args = ["prune", "--path", "components/relo-components"]
for group in ("airbnb", "steam", "reference"):
    args.extend(["--include", f"components/{group}"])
assistant_sample = ET.Element("Column")
for name in sorted(ALLOWED_COMPONENTS | {"Theme"}):
    ET.SubElement(assistant_sample, ui_tag(name))
_, assistant_origins = resolver().assemble(assistant_sample)
keep = {record["export"] for record in assistant_origins.values()}
for screen in CATALOG:
    if screen["id"].startswith(("airbnb-", "steam-")):
        args.extend(["--entry", f"screens/{screen['id']}/screen.xml"])
    else:
        _, origins = screen_bundle(screen)
        keep.update(record["export"] for record in origins.values() if record["namespace"] == COPIED_COMPONENTS)
for name in sorted(keep):
    args.extend(["--keep", name])
if options.dry_run:
    args.append("--dry-run")
main(args)
