#!/usr/bin/env python3
"""Copy the shared controls gallery and its reachable component sources."""
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "cli"))
from relo_components.authoring import Resolver, rebind_catalog

backend = root.parent / "backend/app/ui"
entry = root / "examples/controls.xml"
resolver = Resolver(root.parent)
_, origins = resolver.assemble(resolver.read(entry))
namespace = "urn:relo:local:components/relo-components"
destination = backend / "components/relo-components"
destination.mkdir(parents=True, exist_ok=True)
for record in origins.values():
    source = Path(record["path"])
    output = destination / (record["export"] + ".xml")
    output.write_text(rebind_catalog(source.read_text(), namespace, source))
screen = backend / "screens/components-controls/screen.xml"
screen.write_text(rebind_catalog(entry.read_text(), namespace, entry))
