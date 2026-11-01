"""Validate exported teaching documents with the native shared Rust CLI."""
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
validator = ROOT / 'rust/target/debug/relo'
if not validator.exists():
    raise SystemExit('Build the portable validator first: scripts/rust build')
catalog = json.loads((ROOT / 'examples/docs/catalog.json').read_text())
documents = [
    json.loads((ROOT / f'website/static/demos/{item["id"]}.json').read_text())
    for item in catalog
]
inputs = '\n'.join(
    json.dumps({'source': document['source'], 'data': document['data']})
    for document in documents
) + '\n'
result = subprocess.run(
    [str(validator), 'validate', '--json-lines', '-'],
    input=inputs, text=True, capture_output=True, check=False,
)
reports = [json.loads(line) for line in result.stdout.splitlines()]
if len(reports) != len(catalog):
    raise SystemExit('Validator returned an incomplete report: ' + result.stderr)
for item, report in zip(catalog, reports):
    if not report.get('valid'):
        print(item['id'], json.dumps(report))
passed = sum(bool(report.get('valid')) for report in reports)
print(f'{passed}/{len(catalog)} focused documents pass native Rust portable validation')
raise SystemExit(result.returncode or (passed != len(catalog)))
