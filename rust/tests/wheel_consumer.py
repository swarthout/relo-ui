"""Run an installed prebuilt wheel. No source-tree binding or toolchain dependency."""
import json
from pathlib import Path
import relo_core
root=Path(__file__).resolve().parents[2]
assert 'site-packages' in relo_core.__file__,relo_core.__file__
assert relo_core.evaluate('1+2')==3
report=relo_core.validate({'source':"<Map bind-center='[1,2]'/>"})
assert report['valid'] and not report['complete']
assert report['requirements']['components']==['Map']
for case in json.loads((root/'fixtures/runtime-traces.json').read_text()):
    report=relo_core.verify(case)
    assert report['valid'] and report['texts']==case['expectedTexts'],report
print('Installed wheel validation/evaluation/runtime traces passed')
