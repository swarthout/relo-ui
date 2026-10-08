#!/usr/bin/env python3
"""Copy the actual transitive XML graph into the shared backend gallery."""
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'cli'))
from relo_components.cli import assemble
backend=root.parent/'backend/app/ui'
for screen in ['controls']:
    entry=root/'examples'/f'{screen}.xml'
    source,origins=assemble(root/'xml',entry)
    bundle=ET.fromstring(source)
    destination=backend/'components/relo-components';destination.mkdir(parents=True,exist_ok=True)
    for definition in list(bundle)[:-1]:
        definition.tail = None
        ET.indent(definition,space='  ')
        (destination/(definition.get('name')+'.xml')).write_text(ET.tostring(definition,encoding='unicode')+'\n')
    screen_dir=backend/'screens'/f'components-{screen}'
    screen_dir.mkdir(parents=True,exist_ok=True)
    (screen_dir/'screen.xml').write_text(entry.read_text())
    catalog=json.loads((backend/'catalog.json').read_text())
    record=next(x for x in catalog if x['id']==f'components-{screen}')
    record['components']=['relo-components/'+d.get('name') for d in list(bundle)[:-1]]
    (backend/'catalog.json').write_text(json.dumps(catalog,indent=2)+'\n')
