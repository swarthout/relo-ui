"""Conservative authoring syntax repairs; never infer missing data or behavior."""
import ast
from copy import deepcopy
import io
import json
import math
import os
from pathlib import Path
import re
import threading
import time
import tokenize
import xml.etree.ElementTree as ET

from ..component_source import COPIED_COMPONENTS, ui_tag

_AUDIT_LOCK = threading.Lock()


def record_failure(candidate, diagnostic, local_repairs):
    """Opt-in local evaluation artifact, never a transcript or provider log."""
    configured = os.environ.get("RELO_CHAT_FAILURE_LOG")
    if not configured:
        return
    record = {"at": time.time(), "diagnostic": diagnostic, "local_repairs": local_repairs,
              "candidate": {name: str(candidate.get(name, ""))[:64_000]
                            for name in ("source", "data_json", "steps_json", "mocks_json")}}
    try:
        with _AUDIT_LOCK:
            path = Path(configured)
            path.parent.mkdir(parents=True, exist_ok=True)
            if path.exists() and path.stat().st_size > 2_000_000:
                return
            with path.open("a", encoding="utf-8") as output:
                output.write(json.dumps(record, ensure_ascii=False) + "\n")
    except OSError:
        pass  # Evaluation logging never makes an otherwise valid turn fail.


def strict_json(text):
    def finite_float(value):
        number = float(value)
        if not math.isfinite(number):
            raise ValueError("Nonfinite number")
        return number
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError("Duplicate JSON field")
            result[key] = value
        return result
    return json.loads(text, object_pairs_hook=unique, parse_float=finite_float,
                      parse_constant=lambda _: (_ for _ in ()).throw(ValueError("Nonfinite number")))


def decode_json(text, field):
    try:
        return strict_json(text), []
    except json.JSONDecodeError as original:
        # The literal AST handles single quotes, trailing commas and Python
        # true/false/null spellings without eval or rewriting quoted content.
        # Reject calls, operators, tuples, sets, unpacking and duplicate keys.
        if len(text.encode()) > 128_000:
            raise original
        suffix = _closing_delimiters(text)
        if suffix:
            try:
                return strict_json(text + suffix), [{"field": field, "rule": "json_closing_delimiters"}]
            except json.JSONDecodeError:
                pass
        def value(node, depth=0):
            if depth > 64:
                raise ValueError("Literal nesting is too deep")
            if isinstance(node, ast.Constant) and type(node.value) in (str, int, float, bool, type(None)):
                return node.value
            if isinstance(node, ast.Name) and node.id in ("true", "false", "null", "True", "False", "None"):
                return {"true": True, "false": False, "null": None, "True": True, "False": False, "None": None}[node.id]
            if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub) and isinstance(node.operand, ast.Constant) and type(node.operand.value) in (int, float):
                return -node.operand.value
            if isinstance(node, ast.List):
                return [value(item, depth + 1) for item in node.elts]
            if isinstance(node, ast.Dict):
                result = {}
                for key, item in zip(node.keys, node.values):
                    decoded = value(key, depth + 1)
                    if not isinstance(decoded, str) or decoded in result:
                        raise ValueError("JSON keys must be unique strings")
                    result[decoded] = value(item, depth + 1)
                return result
            raise ValueError("Only JSON-compatible literals can be repaired")
        try:
            previous = None
            literal = text + suffix
            for token in tokenize.generate_tokens(io.StringIO(literal).readline):
                if token.type in (tokenize.NL, tokenize.NEWLINE, tokenize.ENDMARKER):
                    continue
                if token.type == tokenize.COMMENT or (token.type == tokenize.STRING and
                        (previous == tokenize.STRING or not token.string.startswith(("'", '"')))):
                    raise ValueError("Do not infer string concatenation or strip comments")
                previous = token.type
            result = value(ast.parse(literal, mode="eval").body)
            # Enforce finite numbers and round-trip through the actual decoder.
            result = strict_json(json.dumps(result, allow_nan=False))
        except (SyntaxError, ValueError, TypeError, RecursionError, tokenize.TokenError):
            raise original
        rules = [{"field": field, "rule": "json_literal_syntax"}]
        if suffix:
            rules.append({"field": field, "rule": "json_closing_delimiters"})
        return result, rules


