#!/usr/bin/env python3
"""Python-owned template assembly. No SDK or XML import language."""
from __future__ import annotations

import argparse
from copy import deepcopy
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET

BUILTINS = {
    "UI", "Component", "For", "Slot", "Fill", "Item", "Empty",
    "View", "Row", "Column", "Overlay", "Scroll", "Text", "Image", "Divider",
    "Progress", "Button", "TextField", "TextArea", "Toggle", "List",
}
STRUCTURAL = {"UI", "Component", "For", "Slot", "Fill", "Item", "Empty"}
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z")


def bundle(
    entry: Path, component_files: list[Path] | tuple[Path, ...], source_root: Path
) -> tuple[str, dict[str, str]]:
    """Assemble files selected by Python, deduplicating repeated file paths.

    No dependency discovery or XML include syntax. The SDK still validates
    component references and rejects recursive component instantiation.
    """
    source_root = source_root.resolve()
    definitions: dict[str, ET.Element] = {}
    origins: dict[str, str] = {}
    visited: set[Path] = set()

    def read(path: Path) -> tuple[Path, ET.Element]:
        path = path.resolve()
        if not path.is_relative_to(source_root) or path.suffix != ".xml":
            raise ValueError(f"Template must be an XML file inside {source_root}: {path}")
        text = path.read_text(encoding="utf-8")
        if re.search(r"<!\s*(DOCTYPE|ENTITY)\b", text, re.I):
            raise ValueError(f"DTD/entity declarations are forbidden: {path}")
        element = ET.fromstring(text)
        if any(node.tag == "Import" for node in element.iter()):
            raise ValueError(f"XML imports are unsupported; compose files in Python: {path}")
        # This helper takes one definition or rendered root per selected file.
        # Mixed documents are assembled below, not used as partials.
        if element.tag == "UI":
            if element.attrib or (element.text or "").strip():
                raise ValueError(f"Expected a plain UI wrapper: {path}")
            if len(element) != 1 or (element[0].tail or "").strip():
                raise ValueError(f"Expected one element inside UI in a source file: {path}")
            if element[0].tag in STRUCTURAL:
                raise ValueError(f"UI must contain a rendered root in a source file: {path}")
            element = element[0]
        if any(node.tag == "UI" for node in element.iter()):
            raise ValueError(f"Nested UI wrappers are forbidden: {path}")
        return path, deepcopy(element)

    for component_file in component_files:
        path = component_file.resolve()
        if path in visited:
            continue
        path, definition = read(path)
        if definition.tag != "Component":
            raise ValueError(f"Partial must contain one Component: {path}")
        name = definition.get("name", "")
        if not NAME.fullmatch(name) or name in BUILTINS:
            raise ValueError(f"Invalid component name: {path}")
        if len(definition) != 1 or definition[0].tag in STRUCTURAL:
            raise ValueError(f"Component must have one rendered root: {path}")
        if name in definitions:
            raise ValueError(f"Duplicate component {name}: {origins[name]} and {path}")
        if any(node.tag == "Component" for child in definition for node in child.iter()):
            raise ValueError(f"Nested component definitions are forbidden: {path}")
        definitions[name] = definition
        origins[name] = path.relative_to(source_root).as_posix()
        visited.add(path)

    _, rendered = read(entry)
    if rendered.tag in STRUCTURAL or any(node.tag == "Component" for node in rendered.iter()):
        raise ValueError(f"Screen must contain one rendered root: {entry}")
    output = rendered
    if definitions:
        output = ET.Element("UI")
        for definition in definitions.values():
            definition.tail = None
            output.append(definition)
        rendered.tail = None
        output.append(rendered)
    # This example reformats XML; comments/file offsets are not source maps.
    return ET.tostring(output, encoding="unicode", short_empty_elements=True), origins



def read_data(path: Path) -> dict:
    def record(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"Duplicate JSON key: {key}")
            result[key] = value
        return result

    def invalid_number(value):
        raise ValueError(f"Nonfinite JSON number: {value}")

    value = json.loads(path.read_text(), object_pairs_hook=record, parse_constant=invalid_number)
    if not isinstance(value, dict):
        raise ValueError("Document data must be a record")
    return value


def main() -> None:
    from screens import SCREENS

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("screen", choices=SCREENS)
    parser.add_argument("--data", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    entry, components = SCREENS[args.screen]
    source, origins = bundle(entry, components, Path(__file__).parent)
    document = {"source": source, "data": read_data(args.data)}
    encoded = json.dumps(document, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(encoded + "\n", encoding="utf-8")
    args.out.with_suffix(".origins.json").write_text(json.dumps(origins, indent=2) + "\n")
    print(f"Wrote {args.out}: {len(origins)} definitions, {len(encoded.encode('utf-8'))} bytes")


if __name__ == "__main__":
    main()
