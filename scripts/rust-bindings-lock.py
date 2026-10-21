#!/usr/bin/env python3
"""Serialize generated bindings and their checksum patch across platform builds."""
import fcntl
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
lock = root / "artifacts/rust/bindings/generation.lock"
lock.parent.mkdir(parents=True, exist_ok=True)
with lock.open("a") as handle:
    fcntl.flock(handle, fcntl.LOCK_EX)
    environment = dict(os.environ, RELO_BINDINGS_LOCK_HELD="1")
    result = subprocess.run([str(root / "scripts/rust"), "bindings"], env=environment)
    sys.exit(result.returncode)
