#!/usr/bin/env python3
"""Build docs assets from the shared examples and real Components definitions."""
from html import escape
import json
from pathlib import Path
import shutil
import sys
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'components/cli'))
from relo_components.cli import assemble
from content import generate, components
from search_index import build as build_search

generate()

STATIC = ROOT / 'website/static'
DEMOS = STATIC / 'demos'
DEMOS.mkdir(parents=True, exist_ok=True)
runtime = ROOT / 'web/playground/dist'
if not (runtime / 'preview.html').exists():
    raise SystemExit('Build the shared playground first: scripts/web playground')
shutil.copytree(runtime, STATIC / 'demo-runtime', dirs_exist_ok=True)
# Hosts such as GitHub Pages ignore _headers. Apply the same policy in the
# sandbox document so it also covers builds served by those hosts.
headers = (STATIC / '_headers').read_text().splitlines()
policy = next(line.split(': ', 1)[1] for line in headers
              if line.strip().startswith('Content-Security-Policy:'))
policy = policy.replace('connect-src https:', "connect-src 'self' https:")
preview = STATIC / 'demo-runtime/preview.html'
meta = f'<meta http-equiv="Content-Security-Policy" content="{escape(policy, quote=True)}">'
preview.write_text(preview.read_text().replace('<head>', '<head>' + meta, 1))

# Public documentation intentionally excludes the older branded reference apps.
for name in ('airbnb-explore', 'steam-home'):
    for path in (STATIC / 'demo-runtime/examples').glob(f'{name}*'):
        path.unlink()
runtime_index = STATIC / 'demo-runtime/examples/index.json'
runtime_index.write_text(json.dumps([item for item in json.loads(runtime_index.read_text()) if item['id'] not in ('airbnb-explore', 'steam-home')], indent=2) + '\n')
for name in ('airbnb', 'steam'):
    shutil.rmtree(STATIC / 'demo-runtime/images' / name, ignore_errors=True)

catalog = []
def write(name, title, source, data=None, origin=None, topic="More examples", guide=None, reference=None):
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
    catalog.append({'id': name, 'title': title, 'topic': topic, 'guide': guide, 'reference': reference})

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
    write(item['id'], item['title'], document['source'], document['data'], item.get('origin', 'web/tools/export_examples.py'),
          item.get('topic', 'Full apps' if item['id'] in ('components-fieldtrip', 'components-sidequest') else 'More examples'), item.get('guide'), item.get('reference'))

topic_order = ['Getting started', 'Data and state', 'Layout', 'Styling', 'Collections', 'Components', 'Motion', 'Host integration', 'Full apps', 'More examples']
catalog.sort(key=lambda item: (topic_order.index(item['topic']) if item['topic'] in topic_order else len(topic_order)))
(DEMOS / 'index.json').write_text(json.dumps(catalog, indent=2) + '\n')
registry, api = components()
(DEMOS / 'registry.json').write_text(json.dumps({'builtins': registry['builtins'], 'items': list(registry['items'])}, indent=2) + '\n')
(DEMOS / 'component-api.json').write_text(json.dumps(api, indent=2) + '\n')
build_search(catalog)

# Native recordings are generated artifacts; include them when captured locally.
media = STATIC / 'media'
media.mkdir(parents=True, exist_ok=True)
available = {}
for name in ('fieldtrip', 'sidequest'):
    recording = ROOT / f'artifacts/website/native/{name}-ios.mp4'
    poster = ROOT / f'artifacts/website/native/{name}-poster.jpg'
    available[name] = {'video': recording.is_file(), 'poster': recording.is_file() and poster.is_file()}
    if available[name]['video']:
        shutil.copyfile(recording, media / recording.name)
    if available[name]['poster']:
        shutil.copyfile(poster, media / poster.name)
(DEMOS / 'native.json').write_text(json.dumps(available) + '\n')
print(f'Prepared {len(catalog)} editable demos from shared sources; native recording: {available}')
