"""Portable Relo validation and mocked behavior; wheel users do not need Rust."""
import json
from . import _native

__version__ = "0.1.0"

def _json(value):
    return value if isinstance(value,str) else json.dumps(value,allow_nan=False,ensure_ascii=False)

def validate(document):
    """Validate portable rules; inspect scope/deferred before interpreting valid."""
    return json.loads(_native.validate_portable_evaluated(_json(document)))

def verify(request):
    """Execute a bounded {document, mocks, steps} request with no live services."""
    return json.loads(_native.verify_document(_json(request)))

def evaluate(source,values=None):
    """Evaluate a pure expression using finite binary64 and scalar-key semantics."""
    return json.loads(_native.evaluate_expression(source,_json(values or {})))
