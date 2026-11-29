"""Stage public MDX and registry-derived API pages; never edit the staging tree."""
from pathlib import Path
import json
import re
import shutil
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
AUTHORED = ROOT / 'website/docs'
STAGED = ROOT / 'website/.generated/docs'


def slug(value):
    value = re.sub(r'<[^>]+>', '', value)
    return re.sub(r'[^\w\- ]', '', value.lower()).replace(' ', '-')


def headings(text):
    """Heading IDs follow the site's Markdown headings, excluding fenced source."""
    fence = False
    seen = {}
    for line in text.splitlines():
        if line.startswith('```'):
            fence = not fence
        if fence:
            continue
        match = re.match(r'^(#{2,6}) (.+?)(?: \{#([^}]+)\})?$', line)
        if not match:
            continue
        title, explicit = match[2], match[3]
        base = explicit or slug(title)
        number = seen.get(base, 0)
        seen[base] = number + 1
        yield title, (base if explicit or not number else f'{base}-{number}')


def signature(source):
    """Split constant prop defaults without splitting quoted/nested commas."""
    parts, start, quote, escaped, depth = [], 0, None, False, 0
    for i, ch in enumerate(source):
        if quote:
            if escaped:
                escaped = False
            elif ch == '\\':
                escaped = True
            elif ch == quote:
                quote = None
        elif ch in "'\"":
            quote = ch
        elif ch in '[{(':
            depth += 1
        elif ch in ']})':
            depth -= 1
        elif ch == ',' and depth == 0:
            parts.append(source[start:i].strip())
            start = i + 1
    parts.append(source[start:].strip())
    return [tuple(part.split('=', 1)) if '=' in part else (part,) for part in parts if part]


def md_code(value):
    return '`' + str(value).replace('|', '&#124;').replace('`', '&#96;') + '`'


def write(relative, title, body, extra=''):
    path = STAGED / (relative + '.mdx')
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f'---\ntitle: {json.dumps(title)}\n{extra}---\n\n{body}\n')


