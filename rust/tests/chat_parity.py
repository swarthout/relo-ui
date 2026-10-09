"""Run existing backend fixtures through both real headless engines, no live actions."""
import json
import os
from pathlib import Path
import subprocess
import sys
from types import SimpleNamespace
from unittest.mock import patch

root = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(root / "backend"))
from app.assistant import fixtures, ui


def create_list(owner,chat,title,names):
    return {"listId":"fixture-list","title":title,"items":[{"id":f"item-{i}","text":name,"checked":False} for i,name in enumerate(names)],"summary":f"0 of {len(names)} completed"}

service=SimpleNamespace(domain=SimpleNamespace(create_list=create_list))
requests=[]
def capture(source,data,steps=None,mocks=None):
    requests.append({"document":ui.assemble(source,data),"steps":steps or [],"mocks":mocks or {}})
    return {"valid":True}

with patch.object(ui,"verify",capture):
    for case in ["shopping","todo","shopping-list","restaurants","travel"]:
        fixtures.fixture(service,"test","fixture-chat",case)
requests += [
    {"document":{"source":"<Column state='{value:0}'><Button title='Run' on-press='set value to 1; emit saved with value'/><Text if='value == 1' text='Done'/></Column>"},"steps":[{"label":"Run","assertText":"Done"}]},
    {"document":{"source":"<Button title='Run' on-press='call assistant.save'/>","data":{}},"steps":[{"label":"Run","assertAction":"assistant.save"},{"label":"Run","event":"unsupported"}]},
    {"document":{"source":"<Column><Button title='Run' on-press='call assistant.save'/><Button title='No-op' on-press='return'/></Column>"},"steps":[{"label":"Run","assertAction":"assistant.save"},{"label":"No-op","assertAction":"assistant.save"}]},
]
keys=["valid","nodeCount","texts","controls","images","calls","outputs"]
for index,request in enumerate(requests):
    raw=json.dumps(request,allow_nan=False)
    rust=subprocess.run([str(root/"rust/target/debug/relo"),"verify"],input=raw,text=True,capture_output=True,timeout=8)
    swift=subprocess.run([os.environ.get("RELO_SWIFT_VERIFIER",str(root/"artifacts/rust/legacy/relo-chat-validate") if (root/"artifacts/rust/legacy/relo-chat-validate").is_file() else str(root/"artifacts/chat/relo-chat-validate"))],input=raw,text=True,capture_output=True,timeout=8,check=True)
    a,b=json.loads(rust.stdout),json.loads(swift.stdout)
    assert a["valid"]==b["valid"],(index,a,b)
    if a["valid"]:
        assert {k:a[k] for k in keys}=={k:b[k] for k in keys},(index,a,b)
    else:
        assert a["error"]["code"]==b["error"]["code"],(index,a,b)
print(f"Rust/Swift headless trace parity: {len(requests)} cases passed")
