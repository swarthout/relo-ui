#!/usr/bin/env python3
"""Audit portable public parts against the pinned upstream source archive."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import tarfile

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('archive', type=Path)
args = parser.parse_args()
index = json.loads((ROOT / 'registry/index.json').read_text())
commit = index['reference']['shadcnCommit']
records = {}
with tarfile.open(args.archive) as source:
    expected_root = 'ui-' + commit
    for item, metadata in index['items'].items():
        if item in ('theme', 'form'):
            continue
        path = expected_root + '/apps/v4/registry/bases/base/ui/' + item + '.tsx'
        try:
            member = source.getmember(path)
        except KeyError:
            # Typography and date-picker are documentation recipes, not an upstream TSX module.
            if item not in ('typography', 'date-picker'):
                raise
            continue
        assert member.isfile() and member.size < 1024 * 1024
        body = source.extractfile(member).read().decode()
        exported = [part.strip().split(' as ')[-1] for block in re.findall(r'export\s*\{([^}]+)\}', body, re.S) for part in block.split(',')]
        exported = [part for part in exported if re.fullmatch('[A-Z][A-Za-z0-9]*', part)]
        names = set()
        def dependencies(name):
            entry = index['items'][name]
            names.update(entry['exports'])
            for dependency in entry['dependencies']:
                dependencies(dependency)
        dependencies(item)
        parts = {}
        for name in exported:
            portable = 'Rc' + name
            if portable in names:
                parts[name] = {'component': portable}
            elif name.endswith(('Portal', 'Overlay')):
                parts[name] = {'nativeEquivalent': 'Attachment-owned Popup presentation and backdrop'}
            else:
                raise ValueError(f'Missing public part: {item}.{name}')
        records[item] = parts
result = {'shadcnCommit': commit, 'sourceArchiveHash': hashlib.sha256(args.archive.read_bytes()).hexdigest(), 'parts': records}
(ROOT / 'registry/public-parts.json').write_text(json.dumps(result, indent=2, sort_keys=True) + '\n')
print(f'Audited {sum(len(parts) for parts in records.values())} upstream parts in {len(records)} modules')