# Summaries and working snippets complement, rather than infer, the native contract.
NATIVE = {
    'View': ('A single box with at most one rendered child.', '<View class="w-12 h-12 bg-accent" />', 'Use Row/Column for several children.'),
    'Row': ('A horizontal container.', '<Row class="gap-2"><Text text="One" /><Text text="Two" /></Row>', 'Use flex-wrap for wrapping; layout utilities require finite constraints where applicable.'),
    'Column': ('A vertical container.', '<Column class="gap-2"><Text text="One" /><Text text="Two" /></Column>', 'Children flow vertically unless a flow utility overrides it.'),
    'Overlay': ('Layer multiple children in the same allocation.', '<Overlay class="w-24 h-24"><View class="fill bg-card" /><Text text="Overlay" /></Overlay>', 'Provide a finite allocation; later children paint above earlier children.'),
    'Scroll': ('A bounded viewport containing one scrollable subtree.', '<Scroll class="h-40"><Column><Text text="Scrollable content" /></Column></Scroll>', 'axis defaults to vertical; horizontal is also supported. Paging requires horizontal axis. pageExtent accepts content/viewport; follow accepts none/end and end requires vertical scrolling. page requires paging. scrollTo addresses a documented local scroll command.'),
    'List': ('A windowed collection with stable item keys.', '<List bind-items="[{id:\'a\',title:\'One\'}]" class="h-40">\n  <Item name="item" key="item.id"><Text bind-text="item.title" /></Item>\n  <Empty><Text text="No rows" /></Empty>\n</List>', 'Exactly one Item followed by at most one Empty. Each has one rendered root. Keys are unique strings/numbers. Give List a finite viewport.'),
    'Text': ('A native label displaying a string.', '<Text text="Hello" class="font-body" />', 'live accepts off/polite/assertive. Text is a leaf. Bind a string; there is no implicit numeric-to-string conversion.'),
    'RichText': ('A text block with explicitly styled runs and links.', '<RichText bind-runs="[{text:\'Hello \'},{text:\'world\',bold:true}]" />', 'At most 512 runs. Each requires text and permits bold/italic/code booleans and url. Arbitrary HTML is unsupported. Links emit link rather than bypassing host navigation.'),
    'Image': ('An image from a host-supported source.', '<Image source="images/documentation/fieldtrip-coast.jpg" label="A coastal town" class="w-48 h-32" />', 'Set a useful label or explicit decorative semantics. placeholder accepts default/none. Asset base URLs and loading are host-owned; local bundled paths must exist.'),
    'Icon': ('Portable named or authored vector geometry.', '<Icon name="check" label="Complete" class="w-6 h-6" />', 'Geometry uses viewBox and a list of SVG path strings; named geometry must be installed. Decorative icons should not duplicate a surrounding control label.'),
    'Divider': ('A visual separator.', '<Divider orientation="horizontal" />', 'orientation is horizontal/vertical. Decorative separators should not add redundant accessibility content.'),
    'Button': ('A native action control.', '<Button title="Continue" on-press="emit continued" />', 'title is required. enabled defaults to true. Button is a leaf; use Pressable for custom composed content.'),
    'Pressable': ('A labeled press target around one visual child.', '<Pressable label="Save" on-press="emit saved"><Text text="Save" /></Pressable>', 'Requires one child. role accepts button/link/tab/menuitem/radio. Keep the accessible target large enough even if a decorative child scales.'),
    'TextField': ('A controlled single-line editor.', '<Column state="{name:\'\'}"><TextField label="Name" model="name" /></Column>', 'value defaults to an empty string. presentation accepts labeled/editor. keyboard and contentType use the supported input conventions. Explicit labels remain necessary even with a placeholder. focus/blur are local commands.'),
    'TextArea': ('A controlled multiline editor.', '<Column state="{draft:\'\'}"><TextArea label="Draft" model="draft" /></Column>', 'value defaults to an empty string. focus/blur are local commands. Input traits and validation use the same conventions as TextField.'),
    'Toggle': ('A controlled boolean input.', '<Column state="{enabled:false}"><Toggle label="Updates" model="enabled" /></Column>', 'value defaults to false. Change payload contains value; programmatic patches do not emit user changes.'),
    'Checkable': ('A controlled checkbox/radio/switch/toggle primitive.', '<Column state="{checked:false}"><Checkable label="Accept" model="checked" role="checkbox" /></Column>', 'role accepts checkbox/radio/switch/toggle. value accepts boolean or null for mixed state; not every role presents mixed state identically.'),
    'SelectionGroup': ('Coordinate selection and keyboard focus among child items.', '<Column state="{choice:\'a\'}"><SelectionGroup model="choice" mode="single" label="Choice"><Pressable label="A" itemValue="a"><Text text="A" /></Pressable></SelectionGroup></Column>', 'mode accepts single/multiple/focus; orientation horizontal/vertical/grid; activation automatic/manual. Grid columns: 1–32. Child itemValue identifies selection.'),
    'Range': ('A controlled one- or two-thumb numeric range.', '<Column state="{amount:25}"><Range label="Amount" model="amount" min="0" max="100" step="1" /></Column>', 'min/max default 0/100, bounded to ±1,000,000 and min < max. step defaults 1, must be positive and no larger than span. value is one number or ordered pair in bounds.'),
    'Meter': ('A determinate or indeterminate numeric indicator.', '<Meter label="Upload" value="25" min="0" max="100" />', 'min/max default 0/100; min < max and absolute bounds at most 1,000,000. value is in bounds or null/omitted for indeterminate display.'),
    'Progress': ('An indeterminate activity indicator.', '<Progress label="Loading" />', 'Use Meter for a numeric value. Preserve an accessible static loading description when motion is disabled.'),
    'Popup': ('An attachment-owned controlled presentation surface.', '<Column state="{open:false}"><Button title="Open" on-press="set open to true" /><Popup model="open" mode="modal" label="Details"><Text text="Details" /></Popup></Column>', 'mode accepts modal/anchored/edge/notification; side top/bottom/left/right. Anchored mode requires a local anchor ref. Edge top/bottom can use 1–8 increasing detents in 0.1–1 with an in-range detent index. Dismissal updates logical state immediately.'),
    'Grid': ('A finite-column grid container.', '<Grid columns="2" gap="8"><Text text="One" /><Text text="Two" /></Grid>', 'columns defaults 1, accepts 1–32. gap defaults 0, accepts 0–4096 logical units; the gap prop is not a four-unit utility suffix.'),
    'Gesture': ('A host gesture-intent wrapper.', '<Gesture kind="longPress" duration="0.5" on-gesture="emit held"><Text text="Hold here" /></Gesture>', 'kind accepts longPress/drag; duration is 0–2 seconds, default 0.5. Keep an accessible alternative for essential gesture actions.'),
    'Split': ('A controlled split allocation.', '<Column state="{position:50}"><Split label="Panels" model="position"><Text text="First" /><Text text="Second" /></Split></Column>', 'Requires two children. orientation is horizontal/vertical. min/max default 10/90 percent, 0 ≤ min < max ≤ 100; value stays in bounds.'),
    'Scrollbar': ('A controlled scroll position and thumb.', '<Column state="{position:0}"><Scrollbar label="Scroll position" model="position" thumbFraction="0.25" /></Column>', 'value is 0–1; thumbFraction is >0 and ≤1. axis accepts vertical/horizontal. Wire the change intent to the actual scroll owner.'),
    'Theme': ('Scoped design tokens and motion policy.', '<Theme bind-tokens="{}" motion="reduced"><Text text="Scoped content" /></Theme>', 'tokens is required; families are colors/radii/fonts/recipes. motion accepts system/reduced/off and cannot increase motion beyond host preference.'),
    'Direction': ('Scoped logical layout direction.', '<Direction value="rtl"><Text text="Logical direction" /></Direction>', 'value is required and accepts ltr/rtl. Logical edges/inline translation follow it; physical edges/X translation stay physical.'),
}


