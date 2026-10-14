#!/usr/bin/env python3
"""Bundle the shared demo XML with the actual transitive component definitions."""
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'components/cli'))
from relo_components.cli import definition_map, referenced_definitions


def build():
    source = ROOT / 'examples/motion'
    destination = ROOT / 'artifacts/motion/demo/motion'
    destination.mkdir(parents=True, exist_ok=True)
    definitions = definition_map(ROOT / 'components/xml')
    definitions.update(definition_map(source))
    registry = json.loads((ROOT / 'components/registry/index.json').read_text())
    builtins = set(registry['builtins']) | set(registry.get('nativeComponents', [])) | {'MotionEmblem'}
    for path in sorted(source.glob('*.xml')):
        screen = ET.parse(path).getroot()
        if screen.tag == 'Component':
            continue
        selected = referenced_definitions(definitions, [screen], builtins)
        document = ET.Element('UI')
        for name in selected:
            document.append(definitions[name][1])
        document.append(screen)
        ET.indent(document, space='  ')
        target = destination / path.name
        content = ET.tostring(document, encoding='unicode') + '\n'
        if not target.exists() or target.read_text() != content:
            target.write_text(content)
    return destination


if __name__ == '__main__':
    print(build())