def _closing_delimiters(text):
    stack = []
    quote = None
    escaped = False
    for character in text:
        if quote:
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == quote:
                quote = None
        elif character in ("'", '"'):
            quote = character
        elif character in "[{":
            stack.append(character)
        elif character in "]}":
            if not stack or stack.pop() != {"]": "[", "}": "{"}.get(character):
                return ""
    if quote or not stack or len(stack) > 8 or not text.strip() or text.rstrip()[-1] in ",:[{":
        return ""
    return "".join("]" if character == "[" else "}" for character in reversed(stack))


def repair_mocks(mocks):
    result = deepcopy(mocks)
    rules = []
    if not isinstance(mocks, dict):
        return mocks, rules
    for name, mock in mocks.items():
        if isinstance(mock, dict) and mock and "result" not in mock and "error" not in mock:
            result[name] = {"result": mock}
            rules.append({"field": "mocks_json", "rule": "action_mock_result_envelope", "action": name})
    return result, rules


_QUOTED = r"'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\""
_BINDING = re.compile(r"^\{([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\}$")
_BOOL_PROPS = {ui_tag("PhotoOption"): ("selected",), ui_tag("Button"): ("enabled",),
               ui_tag("Checkbox"): ("value", "enabled"), ui_tag("Switch"): ("value", "enabled"),
               ui_tag("TaskList"): ("groupCompleted",)}


def _ternary(expression):
    """One top-level conditional only; strings/nested records are opaque."""
    quote = None
    escaped = False
    depth = 0
    question, colon = None, None
    for index, character in enumerate(expression):
        if quote:
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == quote:
                quote = None
            continue
        if character in ("'", '"'):
            quote = character
        elif character in "([{":
            depth += 1
        elif character in ")]}":
            depth -= 1
        elif character == "?":
            if depth != 0 or question is not None:
                return None
            question = index
        elif depth == 0 and character == ":" and question is not None:
            if colon is not None:
                return None
            colon = index
    if quote or depth != 0 or question is None or colon is None:
        return None
    parts = [expression[:question].strip(), expression[question + 1:colon].strip(), expression[colon + 1:].strip()]
    return parts if all(parts) else None


def repair_data(data, source):
    # A common cart tool result is assigned directly to app, with its explicit
    # receipt/confirmation fields beside app. The shared review expects app.cart.
    # Preserve every existing field/reference and add only that known wrapper;
    # do not infer confirmation, a receipt or any cart contents/prices.
    app = data.get("app") if isinstance(data, dict) else None
    if not isinstance(app, dict) or "cart" in app or app.get("demo") is not True:
        return data, []
    if not isinstance(app.get("items"), list) or not all(name in app for name in ("count", "total", "totalLabel")):
        return data, []
    receipt = app.get("receipt", data.get("receipt", "missing"))
    confirmed = app.get("confirmed", data.get("confirmed"))
    if not (receipt is None or isinstance(receipt, dict)) or not isinstance(confirmed, bool):
        return data, []
    if not any(node.tag == ui_tag("CartReview") and node.get("bind-app") == "data.app" for node in ET.fromstring(source).iter()):
        return data, []
    result = deepcopy(data)
    result["app"].update(cart=deepcopy(app), receipt=deepcopy(receipt), confirmed=confirmed)
    return result, [{"field": "data_json", "rule": "cart_review_app_wrapper"}]


