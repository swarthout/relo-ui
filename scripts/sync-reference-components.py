#!/usr/bin/env python3
"""Rebuild explicit backend dependencies from app-owned XML definitions."""
import json
from pathlib import Path
import sys
import tempfile
import shutil
import xml.etree.ElementTree as ET
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'components/cli'))
from relo_components.cli import assemble
ui = root / 'backend/app/ui'
paths = {ET.parse(p).getroot().get('name'): str(p.relative_to(ui / 'components').with_suffix('')) for p in (ui / 'components').rglob('*.xml')}
catalog = json.loads((ui / 'catalog.json').read_text())
for screen in catalog:
    if not screen['id'].startswith(('airbnb-', 'steam-')):
        continue
    with tempfile.TemporaryDirectory() as directory:
        staging = Path(directory).resolve()
        for group in ('relo-components', 'reference', 'airbnb', 'steam'):
            shutil.copytree(ui / 'components' / group, staging / group)
        source, _ = assemble(staging, ui / 'screens' / screen['id'] / 'screen.xml')
    document = ET.fromstring(source)
    screen['components'] = [paths[d.get('name')] for d in list(document)[:-1]]
(ui / 'catalog.json').write_text(json.dumps(catalog, indent=2) + '\n')
