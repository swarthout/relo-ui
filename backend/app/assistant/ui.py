"""Assemble trusted components around an AI-authored mobile subtree."""
from functools import lru_cache
import json
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from ..component_source import COPIED_COMPONENTS, Resolver, ui_tag
from ..documents import UI_ROOT
from .config import validator_path, validator_engine
from .domain import CATALOG
from .repairs import repair_source, repair_data

ALLOWED_COMPONENTS = {
    "Card", "CardHeader", "CardTitle", "CardDescription",
    "Button", "Input", "Checkbox", "Badge", "Separator", "Switch",
    "PhotoOption", "ResponseHeader",
    "CartReview", "TaskList", "TaskRow",
}
ALLOWED_PRIMITIVES = {
    "Column", "Row", "Grid", "View", "Overlay", "Text", "RichText", "Image", "Icon",
    "Pressable", "Checkable", "TextField", "TextArea", "Toggle", "Progress", "Divider",
    "Range", "Meter", "For", "Map",
}


def trusted_image(url):
    # Include old local assets so persisted pre-image cards remain usable.
    return isinstance(url, str) and (url.startswith("http://127.0.0.1:8080/images/") or
                                    url in {item["image"] for item in CATALOG["products"] + CATALOG["places"]})


def normalize_source(source):
    return repair_source(source)[0]


@lru_cache(maxsize=1)
def resolver():
    result = Resolver(UI_ROOT, native=ALLOWED_PRIMITIVES)
    result.local(COPIED_COMPONENTS)
    return result


def definitions():
    return {name: element for name, (_, element) in resolver().local(COPIED_COMPONENTS).items()}


def signatures():
    return "\n".join(f"ui:{name}({definitions()[name].get('props', '')})" +
                     "".join(f"; {prop}=" + "|".join(sorted(choices)) for prop, choices in enum_choices().get(name, {}).items())
                     for name in sorted(ALLOWED_COMPONENTS) if name in definitions())


@lru_cache(maxsize=1)
def enum_choices():
    # Preset names come from the actual shared templates' lookup tables,
    # rather than duplicating a second component contract in the backend.
    result = {}
    for name in ALLOWED_COMPONENTS:
        if name not in definitions():
            continue
        for node in definitions()[name].iter():
            expression = node.get("bind-class", "")
            for body, prop in re.findall(r"\{([^{}]+)\}\s*\[props\.(\w+)\]", expression):
                choices = re.findall(r"(?:^|,)\s*([A-Za-z_]\w*)\s*:", body)
                if choices:
                    result.setdefault(name, {})[prop] = frozenset(choices)
    return result


def assemble(source, data):
    if not isinstance(source, str) or len(source.encode()) > 48_000:
        raise ValueError("UI source must be a string of at most 48 KiB")
    if not isinstance(data, dict) or len(json.dumps(data, allow_nan=False).encode()) > 64_000:
        raise ValueError("UI data must be a bounded JSON record")
    if re.search(r"<!\s*(DOCTYPE|ENTITY)", source, re.I):
        raise ValueError("DTD and entities are forbidden")
    source = normalize_source(source)
    data = repair_data(data, source)[0]
    if len(json.dumps(data, allow_nan=False).encode()) > 64_000:
        raise ValueError("UI data must be a bounded JSON record")
    root = ET.fromstring(source)
    nodes = list(root.iter())
    if len(nodes) > 400:
        raise ValueError("Use at most 400 authored nodes")
    allowed = {ui_tag(name): name for name in ALLOWED_COMPONENTS}
    for node in nodes:
        if node.tag not in allowed and node.tag not in ALLOWED_PRIMITIVES:
            raise ValueError(f"Unsupported generated tag: {node.tag}. Supply one content-sized subtree; ui:Theme is supplied by the host.")
        name = allowed.get(node.tag)
        for prop, choices in enum_choices().get(name, {}).items():
            if prop in node.attrib and node.get(prop) not in choices:
                raise ValueError(f"ui:{name}.{prop} must be one of {', '.join(sorted(choices))}. Use a valid literal preset or bind-{prop} with a supported expression; ternaries and '{{...}}' literal interpolation are unsupported.")
        if node.tag in {"Column", "Row", "Grid"} and "fill" in node.get("class", "").split():
            raise ValueError("Cards are content-sized: do not use fill or an internal vertical Scroll/List")
        if node.tag == "Image" and node.get("source") and not trusted_image(node.get("source")):
            if "{" in node.get("source"):
                raise ValueError("Image source='{...}' is a literal, not a binding. Use bind-source='item.image' and bind-label='item.imageLabel'.")
            raise ValueError("Use image URLs from the supplied catalog")
    wrapper = ET.Element(ui_tag("Theme"))
    wrapper.append(root)
    document, _ = resolver().assemble(wrapper)
    return {"source": document, "data": data}



def verify(source, data, steps=None, mocks=None):
    started = time.perf_counter()
    assembled = started
    try:
        document = assemble(source, data)
        assembled = time.perf_counter()
        request = {"document": document, "steps": steps or [], "mocks": mocks or {}}
        engine = validator_engine()
        if engine == "rust-python":
            try:
                import relo_core
            except ImportError:
                return {"valid": False, "error": {"code": "validatorUnavailable", "message": "Install the prebuilt relo-core wheel"}}
            result = relo_core.verify(request)
        elif engine in {"rust-cli", "swift"}:
            binary = validator_path()
            if not binary.is_file():
                return {"valid": False, "error": {"code": "validatorUnavailable", "message": "Install the prebuilt Relo CLI (or select a configured Swift verifier)"}}
            command = [str(binary)] + (["verify"] if engine == "rust-cli" else [])
            completed = subprocess.run(command, input=json.dumps(request, allow_nan=False), text=True,
                                       capture_output=True, timeout=8, check=False)
            if completed.returncode not in ({0, 1} if engine == "rust-cli" else {0}):
                raise subprocess.SubprocessError("Verifier failed operationally")
            result = json.loads(completed.stdout)
        else:
            raise ValueError("Unsupported RELO_CHAT_ENGINE")
        if result.get("valid") and any(not trusted_image(url) for url in result.get("images", [])):
            raise ValueError("Use image URLs from the supplied catalog")
        result["timings"] = {**result.get("timings", {}), "assemble_ms": round((assembled - started) * 1000, 3),
                             "subprocess_ms": round((time.perf_counter() - assembled) * 1000, 3),
                             "total_ms": round((time.perf_counter() - started) * 1000, 3)}
        return result
    except (ValueError, ET.ParseError, subprocess.SubprocessError) as error:
        return {"valid": False, "error": {"code": "invalidUI", "message": str(error)[:600]},
                "timings": {"total_ms": round((time.perf_counter() - started) * 1000, 3)}}
