"""Resolve XML namespaces and bundle reachable component definitions."""
import hashlib
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from xml.parsers import expat
from urllib.parse import quote, unquote

CATALOG_NS = "urn:relo:registry:relo"
LOCAL_NS = "urn:relo:local:"
STRUCTURAL = {"UI", "Component", "For", "Item", "Empty", "Slot", "Fill"}
IDENTIFIER = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
ET.register_namespace("ui", CATALOG_NS)


def data_root():
    local = Path(__file__).resolve().parents[2]
    if (local / "registry/index.json").is_file():
        return local
    import relo_component_data
    return Path(relo_component_data.__file__).parent


def contained(root, value):
    root = root.resolve()
    path = (root / value).resolve()
    if not path.is_relative_to(root):
        raise ValueError(f"Path escapes configured root: {value}")
    return path


def expanded(tag):
    if tag.startswith("{"):
        return tuple(tag[1:].split("}", 1))
    return "", tag


def qualified(uri, name):
    return f"{{{uri}}}{name}" if uri else name


def local_namespace(project_root, directory):
    path = contained(project_root, directory).relative_to(project_root.resolve())
    return LOCAL_NS + quote(path.as_posix(), safe="/")


def parse_xml(source, origin="XML", locations=None):
    if len(source.encode()) > 1_048_576 or re.search(r"<!\s*(?:DOCTYPE|ENTITY)", source, re.I):
        raise ValueError(f"Forbidden or oversized XML: {origin}")
    parser = expat.ParserCreate(namespace_separator="}")
    tree = ET.TreeBuilder()
    depth = count = 0

    def location():
        return f"{origin}:{parser.CurrentLineNumber}:{parser.CurrentColumnNumber + 1}"

    def start(tag, attrs):
        nonlocal depth, count
        depth += 1
        count += 1
        if depth > 64 or count > 10_000:
            raise ValueError(f"XML complexity limit: {location()}")
        uri, name = tag.rsplit("}", 1) if "}" in tag else ("", tag)
        if not IDENTIFIER.fullmatch(name):
            raise ValueError(f"Invalid element {qualified(uri, name)}: {location()}")
        if any("}" in attr for attr in attrs):
            raise ValueError(f"Qualified attributes are unsupported: {location()}")
        element = tree.start(qualified(uri, name), attrs)
        if locations is not None:
            locations[element] = location()

    def end(tag):
        nonlocal depth
        tree.end("{" + tag if "}" in tag else tag)
        depth -= 1

    def namespace(prefix, uri):
        if not prefix and uri:
            raise ValueError(f"Use a prefix for component namespaces: {location()}")

    def data(value):
        if value.strip():
            raise ValueError(f"Text must use a Text element: {location()}")
        tree.data(value)

    parser.StartElementHandler = start
    parser.EndElementHandler = end
    parser.StartNamespaceDeclHandler = namespace
    parser.CharacterDataHandler = data
    try:
        parser.Parse(source, True)
        return tree.close()
    except expat.ExpatError as error:
        raise ValueError(f"{origin}: {error}") from error


def xml_text(element):
    ET.indent(element, space="  ")
    return ET.tostring(element, encoding="unicode") + "\n"


def definition(path, element):
    name = element.get("name", "")
    if (element.tag != "Component" or not IDENTIFIER.fullmatch(name)
            or set(element.attrib) - {"name", "props"} or len(element) != 1
            or element[0].tag in STRUCTURAL):
        raise ValueError(f"Invalid component definition: {path}")
    return name


def definition_map(root, locations=None):
    root = root.resolve()
    definitions = {}
    for file in sorted(root.rglob("*.xml")):
        if ".relo-components" in file.relative_to(root).parts:
            continue
        contained(root, file)
        element = parse_xml(file.read_text(encoding="utf-8"), file, locations)
        if element.tag != "Component":
            continue
        name = definition(file, element)
        if name in definitions:
            raise ValueError(f"Duplicate export {name}: {definitions[name][0]} and {file}")
        definitions[name] = (file, element)
    return definitions


def rebind_catalog(source, uri, origin):
    element = parse_xml(source, origin)
    used = False
    for node in element.iter():
        namespace, name = expanded(node.tag)
        if namespace == CATALOG_NS:
            node.tag = "ui:" + name
            used = True
    if used:
        element.set("xmlns:ui", uri)
    return xml_text(element)


