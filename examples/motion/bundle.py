#!/usr/bin/env python3
"""Bundle the shared demo XML with the actual transitive component definitions."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'components/cli'))
from relo_components.authoring import Resolver, definition_map


def build(origins_by_screen=None):
    source = ROOT / 'examples/motion'
    destination = ROOT / 'artifacts/motion/demo/motion'
    destination.mkdir(parents=True, exist_ok=True)
    resolver = Resolver(ROOT, native=("MotionEmblem",))
    definitions = definition_map(source, resolver.locations)
    for path in sorted(source.glob('*.xml')):
        screen = resolver.read(path)
        if screen.tag == 'Component':
            continue
        content, origins = resolver.assemble(screen, definitions)
        target = destination / path.name
        if not target.exists() or target.read_text() != content:
            target.write_text(content)
        if origins_by_screen is not None:
            origins_by_screen[path.stem] = origins
    return destination


if __name__ == '__main__':
    print(build())
