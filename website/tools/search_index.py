"""Section-level documentation search with stable API and prop destinations."""
import json
import re
from content import ROOT, STAGED, headings


def plain(value):
    value = re.sub(r'^import .+$', '', value, flags=re.M)
    value = re.sub(r'<[^>]*>', ' ', value)
    value = re.sub(r'\[([^]]+)\]\([^)]+\)', r'\1', value)
    return re.sub(r'\s+', ' ', re.sub(r'[`#*|{}]', ' ', value)).strip()


def build(catalog):
    entries, pages = [], []
    for path in sorted(STAGED.rglob('*.mdx')):
        source = path.read_text()
        frontmatter, body = source.split('---', 2)[1:]
        raw_title = re.search(r'^title: (.+)$', frontmatter, re.M)[1]
        title = json.loads(raw_title) if raw_title.startswith('"') else raw_title
        slug = re.search(r'^slug: (.+)$', frontmatter, re.M)
        relative = path.relative_to(STAGED).with_suffix('').as_posix()
        route = '/docs' + (slug[1] if slug else '/' + relative)
        kind = 'Reference' if relative.startswith('reference/') else 'Learn' if relative.startswith('learn/') or relative == 'first-screen' else 'Guide'
        terms = sorted(set(re.findall(r'`([^`\n]+)`', title + '\n' + body)))
        group = relative.split('/')[1] if '/' in relative else 'Start here'
        group = {'component-definitions': 'attributes', 'document': 'document format',
                 'expressions': 'expressions and events', 'events': 'expressions and events',
                 'primitives': 'native', 'scripts': 'commands'}.get(group, group)
        entry = {'title': title, 'url': route, 'text': plain(body), 'kind': kind, 'section': group, 'terms': terms}
        entries.append(entry)
        if kind == 'Reference' and relative != 'reference/index':
            pages.append({**entry, 'text': plain(body)[:200]})
        # Split before stripping markup so heading targets and API tokens survive.
        sections = re.split(r'^#{2,6} .+$', body, flags=re.M)[1:]
        for (heading, anchor), section in zip(headings(body), sections):
            entries.append({'title': plain(heading), 'url': route+'#'+anchor,
                            'text': plain(section), 'kind': kind, 'section': title,
                            'terms': sorted(set(re.findall(r'`([^`\n]+)`', section)))})
        # Explicit prop/event/slot anchors receive their own lookup entries.
        for anchor, label in re.findall(r'<span id="([^"]+)">`([^`]+)`</span>', body):
            owner = anchor.split('-prop-')[0].split('-event-')[0].split('-slot-')[0]
            entries.append({'title': f'{title} · {label}', 'url': route+'#'+anchor,
                            'text': f'{label} in {title}. See the type/default or payload and slot notes on this page.',
                            'kind': kind, 'section': title, 'terms': [label, owner+'.'+label]})
    for item in catalog:
        entries.append({'title': item['title'], 'url': '/playground?example='+item['id'],
                        'text': item['title']+' — '+item['topic'], 'kind': 'Example', 'section': item['topic'], 'terms': [item['id']]})
    for slug, title in [('fieldtrip','Fieldtrip'), ('sidequest','Sidequest')]:
        entries.append({'title': title, 'url': '/examples/'+slug, 'text': 'Full example app with shared source and native run instructions.', 'kind': 'App', 'section': 'Examples', 'terms': [slug]})
    (ROOT/'website/static/demos/search-index.json').write_text(json.dumps(entries,ensure_ascii=False)+'\n')
    (ROOT/'website/.generated/reference-index.json').write_text(json.dumps(pages,ensure_ascii=False)+'\n')
    return entries