class Resolver:
    def __init__(self, project_root, *, catalog_root=None, index=None, config=None, native=()):
        self.root = project_root.resolve()
        self.catalog = (catalog_root or data_root()).resolve()
        self.index = index if index is not None else json.loads((self.catalog / "registry/index.json").read_text())
        self.config = config
        if config is not None and config["registry"] != self.index["version"]:
            raise ValueError(f"Project pins catalog {config['registry']}; installed catalog is {self.index['version']}")
        self.native = set(self.index["builtins"]) | set(self.index.get("nativeComponents", [])) | set(native)
        self.locations = {}
        self.local_libraries = {}
        self.package_definitions = {}

    def local_directory(self, uri):
        directory = contained(self.root, unquote(uri.removeprefix(LOCAL_NS), errors="strict"))
        if local_namespace(self.root, directory) != uri or not directory.is_dir():
            raise ValueError(f"Unknown local component namespace {uri}")
        return directory

    def local(self, uri):
        if uri not in self.local_libraries:
            self.local_libraries[uri] = definition_map(self.local_directory(uri), self.locations)
        return self.local_libraries[uri]

    def lookup(self, uri, name, inline):
        if not uri:
            return inline.get(name)
        if uri == CATALOG_NS:
            if name not in self.package_definitions:
                export = self.index["exports"].get(name)
                if export is None:
                    return None
                path = contained(self.catalog, export["path"])
                content = path.read_bytes()
                if hashlib.sha256(content).hexdigest() != self.index["hashes"][export["path"]]:
                    raise ValueError(f"Catalog integrity mismatch: {path}")
                if self.config is not None and "item" in export:
                    item = self.index["items"][export["item"]]
                    for key, minimum in (("coreVersion", "minimumCore"), ("nativeVersion", "minimumNative")):
                        version = lambda value: tuple(map(int, value.split(".")))
                        if version(self.config[key]) < version(item[minimum]):
                            raise ValueError(f"{name} requires {minimum.removeprefix('minimum')} {item[minimum]}")
                element = parse_xml(content.decode(), path, self.locations)
                if definition(path, element) != name:
                    raise ValueError(f"Catalog export {name} does not match {path}")
                self.package_definitions[name] = (path, element)
            return self.package_definitions[name]
        if uri.startswith(LOCAL_NS):
            return self.local(uri).get(name)
        raise ValueError(f"Unknown component namespace {uri}")

    def read(self, path):
        return parse_xml(path.read_text(encoding="utf-8"), path, self.locations)

    def parts(self, screen, inline):
        inline = dict(inline)
        if screen.tag == "UI":
            if screen.attrib or not len(screen):
                raise ValueError("UI requires definitions followed by one rendered root")
            for element in list(screen)[:-1]:
                origin = self.locations.get(element, "UI")
                name = definition(origin, element)
                if name in inline or name in self.native:
                    raise ValueError(f"Duplicate or reserved component {name}: {origin}")
                inline[name] = (None, element)
            screen = screen[-1]
        if screen.tag in STRUCTURAL:
            raise ValueError("Screen needs a rendered root")
        return screen, inline

    def graph(self, screen, inline=None, *, extra=()):
        root, inline = self.parts(screen, inline or {})
        bundle = ET.Element("UI")
        origins, visiting, selected, names = {}, set(), set(), set(inline) | self.native
        files = set()

        def include(uri, name, origin):
            key = (uri, name)
            if key in visiting:
                raise ValueError(f"Component cycle: {name} at {origin}")
            if uri == CATALOG_NS:
                emitted = "ReloUi_" + name
            elif uri:
                emitted = "ReloLocal_" + hashlib.sha256(uri.encode()).hexdigest()[:16] + "_" + name
            else:
                emitted = name
            if key in selected:
                return emitted
            try:
                source = self.lookup(uri, name, inline)
                if source is None:
                    message = f"Missing component {name}"
                    if uri:
                        message += f" in {uri}"
                    raise ValueError(message)
            except (OSError, ValueError) as error:
                raise ValueError(f"{error} at {origin}") from error
            if uri and emitted in names:
                raise ValueError(f"Emitted component name collision: {emitted} at {origin}")
            names.add(emitted)
            path, element = source
            visiting.add(key)
            body = render(element[0])
            if name == "Theme" and body.tag == "Theme" and uri:
                directory = self.catalog if uri == CATALOG_NS else self.local_directory(uri)
                theme_path = contained(directory, "themes/neutral.json")
                if theme_path.is_file():
                    text = theme_path.read_text()
                    if uri == CATALOG_NS and hashlib.sha256(text.encode()).hexdigest() != self.index["hashes"]["themes/neutral.json"]:
                        raise ValueError(f"Catalog integrity mismatch: {theme_path}")
                    body.set("bind-tokens", json.dumps(json.loads(text), separators=(",", ":"), allow_nan=False))
                    files.add(theme_path)
            visiting.remove(key)
            selected.add(key)
            compiled = ET.SubElement(bundle, "Component", {**element.attrib, "name": emitted})
            compiled.append(body)
            if path is not None:
                files.add(path)
                origins[emitted] = {"path": str(path), "namespace": uri, "export": name}
            return emitted

        def render(node):
            uri, name = expanded(node.tag)
            tag = name
            origin = self.locations.get(node, "XML")
            if uri or name not in self.native | STRUCTURAL:
                tag = include(uri, name, origin)
            elif name in {"UI", "Component"}:
                raise ValueError(f"Unexpected {name} at {origin}")
            lowered = ET.Element(tag, node.attrib)
            lowered.extend(render(child) for child in node)
            return lowered

        for uri, name in extra:
            include(uri, name, "component selection")
        rendered = render(root)
        if not len(bundle):
            return rendered, origins, files
        bundle.append(rendered)
        return bundle, origins, files

    def assemble(self, screen, inline=None):
        document, origins, _ = self.graph(screen, inline)
        return xml_text(document), origins
