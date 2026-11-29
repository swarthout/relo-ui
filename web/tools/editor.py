"""Describe editable source separately from its mountable document."""
import xml.etree.ElementTree as ET


def preview_inputs(source, authored, origins):
    root = ET.fromstring(source)
    definitions = ""
    if root.tag == "UI":
        definitions = "\n".join(ET.tostring(child, encoding="unicode") for child in root[:-1])
        root = root[-1]
    imports = [
        {"namespace": item["namespace"], "name": item["export"], "tag": tag}
        for tag, item in origins.items() if item["namespace"]
    ]
    if not imports:
        authored = ET.tostring(root, encoding="unicode").strip()
    elif ET.fromstring(authored).tag == "UI":
        authored = ET.tostring(ET.fromstring(authored)[-1], encoding="unicode").strip()
    return {"source": source, "editorSource": authored, "definitions": definitions, "imports": imports}