def components():
    registry = json.loads((ROOT / 'components/registry/index.json').read_text())
    result = []
    for family, item in registry['items'].items():
        exports = []
        for relative in item['files']:
            if not relative.endswith('.xml'):
                continue
            element = ET.parse(ROOT / 'components' / relative).getroot()
            if element.get('name') not in item['exports']:
                continue
            handlers = ' '.join(value for node in element.iter() for key, value in node.attrib.items() if key.startswith('on-'))
            exports.append({'name': element.get('name'), 'props': element.get('props', ''),
                            'events': sorted(set(re.findall(r'\bemit\s+([A-Za-z_][A-Za-z_0-9]*)\b', handlers))),
                            'slots': sorted(set(node.get('name', 'default') for node in element.iter('Slot'))),
                            'source': 'components/' + relative})
        result.append({'family': family, 'dependencies': item['dependencies'], 'exports': exports})
    return registry, result


def generate():
    shutil.rmtree(STAGED, ignore_errors=True)
    shutil.copytree(AUTHORED, STAGED)
    catalog = json.loads((ROOT / 'examples/docs/catalog.json').read_text())
    examples = {item['id']: item for item in catalog}
    for path in STAGED.rglob('*.mdx'):
        def source(match):
            name = match[1]
            if name not in examples:
                raise ValueError(f'{path}: unknown example {name}')
            xml = (ROOT / f'examples/docs/{name}.xml').read_text().strip()
            return '```xml\n' + xml + '\n```'
        path.write_text(re.sub(r'\{/\* example-source:([a-z0-9-]+) \*/\}', source, path.read_text()))
    registry, api = components()
    contracts = json.loads((ROOT / 'fixtures/builtin-contracts.json').read_text())
    if set(contracts) != set(registry['builtins']) or set(contracts) != set(NATIVE):
        raise ValueError('Native reference inventory differs from the registry/contracts')
    for name, contract in contracts.items():
        summary, example, notes = NATIVE[name]
        body = summary + '\n\n## Props\n\n| Prop | Type | Required |\n| --- | --- | --- |\n'
        for prop, kind in contract['props'].items():
            body += f'| <span id="prop-{prop.lower()}">{md_code(prop)}</span> | {md_code(kind)} | {"Yes" if prop in contract["required"] else "No"} |\n'
        body += '\nTypes describe evaluated values. Literal native attributes use the declared decoder; use `bind-*` for expressions. `any` still has the semantic constraints listed below. Common document attributes (`class`, `state`, `show`, etc.) are separate from props.\n'
        body += '\n## Example\n\n```xml\n' + example + '\n```\n\n## Defaults, values, and validation\n\n' + notes
        body += '\n\nUnknown props, wrong types, missing required props, and unsupported child structure fail validation. Use [attributes](/docs/reference/attributes/bind) for evaluated input and [diagnostics](/docs/reference/diagnostics) for recovery.\n'
        body += '\n## Events\n\n' + (', '.join(md_code('on-' + event) for event in contract['events']) or 'No component events.')
        if 'change' in contract['events']:
            body += '\n\n`change` carries `{value: ...}` with the controlled value. See this primitive’s value rules; `model` assigns this field before the explicit handler.'
        if name == 'TextField':
            body += '\n\n`submit` carries `{value: text}`.'
        if name == 'Image':
            body += '\n\n`load` carries `{success: boolean}`.'
        if name == 'RichText':
            body += '\n\n`link` carries `{url: string}` for the host to handle.'
        if name == 'Scroll':
            body += '\n\n`scroll` carries `{offset, content, viewport, atEnd}` in logical units. `pageChange` carries zero-based `{index, count}`.'
        if name == 'Gesture':
            body += '\n\n`gesture` carries `{phase, x, y}`; x/y are gesture displacement in logical units.'
        body += '\n\n## Local commands\n\n' + (', '.join(md_code(command) for command in contract['commands']) or 'No local commands.')
        if name == 'Scroll':
            body += '\n\nUse `call refs.feed.scrollTo with {edge: \'end\'}` or `{x: 0, y: 120}`. Coordinates are finite, nonnegative, at most 1,000,000 logical units. The edge accepts start/end; unknown fields are errors. The actual scroll range clamps the target.'
        if name in ('TextField', 'TextArea'):
            body += '\n\nKeyboard values: default/email/number/decimal/phone. Content types: none/name/email/username/password/newPassword/oneTimeCode. Password content types require secure editing; use TextField for secure single-line entry.'
        body += '\n\n## Related\n\n[Native primitive index](/docs/reference/primitives) · [Events](/docs/reference/events) · [Host APIs](/docs/reference/host)'
        write('reference/native/' + name.lower(), name, body)
    demos_by_family = {}
    for item in catalog:
        prefix = '/docs/reference/components/'
        if item['reference'].startswith(prefix):
            demos_by_family.setdefault(item['reference'][len(prefix):], item)
    for family in api:
        name = family['family']
        exports = family['exports']
        primary = exports[0]
        title = 'ui:' + primary['name'] if len(exports) == 1 else name.replace('-', ' ').title()
        body = 'Shared, editable XML components from the '+md_code(name)+' family.\n\n'
        body += '## Usage\n\nDeclare the catalog namespace in your screen and run `relo-components build` to bundle its dependencies before delivery. Install Components host support before session creation. Use `ui:Theme` or your compatible theme.\n\n'
        if name in demos_by_family:
            demo = demos_by_family[name]
            body = "import ReloDemo from '@site/src/components/ReloDemo';\n\n" + body
            body += '```xml\n' + (ROOT / f'examples/docs/{demo["id"]}.xml').read_text().strip() + '\n```\n\n'
            body += '<ReloDemo example="'+demo['id']+'" title="'+demo['title']+'" height={300} />\n\n'
        else:
            required = ' '.join('bind-'+p[0].strip()+'="data.'+p[0].strip()+'"' for p in signature(primary['props']) if len(p) == 1)
            body += '```xml\n<ui:Theme xmlns:ui="urn:relo:registry:relo">\n  <ui:'+primary['name']+(' '+required if required else '')+' />\n</ui:Theme>\n```\n\n'
            if required:
                body += 'Supply the required data fields with the shape expected by the component. This invocation shows the input boundary; see the editable definition for composition and service requirements.\n\n'
        body += 'Dependencies: '+(', '.join('['+dep+'](/docs/reference/components/'+dep+')' for dep in family['dependencies']) or 'none')+'.\n\n'
        body += '## Exports\n\n' + ' · '.join('[ui:'+ex['name']+'](#'+ex['name'].lower()+')' for ex in exports) + '\n\n'
        for export in exports:
            anchor = export['name'].lower()
            body += '## ui:'+export['name']+' {#'+anchor+'}\n\n'
            body += '| Prop | Default | Required |\n| --- | --- | --- |\n'
            params = signature(export['props'])
            for param in params:
                prop = param[0].strip()
                body += '| <span id="'+anchor+'-prop-'+prop.lower()+'">'+md_code(prop)+'</span> | '+(md_code(param[1].strip()) if len(param) == 2 else '—')+' | '+('No' if len(param) == 2 else 'Yes')+' |\n'
            if not params:
                body += '| — | No declared user props | — |\n'
            body += '\nTemplate signatures declare names and defaults, not static types. Values must satisfy the underlying primitive or service. Defaults preserve the exact source expression; the definition below shows how inputs are used. Use literal strings or `bind-*` for evaluated values. Unknown inputs and missing required props fail validation.\n\n'
            definition = (ROOT / export['source']).read_text().strip()
            choices = {}
            for mapping, prop in re.findall(r'\{([^{}]+)\}\[props\.([A-Za-z_][A-Za-z_0-9]*)\]', definition):
                keys = re.findall(r'(?:^|,)\s*([A-Za-z_][A-Za-z_0-9]*)\s*:', mapping)
                if keys:
                    choices.setdefault(prop, set()).update(keys)
            for prop, values in sorted(choices.items()):
                body += 'Mapped '+md_code(prop)+' choices: '+', '.join(md_code(value) for value in sorted(values))+'.\n\n'
            body += '### Events {#'+anchor+'-events}\n\n'
            for event in export['events']:
                body += '- <span id="'+anchor+'-event-'+event.lower()+'">'+md_code('on-'+event)+'</span> — explicitly emitted output; inspect the definition for payload shape.\n'
            if not export['events']:
                body += 'No directly emitted output events.\n'
            body += '\n### Slots {#'+anchor+'-slots}\n\n'
            for slot in export['slots']:
                body += '- <span id="'+anchor+'-slot-'+slot.lower()+'">'+md_code(slot)+'</span> — '+('caller children' if slot == 'default' else 'use '+md_code('Fill slot="'+slot+'"'))+'.\n'
            if not export['slots']:
                body += 'No content outlets.\n'
            definition = (ROOT / export['source']).read_text().strip()
            body += '\n<details>\n<summary>Definition and forwarded payloads</summary>\n\n```xml\n' + definition + '\n```\n\n</details>\n\n'
            body += '[Read '+export['name']+' source](https://github.com/swarthout/relo-ui/blob/main/'+export['source']+').\n\n'
        body += '## Composition and accessibility\n\nUse explicit value/change ownership; events do not bubble automatically. A component forwards only outputs declared by its own emits. Slots retain caller scope. Supply meaningful labels for interactive controls, preserve focus and touch targets, and test reduced motion on each platform.\n\n[Component customization](/docs/components/customization) · [Definitions and slots](/docs/reference/component-definitions) · [Components index](/docs/components/reference)'
        write('reference/components/'+name, title, body)
    # Every old route remains authored; retain old section destinations as meaningful links.
    for old in json.loads((ROOT / 'website/tools/legacy-routes.json').read_text()):
        path = STAGED / (old['id'] + '.mdx')
        if not path.exists():
            raise ValueError('Missing legacy page: ' + old['id'])
        text = path.read_text()
        ids = {id for _, id in headings(text)} | set(re.findall(r'id="([^"]+)"', text))
        missing = [(title, id) for title, id in headings('\n'.join('## '+h for h in old['headings'])) if id not in ids]
        if missing:
            aliases = '\n'.join('<span id="'+id+'" />' for _, id in missing)
            # Invisible aliases retain inbound bookmarks without adding migration UI.
            first_heading = re.search(r'^## ', text, re.M)
            at = first_heading.start() if first_heading else len(text)
            text = text[:at] + aliases + '\n\n' + text[at:]
        path.write_text(text)
    (ROOT / 'website/.generated/component-api.json').write_text(json.dumps(api, indent=2)+'\n')
    print(f'Staged {len(list(STAGED.rglob("*.mdx")))} documentation pages, including {len(api)} component families and {len(contracts)} native primitives')


if __name__ == '__main__':
    generate()
    from search_index import build
    demo_index = ROOT / 'website/static/demos/index.json'
    demo_index.parent.mkdir(parents=True, exist_ok=True)
    build(json.loads(demo_index.read_text()) if demo_index.exists() else json.loads((ROOT / 'examples/docs/catalog.json').read_text()))
