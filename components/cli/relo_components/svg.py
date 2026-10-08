"""Fail-closed Lucide SVG geometry importer. General SVG is deliberately unsupported."""
import math
import re
import xml.etree.ElementTree as ET

ALLOWED = {
    "path": {"d"}, "line": {"x1", "y1", "x2", "y2"},
    "polygon": {"points"}, "polyline": {"points"},
    "circle": {"cx", "cy", "r"}, "ellipse": {"cx", "cy", "rx", "ry"},
    "rect": {"x", "y", "width", "height", "rx", "ry"},
}
ROOT = {"width", "height", "viewBox", "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin"}
NUMBER = r"[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?"
TOKEN = re.compile(rf"[MmLlHhVvCcSsQqTtAaZz]|{NUMBER}")


def import_svg_layers(source: str) -> list[dict]:
    if len(source.encode()) > 16_384 or re.search(r"<!\s*(?:DOCTYPE|ENTITY)", source, re.I):
        raise ValueError("Forbidden/oversized SVG")
    root = ET.fromstring(source)
    def name(element):
        tag = element.tag
        if tag.startswith("{http://www.w3.org/2000/svg}"):
            tag = tag.split("}", 1)[1]
        if "{" in tag or ":" in tag:
            raise ValueError("Unknown SVG namespace")
        return tag
    if name(root) != "svg" or not set(root.attrib) <= ROOT:
        raise ValueError("Unexpected SVG root or attributes")
    expected = {"viewBox": "0 0 24 24", "fill": "none", "stroke": "currentColor", "stroke-width": "2", "stroke-linecap": "round", "stroke-linejoin": "round"}
    if any(root.get(key) != value for key, value in expected.items()):
        raise ValueError("Unexpected Lucide root style")
    if root.text and root.text.strip() or len(root) > 64:
        raise ValueError("SVG text/complexity is unsupported")
    def scalar(node, key, fallback=0):
        text = node.get(key, str(fallback))
        if not re.fullmatch(NUMBER, text):
            raise ValueError("Invalid shape number")
        value = float(text)
        if not math.isfinite(value) or abs(value) > 4_096:
            raise ValueError("Shape number out of bounds")
        return value
    def n(value):
        return format(value, ".12g")
    layers = []
    paths = []
    for node in root:
        tag = name(node)
        if tag not in ALLOWED or not set(node.attrib) <= ALLOWED[tag] | {"fill"} or len(node) or node.text and node.text.strip() or node.tail and node.tail.strip():
            raise ValueError("Unsupported SVG element/attribute/content")
        if node.get("fill", "none") not in ("none", "currentColor"):
            raise ValueError("Unsupported element paint")
        if tag == "path":
            path = node.get("d", "")
            tokens = TOKEN.findall(path)
            rest = TOKEN.sub("", path)
            if not tokens or any(char not in " ,\t\r\n" for char in rest) or tokens[0] not in ("M", "m"):
                raise ValueError("Invalid path data")
            for token in tokens:
                if token[0] not in "MmLlHhVvCcSsQqTtAaZz":
                    if not math.isfinite(float(token)) or abs(float(token)) > 4_096:
                        raise ValueError("Invalid path number")
        elif tag == "line":
            x1, y1, x2, y2 = (scalar(node, key) for key in ("x1", "y1", "x2", "y2"))
            path = f"M{n(x1)} {n(y1)}L{n(x2)} {n(y2)}"
        elif tag in ("polyline", "polygon"):
            text = node.get("points", "")
            values = re.findall(NUMBER, text)
            if re.sub(NUMBER, "", text).strip(" ,\t\r\n") or len(values) < 4 or len(values) % 2:
                raise ValueError("Invalid points")
            numbers = [float(value) for value in values]
            if any(not math.isfinite(value) or abs(value) > 4_096 for value in numbers):
                raise ValueError("Points out of bounds")
            path = "M" + "L".join(n(numbers[i]) + " " + n(numbers[i + 1]) for i in range(0, len(numbers), 2)) + ("Z" if tag == "polygon" else "")
        elif tag in ("circle", "ellipse"):
            cx, cy = scalar(node, "cx"), scalar(node, "cy")
            rx, ry = (scalar(node, "r"), scalar(node, "r")) if tag == "circle" else (scalar(node, "rx"), scalar(node, "ry"))
            if rx <= 0 or ry <= 0:
                raise ValueError("Invalid ellipse radius")
            path = f"M{n(cx+rx)} {n(cy)}A{n(rx)} {n(ry)} 0 1 0 {n(cx-rx)} {n(cy)}A{n(rx)} {n(ry)} 0 1 0 {n(cx+rx)} {n(cy)}Z"
        else:
            x, y, w, h = (scalar(node, key) for key in ("x", "y", "width", "height"))
            rx = scalar(node, "rx"); ry = scalar(node, "ry", rx)
            if w <= 0 or h <= 0 or rx < 0 or ry < 0:
                raise ValueError("Invalid rectangle")
            rx, ry = min(rx, w / 2), min(ry, h / 2)
            if rx == 0 or ry == 0:
                path = f"M{n(x)} {n(y)}H{n(x+w)}V{n(y+h)}H{n(x)}Z"
            else:
                path = f"M{n(x+rx)} {n(y)}H{n(x+w-rx)}A{n(rx)} {n(ry)} 0 0 1 {n(x+w)} {n(y+ry)}V{n(y+h-ry)}A{n(rx)} {n(ry)} 0 0 1 {n(x+w-rx)} {n(y+h)}H{n(x+rx)}A{n(rx)} {n(ry)} 0 0 1 {n(x)} {n(y+h-ry)}V{n(y+ry)}A{n(rx)} {n(ry)} 0 0 1 {n(x+rx)} {n(y)}Z"
        paths.append(path)
        paint = node.get("fill", "none")
        if layers and layers[-1]["fill"] == paint:
            layers[-1]["paths"].append(path)
        else:
            layers.append({"fill": paint, "paths": [path]})
    if not paths or sum(len(path.encode()) for path in paths) > 16_384:
        raise ValueError("Empty/oversized icon geometry")
    return layers


def import_svg(source: str) -> list[str]:
    return [path for layer in import_svg_layers(source) for path in layer["paths"]]
