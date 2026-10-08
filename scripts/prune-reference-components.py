#!/usr/bin/env python3
"""Prune copied reference components while retaining other examples' exports."""
import argparse
import json
import os
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'components/cli'))
from relo_components.cli import main

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--dry-run', action='store_true')
options = parser.parse_args()
os.chdir(root)
ui = Path('backend/app/ui')
args = ['prune', '--path', str(ui / 'components/relo-components')]
for group in ('airbnb', 'steam', 'reference'):
    args.extend(['--include', str(ui / 'components' / group)])
keep = set()
for screen in json.loads((ui / 'catalog.json').read_text()):
    if screen['id'].startswith(('airbnb-', 'steam-')):
        args.extend(['--entry', str(ui / 'screens' / screen['id'] / 'screen.xml')])
    else:
        for component in screen.get('components', []):
            if component.startswith('relo-components/'):
                keep.add(ET.parse(ui / 'components' / (component + '.xml')).getroot().get('name'))
for name in sorted(keep):
    args.extend(['--keep', name])
if options.dry_run:
    args.append('--dry-run')
main(args)
