#!/usr/bin/env python3
"""Build docs assets from the shared examples and real Components definitions."""
import json
from pathlib import Path
import shutil
import sys
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'components/cli'))
from relo_components.cli import assemble

STATIC = ROOT / 'website/static'
DEMOS = STATIC / 'demos'
DEMOS.mkdir(parents=True, exist_ok=True)
runtime = ROOT / 'web/playground/dist'
if not (runtime / 'preview.html').exists():
    raise SystemExit('Build the shared playground first: scripts/web playground')
shutil.copytree(runtime, STATIC / 'demo-runtime', dirs_exist_ok=True)
# Public documentation intentionally excludes the older branded reference apps.
for name in ('airbnb-explore', 'steam-home'):
    for path in (STATIC / 'demo-runtime/examples').glob(f'{name}*'):
        path.unlink()
runtime_index = STATIC / 'demo-runtime/examples/index.json'
runtime_index.write_text(json.dumps([item for item in json.loads(runtime_index.read_text()) if item['id'] not in ('airbnb-explore', 'steam-home')], indent=2) + '\n')
for name in ('airbnb', 'steam'):
    shutil.rmtree(STATIC / 'demo-runtime/images' / name, ignore_errors=True)

catalog = []
def write(name, title, source, data=None, origin=None):
    root = ET.fromstring(source)
    definitions = ''
    if root.tag == 'UI':
        definitions = '\n'.join(ET.tostring(child, encoding='unicode') for child in root if child.tag == 'Component')
        rendered = [child for child in root if child.tag != 'Component']
        if len(rendered) != 1:
            raise ValueError(f'{name}: expected one rendered root')
        root = rendered[0]
    ET.indent(root, space='  ')
    document = {'source': source, 'editorSource': ET.tostring(root, encoding='unicode').strip(),
                'definitions': definitions, 'data': data or {}, 'origin': origin}
    (DEMOS / f'{name}.json').write_text(json.dumps(document, ensure_ascii=False, indent=2) + '\n')
    catalog.append({'id': name, 'title': title})

for name, title in [('welcome', 'Travel card'), ('beautiful-form', 'Workspace form'),
                    ('spring-lab', 'Spring laboratory'), ('task-response', 'Weekend checklist'),
                    ('dynamic-offer', 'Dynamic offer')]:
    path = ROOT / f'examples/playground/{name}.xml'
    source, _ = assemble(ROOT / 'components/xml', path)
    write(name, title, source, {'headline': 'Choose your billing plan'} if name == 'dynamic-offer' else {},
          str(path.relative_to(ROOT)))

for item in json.loads((ROOT / 'web/playground/build/examples/index.json').read_text()):
    if item['id'] in ('airbnb-explore', 'steam-home'):
        continue
    document = json.loads((ROOT / 'web/playground/build/examples' / item['document']).read_text())
    write(item['id'], item['title'], document['source'], document['data'], 'web/tools/export_examples.py')

(DEMOS / 'index.json').write_text(json.dumps(catalog, indent=2) + '\n')
registry = json.loads((ROOT / 'components/registry/index.json').read_text())
(DEMOS / 'registry.json').write_text(json.dumps({'builtins': registry['builtins'], 'items': list(registry['items'])}, indent=2) + '\n')
api = []
for family, item in registry['items'].items():
    exports = []
    for relative in item['files']:
        if not relative.endswith('.xml'):
            continue
        path = ROOT / 'components' / relative
        element = ET.parse(path).getroot()
        if element.get('name') not in item['exports']:
            continue
        events = sorted(set(re.findall(r'\bemit\s+([A-Za-z_][A-Za-z_0-9]*)\s+with', path.read_text())))
        slots = sorted(set(node.get('name', 'default') for node in element.iter('Slot')))
        exports.append({'name': element.get('name'), 'props': element.get('props', ''), 'events': events,
                        'slots': slots, 'source': f'components/{relative}'})
    api.append({'family': family, 'dependencies': item['dependencies'], 'exports': exports})
(DEMOS / 'component-api.json').write_text(json.dumps(api, indent=2) + '\n')

search = []
for path in sorted((ROOT / 'website/docs').rglob('*.mdx')):
    text = path.read_text()
    title = re.search(r'^title: (.+)$', text, re.M).group(1)
    slug = re.search(r'^slug: (.+)$', text, re.M)
    route = slug.group(1) if slug else '/' + str(path.relative_to(ROOT / 'website/docs').with_suffix(''))
    body = re.sub(r'^---.*?---', '', text, count=1, flags=re.S)
    body = re.sub(r'^import .+$', '', body, flags=re.M)
    body = re.sub(r'<[^>]*>', ' ', body)
    body = re.sub(r'[`#*|\[\]{}]', '', body)
    search.append({'title': title, 'url': '/docs' + route, 'text': re.sub(r'\s+', ' ', body).strip()})
for item in api:
    search.append({'title': item['family'].replace('-', ' ').title() + ' · component API',
                   'url': '/docs/components/reference?component=' + item['family'],
                   'text': ' '.join(entry['name'] + ' ' + entry['props'] for entry in item['exports'])})
(STATIC / 'demos/search-index.json').write_text(json.dumps(search, ensure_ascii=False) + '\n')

# Native recordings are generated artifacts; include them when captured locally.
media = STATIC / 'media'
media.mkdir(parents=True, exist_ok=True)
available = {}
for name in ('fieldtrip', 'sidequest'):
    recording = ROOT / f'artifacts/website/native/{name}-ios.mp4'
    available[name] = recording.exists()
    if recording.exists():
        shutil.copyfile(recording, media / f'{name}-ios.mp4')
        poster = ROOT / f'artifacts/website/native/{name}-poster.jpg'
        if poster.exists():
            shutil.copyfile(poster, media / poster.name)
(DEMOS / 'native.json').write_text(json.dumps(available) + '\n')
print(f'Prepared {len(catalog)} editable demos from shared sources; native recording: {available}')
