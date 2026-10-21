"""Copy editable definitions and assemble self-contained Relo documents.

No source file, registry entry, or SVG is executed. Client SDK validation remains
responsible for expression evaluation, runtime actions, and dynamic values.
"""
from __future__ import annotations

import argparse
import difflib
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import xml.etree.ElementTree as ET

CONFIG = "relo-components.json"
LOCK = "relo-components.lock.json"
STRUCTURAL = {"UI", "Component", "For", "Item", "Empty", "Slot", "Fill"}
IDENTIFIER = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def data_root() -> Path:
    local = Path(__file__).resolve().parents[2]
    if (local / "registry/index.json").is_file():
        return local
    import relo_component_data
    return Path(relo_component_data.__file__).parent


def read_json(path: Path):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"Duplicate JSON key: {key}")
            result[key] = value
        return result
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique,
                      parse_constant=lambda value: (_ for _ in ()).throw(ValueError(f"Invalid number: {value}")))


def contained(root: Path, value: str | Path) -> Path:
    root = root.resolve()
    path = (root / value).resolve()
    if not path.is_relative_to(root):
        raise ValueError(f"Path escapes configured root: {value}")
    return path


def parse_xml(source: str, origin="XML") -> ET.Element:
    if len(source.encode()) > 1_048_576 or re.search(r"<!\s*(?:DOCTYPE|ENTITY)", source, re.I):
        raise ValueError(f"Forbidden or oversized XML: {origin}")
    try:
        element = ET.fromstring(source)
    except ET.ParseError as error:
        raise ValueError(f"{origin}: {error}") from error
    count = 0
    def visit(node, depth):
        nonlocal count
        count += 1
        if depth > 64 or count > 10_000 or not IDENTIFIER.fullmatch(node.tag):
            raise ValueError(f"Invalid/bounded XML: {origin}")
        if node.text and node.text.strip() or node.tail and node.tail.strip():
            raise ValueError(f"Text must use a Text element: {origin}")
        for child in node:
            visit(child, depth + 1)
    visit(element, 1)
    return element


def xml_text(element: ET.Element) -> str:
    ET.indent(element, space="  ")
    return ET.tostring(element, encoding="unicode") + "\n"