def repair_source(source):
    if not isinstance(source, str) or len(source.encode()) > 48_000:
        raise ValueError("UI source must be a string of at most 48 KiB")
    repairs = []
    counts = {}
    def repaired(rule):
        counts[rule] = counts.get(rule, 0) + 1
    def attribute(match):
        original = match[3]
        escaped = re.sub(r"&(?!amp;|lt;|gt;|quot;|apos;|#[0-9]+;|#x[0-9A-Fa-f]+;)", "&amp;", original).replace("<", "&lt;")
        if escaped != original:
            repaired("xml_attribute_escaping")
        return match[1] + match[2] + escaped + match[2]
    escaped = re.sub(r'''([A-Za-z][\w-]*\s*=\s*)(["'])(.*?)\2''', attribute, source, flags=re.S)
    if re.search(r"<!\s*(DOCTYPE|ENTITY)", escaped, re.I):
        raise ValueError("DTD and entities are forbidden")
    # Structural errors are left to the verifier/model. Work only on parsed
    # attributes, so syntax-like words inside UI copy are never rewritten.
    root = ET.fromstring(escaped)
    if sum(1 for _ in root.iter()) > 400:
        raise ValueError("Use at most 400 authored nodes")
    changed_tree = False
    for node in root.iter():
        if node.tag == "Text" and not list(node) and node.text and node.text.strip() and "text" not in node.attrib and "bind-text" not in node.attrib:
            node.set("text", node.text); node.text = None
            repaired("text_body_attribute"); changed_tree = True
        typed = {"Image": ("source", "label"), ui_tag("PhotoOption"): ("item",),
                 ui_tag("CartReview"): ("app",), ui_tag("TaskList"): ("list",)}.get(node.tag, ())
        for name in typed:
            match = _BINDING.fullmatch(node.get(name, ""))
            if match and "bind-" + name not in node.attrib:
                node.set("bind-" + name, match[1]); del node.attrib[name]
                repaired("explicit_binding_attribute"); changed_tree = True
        for name in _BOOL_PROPS.get(node.tag, ()):
            if node.get(name) in ("true", "false") and "bind-" + name not in node.attrib:
                node.set("bind-" + name, node.get(name)); del node.attrib[name]
                repaired("boolean_component_prop"); changed_tree = True
        for name, expression in list(node.attrib.items()):
            if name != "if" and not name.startswith(("bind-", "on-")):
                continue
            unquoted = re.sub(_QUOTED, "", expression)
            if "'" in unquoted or '"' in unquoted:
                continue  # Incomplete strings require a model repair.
            # Preserve complete string literals, including escaped quotes.
            # These aliases have the same boolean/call intent in the Relo DSL;
            # type checks and every behavior assertion still run afterward.
            def token(match):
                literal = match[0]
                if literal.startswith(("'", '"')):
                    return literal
                repaired("script_boolean_operator"); return {"&&": " and ", "||": " or ", "!": "not "}[literal]
            updated = re.sub(_QUOTED + r"|&&|\|\||!(?!=)", token, expression)
            if name.startswith("on-"):
                def call(match):
                    if match[0].startswith(("'", '"')):
                        return match[0]
                    repaired("call_payload_with"); return match[1] + " with " + match[2]
                updated = re.sub(_QUOTED + r"|(\bcall\s+assistant\.(?:save|cart|checkout|list|followup))\s*(\{)", call, updated)
            if updated != expression:
                node.set(name, updated); changed_tree = True
    def scoped_bindings(node, scope):
        nonlocal changed_tree
        if node.tag == "For" and node.get("each"):
            scope = scope | {node.get("each")}
        for name in {"Text": ("text",), ui_tag("Badge"): ("label",), ui_tag("CardTitle"): ("text",)}.get(node.tag, ()):
            match = _BINDING.fullmatch(node.get(name, ""))
            if match and match[1].split(".")[0] in scope and "bind-" + name not in node.attrib:
                node.set("bind-" + name, match[1]); del node.attrib[name]
                repaired("for_item_display_binding"); changed_tree = True
        for child in node:
            scoped_bindings(child, scope)
    scoped_bindings(root, set())
    # Compile a leaf Text conditional into native conditional nodes. Preserve
    # its existing visibility guard, formatting and both branches; do not
    # rewrite IDs, controls, scripts or nested ternaries.
    for parent in list(root.iter()):
        for child in list(parent):
            if child.tag != "Text" or list(child) or any(name in child.attrib for name in ("id", "state")) or any(name.startswith("on-") for name in child.attrib):
                continue
            parts = _ternary(child.get("bind-text", ""))
            if parts is None:
                continue
            condition, yes, no = parts
            guard = "(" + child.get("if") + ") and " if child.get("if") else ""
            first, second = deepcopy(child), deepcopy(child)
            first.set("if", guard + "(" + condition + ")"); first.set("bind-text", yes)
            second.set("if", guard + "not (" + condition + ")"); second.set("bind-text", no)
            position = list(parent).index(child)
            parent.remove(child); parent.insert(position, first); parent.insert(position + 1, second)
            repaired("text_conditional_branches"); changed_tree = True
    repairs.extend({"field": "source", "rule": rule, "count": count} for rule, count in counts.items())
    if not changed_tree:
        return escaped, repairs
    used = False
    for node in root.iter():
        if node.tag.startswith("{" + COPIED_COMPONENTS + "}"):
            node.tag = "ui:" + node.tag.split("}", 1)[1]
            used = True
    if used:
        root.set("xmlns:ui", COPIED_COMPONENTS)
    return ET.tostring(root, encoding="unicode"), repairs