def atomic_write(path: Path, content: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, name = tempfile.mkstemp(prefix=".relo-", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            stream.write(content)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def digest(content: str) -> str:
    return hashlib.sha256(content.encode()).hexdigest()


def project():
    cwd = Path.cwd().resolve()
    config = read_json(cwd / CONFIG)
    root = contained(cwd, config["path"])
    prefix = config.get("prefix", "Rc")
    if not IDENTIFIER.fullmatch(prefix):
        raise ValueError("Invalid component prefix")
    return cwd, root, prefix, config


def registry():
    root = data_root()
    return root, read_json(root / "registry/index.json")


def definition_map(root: Path):
    root = root.resolve()
    definitions = {}
    for file in sorted(root.rglob("*.xml")):
        if ".relo-components" in file.parts:
            continue
        contained(root, file)
        element = parse_xml(file.read_text(encoding="utf-8"), str(file))
        if element.tag != "Component":
            continue
        name = element.get("name", "")
        if not IDENTIFIER.fullmatch(name) or len(element) != 1 or name in definitions:
            raise ValueError(f"Invalid or duplicate definition {name}: {file}")
        definitions[name] = (file, element)
    return definitions


def initialize(args):
    cwd = Path.cwd().resolve()
    root = contained(cwd, args.path)
    if (cwd / CONFIG).exists():
        raise ValueError(f"{CONFIG} already exists")
    if not IDENTIFIER.fullmatch(args.prefix):
        raise ValueError("Invalid prefix")
    _, index = registry()
    # A new app starts at the SDK requirements of this shipped registry.
    # Keep defaults aligned when components begin using a newer contract.
    def minimum(kind):
        return max((item.get("minimum" + kind, "0.0.0")
                    for item in index["items"].values()), key=version_tuple)
    config = {"schema": 1, "path": str(root.relative_to(cwd)), "prefix": args.prefix,
              "registry": index["version"], "backend": args.backend, "platforms": ["ios", "android", "web"],
              "coreVersion": minimum("Core"), "nativeVersion": minimum("Native")}
    atomic_write(cwd / CONFIG, json.dumps(config, indent=2) + "\n")
    atomic_write(cwd / LOCK, json.dumps({"schema": 1, "items": {}, "files": {}}, indent=2) + "\n")
    add_items(argparse.Namespace(items=["theme"], force=False, dry_run=False))
    print("Install component support once: Swift install(into: runtime), Android install(runtime), or Web installComponents(runtime). See the package README for setup.")


def renamed(source: str, prefix: str) -> str:
    if prefix == "Rc":
        return source
    element = parse_xml(source)
    for node in element.iter():
        if node.tag.startswith("Rc") and not node.tag.startswith("RcNative"):
            node.tag = prefix + node.tag[2:]
        if node.tag == "Component" and node.get("name", "").startswith("Rc"):
            node.set("name", prefix + node.get("name")[2:])
    return xml_text(element)


def version_tuple(value):
    if not re.fullmatch(r"\d+\.\d+\.\d+", value):
        raise ValueError(f"Invalid version: {value}")
    return tuple(map(int, value.split(".")))


def add_items(args):
    cwd, root, prefix, config = project()
    source_root, index = registry()
    lock = read_json(cwd / LOCK)
    selected, visiting = [], set()
    def resolve(name):
        if name in visiting:
            raise ValueError(f"Registry cycle: {name}")
        if name in selected:
            return
        if name not in index["items"]:
            raise ValueError(f"Unknown component: {name}")
        visiting.add(name)
        for dependency in index["items"][name].get("dependencies", []):
            resolve(dependency)
        visiting.remove(name)
        selected.append(name)
    for name in args.items:
        resolve(name)
    planned = {}
    for name in selected:
        item = index["items"][name]
        for kind, configured in [("core", "coreVersion"), ("native", "nativeVersion")]:
            if version_tuple(config[configured]) < version_tuple(item.get("minimum" + kind.title(), "0.0.0")):
                raise ValueError(f"{name} requires {kind} {item['minimum' + kind.title()]}")
        for relative in item["files"]:
            file = contained(source_root, relative)
            content = file.read_text(encoding="utf-8")
            if digest(content) != index["hashes"][relative]:
                raise ValueError(f"Registry integrity mismatch: {relative}")
            destination = contained(root, relative)
            content = renamed(content, prefix) if file.suffix == ".xml" else content
            if destination.exists():
                current = destination.read_text(encoding="utf-8")
                tracked = lock["files"].get(relative)
                if current != content and (tracked is None or digest(current) != tracked["hash"]) and not args.force and not args.dry_run:
                    raise ValueError(f"Preserving edited/unmanaged file: {destination}; use diff/update --dry-run")
            planned[relative] = content
    # Validate the combined definition namespace before writing any component file.
    exported = {}
    definitions = definition_map(root) if root.exists() else {}
    replacing = {contained(root, relative) for relative in planned}
    for name, (file, _) in definitions.items():
        if file not in replacing:
            exported[name] = file
    native_names = set(index["builtins"]) | set(index.get("nativeComponents", []))
    for relative, content in planned.items():
        if relative.endswith(".xml"):
            element = parse_xml(content, relative)
            if element.tag != "Component" or len(element) != 1:
                raise ValueError(f"Registry file must export one Component: {relative}")
            name = element.get("name", "")
            if not IDENTIFIER.fullmatch(name) or name in exported or name in native_names:
                raise ValueError(f"Definition collision: {name}")
            exported[name] = contained(root, relative)
    if args.dry_run:
        for relative, content in planned.items():
            file = contained(root, relative)
            old = file.read_text(encoding="utf-8") if file.exists() else ""
            sys.stdout.writelines(difflib.unified_diff(old.splitlines(True), content.splitlines(True), fromfile=relative, tofile=relative + " (registry)"))
        return
    for relative, content in planned.items():
        atomic_write(contained(root, relative), content)
        atomic_write(contained(root, ".relo-components/bases/" + relative), content)
        lock["files"][relative] = {"hash": digest(content), "release": index["version"]}
    for name in selected:
        lock["items"][name] = index["version"]
    atomic_write(cwd / LOCK, json.dumps(lock, indent=2, sort_keys=True) + "\n")
    print("Added " + ", ".join(selected))


def copy_icons(args):
    cwd, root, prefix, _ = project()
    source_root, _ = registry()
    if hashlib.sha256((source_root / "registry/lucide.json").read_bytes()).hexdigest() != registry()[1]["lucideHash"]:
        raise ValueError("Lucide registry integrity mismatch")
    icons = read_json(source_root / "registry/lucide.json")
    lock = read_json(cwd / LOCK)
    planned = {}
    for name in args.names:
        if name not in icons["icons"]:
            raise ValueError(f"Unknown Lucide icon: {name}")
        icon = icons["icons"][name]
        component_name = prefix + "Icon" + "".join(part.title() for part in name.split("-"))
        element = ET.Element("Component", name=component_name, props="label=null, strokeWidth=2")
        layers = icon["layers"]
        parent = ET.SubElement(element, "Overlay", {"class": "w-6 h-6"}) if len(layers) > 1 else element
        for layer in layers:
            ET.SubElement(parent, "Icon", {"bind-paths": json.dumps(layer["paths"], separators=(",", ":")),
            "bind-viewBox": "[0,0,24,24]", "bind-label": "props.label", "bind-strokeWidth": "props.strokeWidth",
                "fill": layer["fill"], "stroke": "currentColor", "lineCap": "round", "lineJoin": "round", "class": "w-6 h-6"})
        relative = "xml/icons/" + component_name + ".xml"
        content = xml_text(element)
        file = contained(root, relative)
        if file.exists() and file.read_text(encoding="utf-8") != content and digest(file.read_text(encoding="utf-8")) != lock["files"].get(relative, {}).get("hash") and not args.force and not args.dry_run:
            raise ValueError(f"Preserving edited icon: {file}")
        planned[relative] = content
    existing = definition_map(root)
    for relative, content in planned.items():
        name = parse_xml(content).get("name")
        if name in existing and existing[name][0] != contained(root, relative):
            raise ValueError(f"Icon name collision: {name}")
    if args.dry_run:
        for relative, content in planned.items():
            old = contained(root, relative)
            sys.stdout.writelines(difflib.unified_diff(old.read_text().splitlines(True) if old.exists() else [], content.splitlines(True), fromfile=relative, tofile=relative + " (Lucide)"))
        return
    for relative, content in planned.items():
        atomic_write(contained(root, relative), content)
        atomic_write(contained(root, ".relo-components/bases/" + relative), content)
        lock["files"][relative] = {"hash": digest(content), "release": icons["sourceCommit"]}
    license_file = source_root / "licenses/LUCIDE.txt"
    atomic_write(contained(root, "licenses/LUCIDE.txt"), license_file.read_text())
    atomic_write(cwd / LOCK, json.dumps(lock, indent=2, sort_keys=True) + "\n")
    print("Imported Lucide " + ", ".join(args.names))


def screen_root(entry: Path) -> ET.Element:
    screen = parse_xml(entry.read_text(encoding="utf-8"), str(entry))
    if screen.tag == "UI":
        if len(screen) != 1:
            raise ValueError("Author screens with one rendered root; definitions belong in copied files")
        screen = screen[0]
    if screen.tag in STRUCTURAL:
        raise ValueError("Screen needs a rendered root")
    return screen


def referenced_definitions(definitions, screens, builtins):
    selected, visiting = [], set()
    def visit(node):
        name = node.tag
        if name in definitions:
            if name in visiting:
                raise ValueError(f"Component cycle: {name}")
            if name not in selected:
                visiting.add(name)
                visit(definitions[name][1][0])
                visiting.remove(name)
                selected.append(name)
        elif name not in builtins and name not in STRUCTURAL:
            raise ValueError(f"Missing component: {name}")
        for child in node:
            visit(child)
    for screen in screens:
        visit(screen)
    return selected


def assemble(root: Path, entry: Path) -> tuple[str, dict]:
    definitions = definition_map(root)
    _, index = registry()
    builtins = set(index["builtins"]) | set(index.get("nativeComponents", []))
    screen = screen_root(entry)
    selected = referenced_definitions(definitions, [screen], builtins)
    bundle = ET.Element("UI")
    origins = {}
    for name in selected:
        file, element = definitions[name]
        # Theme JSON is editable source. Embed it when building, without a client import mechanism.
        if name.endswith("Theme") and element[0].tag == "Theme":
            theme_file = contained(root, "themes/neutral.json")
            if theme_file.is_file():
                element[0].set("bind-tokens", json.dumps(read_json(theme_file), separators=(",", ":")))
        bundle.append(element)
        origins[name] = str(file.relative_to(root))
    bundle.append(screen)
    return xml_text(bundle) if selected else xml_text(screen), origins


def prune_plan(args):
    if args.path:
        cwd = Path.cwd().resolve()
        root = contained(cwd, args.path)
        lock = None
    else:
        cwd, root, _, _ = project()
        lock = read_json(cwd / LOCK)
    if not root.is_dir():
        raise ValueError(f"Component directory does not exist: {root}")
    definitions = definition_map(root)
    candidates = dict(definitions)
    for include in args.include:
        include_root = contained(cwd, include)
        if not include_root.is_dir():
            raise ValueError(f"Included definition directory does not exist: {include_root}")
        for name, definition in definition_map(include_root).items():
            if name in definitions and definitions[name][0] != definition[0]:
                raise ValueError(f"Duplicate definition {name}: {definition[0]}")
            definitions[name] = definition
    _, index = registry()
    builtins = set(index["builtins"]) | set(index.get("nativeComponents", []))
    entries = sorted({contained(cwd, entry) for entry in args.entry})
    screens = [screen_root(entry) for entry in entries]
    for name in args.keep:
        if name not in definitions:
            raise ValueError(f"Unknown component to keep: {name}")
        screens.append(ET.Element(name))
    used = set(referenced_definitions(definitions, screens, builtins))
    removals, snapshot = [], {}
    # Check all source inputs again after confirmation, including new definitions.
    inputs = [*entries, *(file for file, _ in definitions.values())]
    if lock is not None:
        inputs.extend([cwd / CONFIG, cwd / LOCK])
    for file in inputs:
        snapshot[str(file)] = digest(file.read_text(encoding="utf-8"))
    files = dict(lock["files"]) if lock is not None else {}
    for name, (file, _) in sorted(candidates.items()):
        if name in used:
            continue
        if file.is_symlink():
            raise ValueError(f"Refusing to prune symlink: {file}")
        relative = str(file.relative_to(root))
        tracked = files.pop(relative, None)
        status = "untracked" if tracked is None else "edited" if snapshot[str(file)] != tracked["hash"] else "copied"
        removals.append((name, file, status))
        base = root / ".relo-components/bases" / relative
        if any(path.is_symlink() for path in [base, *base.parents] if path.is_relative_to(root)):
            raise ValueError(f"Refusing to prune symlink: {base}")
        base = contained(root, base)
        if base.exists():
            snapshot[str(base)] = digest(base.read_text(encoding="utf-8"))
            removals.append((name, base, "cached base"))
    updated_lock = None
    if lock is not None:
        remaining_items = {name: release for name, release in lock["items"].items()
                           if name not in index["items"] or any(file in files for file in index["items"][name]["files"])}
        updated_lock = dict(lock, files=files, items=remaining_items)
    return cwd, removals, snapshot, updated_lock


def prune(args):
    cwd, removals, snapshot, lock = prune_plan(args)
    if not removals:
        print("No unused component definitions.")
        return
    count = sum(status != "cached base" for _, _, status in removals)
    print(f"Remove {count} unused component definitions:")
    for name, file, status in removals:
        print(f"  {file.relative_to(cwd)} ({name}; {status})")
    if lock is not None:
        print(f"Update {LOCK}.")
    print("Keep theme files, assets, and licenses.")
    if args.dry_run:
        print("Dry run; nothing removed.")
        return
    try:
        answer = input("Type yes to remove these files: ")
    except (EOFError, KeyboardInterrupt):
        answer = ""
    if answer.strip().lower() != "yes":
        print("Cancelled; nothing removed.")
        return
    if prune_plan(args) != (cwd, removals, snapshot, lock):
        raise ValueError("Project changed during confirmation; run prune again to review the new plan")
    # Preserve contents for rollback if a deletion or the lock update fails.
    originals = {file: file.read_text(encoding="utf-8") for _, file, _ in removals}
    deleted = []
    try:
        for _, file, _ in removals:
            file.unlink()
            deleted.append(file)
        if lock is not None:
            atomic_write(cwd / LOCK, json.dumps(lock, indent=2, sort_keys=True) + "\n")
    except (OSError, KeyboardInterrupt):
        for file in deleted:
            atomic_write(file, originals[file])
        raise
    print(f"Removed {count} unused component definitions.")


def build(args):
    cwd, root, _, _ = project()
    entry = contained(cwd, args.entry)
    source, origins = assemble(root, entry)
    out = contained(cwd, args.out)
    atomic_write(out, source)
    atomic_write(out.with_suffix(out.suffix + ".origins.json"), json.dumps(origins, indent=2) + "\n")
    print(out)


def check(args):
    cwd, root, _, _ = project()
    definitions = definition_map(root)
    _, index = registry()
    builtins = set(index["builtins"]) | set(index.get("nativeComponents", []))
    visiting, visited = set(), set()
    def visit(name):
        if name in visiting:
            raise ValueError(f"Component cycle: {name}")
        if name in visited:
            return
        visiting.add(name)
        for node in definitions[name][1][0].iter():
            if node.tag in definitions:
                visit(node.tag)
            elif node.tag not in builtins and node.tag not in STRUCTURAL:
                raise ValueError(f"Missing component {node.tag} in {name}")
        visiting.remove(name)
        visited.add(name)
    for name in definitions:
        if name in builtins:
            raise ValueError(f"Definition shadows native component: {name}")
        visit(name)
    if args.entry:
        assemble(root, contained(cwd, args.entry))
    print(f"Checked {len(definitions)} definitions and dependency graphs; SDK preflight validates bindings and actions.")


def show_diff(args):
    cwd, root, _, _ = project()
    lock = read_json(cwd / LOCK)
    _, index = registry()
    for name in args.items:
        if name not in index["items"]:
            raise ValueError(f"Unknown component: {name}")
        for relative in index["items"][name]["files"]:
            if relative not in lock["files"]:
                continue
            base = contained(root, ".relo-components/bases/" + relative)
            current = contained(root, relative)
            sys.stdout.writelines(difflib.unified_diff(base.read_text().splitlines(True), current.read_text().splitlines(True), fromfile=relative + " (base)", tofile=relative))


def show_icon_diff(args):
    cwd, root, prefix, _ = project()
    for name in args.names:
        relative = "xml/icons/" + prefix + "Icon" + "".join(part.title() for part in name.split("-")) + ".xml"
        base = contained(root, ".relo-components/bases/" + relative)
        current = contained(root, relative)
        if not base.is_file() or not current.is_file():
            raise ValueError(f"Icon has not been copied: {name}")
        sys.stdout.writelines(difflib.unified_diff(base.read_text().splitlines(True), current.read_text().splitlines(True), fromfile=relative + " (base)", tofile=relative))


def main(argv=None):
    parser = argparse.ArgumentParser(prog="relo-components")
    commands = parser.add_subparsers(dest="command", required=True)
    init = commands.add_parser("init"); init.add_argument("--path", default="server/ui"); init.add_argument("--backend", choices=["generic", "python"], default="generic"); init.add_argument("--prefix", default="Rc"); init.set_defaults(run=initialize)
    for command in ["add", "update"]:
        child = commands.add_parser(command); child.add_argument("items", nargs="+"); child.add_argument("--force", action="store_true"); child.add_argument("--dry-run", action="store_true"); child.set_defaults(run=add_items)
    child = commands.add_parser("list"); child.set_defaults(run=lambda _: print("\n".join(registry()[1]["items"])))
    child = commands.add_parser("diff"); child.add_argument("items", nargs="+"); child.set_defaults(run=show_diff)
    child = commands.add_parser("build"); child.add_argument("--entry", required=True); child.add_argument("--out", required=True); child.set_defaults(run=build)
    child = commands.add_parser("check"); child.add_argument("--entry"); child.set_defaults(run=check)
    child = commands.add_parser("prune", help="Preview and confirm removal of unreachable component definitions")
    child.add_argument("--path", help="Prune an untracked component directory instead of the configured project; leave tracking metadata unchanged")
    child.add_argument("--include", action="append", default=[], help="Read additional application definitions for dependency tracing without pruning them")
    child.add_argument("--entry", action="append", required=True, help="Application screen XML; repeat for every entry point")
    child.add_argument("--keep", action="append", default=[], help="Keep a component and its dependencies; repeat for native/dynamic usages")
    child.add_argument("--dry-run", action="store_true"); child.set_defaults(run=prune)
    icons = commands.add_parser("icon").add_subparsers(dest="icon_command", required=True)
    for command in ["add", "update"]:
        child = icons.add_parser(command); child.add_argument("names", nargs="+"); child.add_argument("--force", action="store_true"); child.add_argument("--dry-run", action="store_true"); child.set_defaults(run=copy_icons)
    child = icons.add_parser("diff"); child.add_argument("names", nargs="+"); child.set_defaults(run=show_icon_diff)
    child = icons.add_parser("list"); child.set_defaults(run=lambda _: print("\n".join(read_json(data_root() / "registry/lucide.json")["icons"])))
    args = parser.parse_args(argv)
    try:
        args.run(args)
    except (ValueError, OSError, KeyError) as error:
        parser.exit(1, f"relo-components: {error}\n")


if __name__ == "__main__":
    main()
