#!/usr/bin/env python3
"""Build catalog test documents through the same resolver used by applications."""
import argparse
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "components/cli"))
from relo_components.authoring import CATALOG_NS, Resolver, parse_xml


def theme(content):
    return f'<ui:Theme xmlns:ui="{CATALOG_NS}">{content}</ui:Theme>'


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=["source", "catalog", "uikit"])
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    resolver = Resolver(ROOT)

    def build(source):
        # Do not retain the parse trees from previous test documents.
        resolver.locations.clear()
        return resolver.assemble(parse_xml(source, "catalog test", resolver.locations))[0]

    if args.kind == "source":
        output = build(sys.stdin.read())
    elif args.kind == "catalog":
        samples = json.loads((ROOT / "components/examples/exports.json").read_text())
        output = json.dumps([
            build(theme("<Column>" + "".join(samples[start:start + 32]) + "</Column>"))
            for start in range(0, len(samples), 32)
        ])
    else:
        sizes = ("xs", "sm", "default", "lg")
        buttons = {}
        for file in sorted((ROOT / "components/xml").rglob("*.xml")):
            if "[props.size]" not in file.read_text():
                continue
            tag = "ui:" + file.stem
            content = "".join(f'<{tag} label="Size {size}" size="{size}"/>' for size in sizes)
            content += f'<{tag} label="Tall" class="h-14"/>'
            content += f'<{tag} label="A label that wraps onto multiple lines" class="h-auto min-h-12 py-2 w-36"/>'
            content += f'<{tag} label="With icon" size="lg"><Icon name="heart" class="w-4 h-4"/><Text text="Icon label" class="font-rc-small"/></{tag}>'
            buttons[file.stem] = build(theme('<Column class="gap-3">' + content + '</Column>'))
        items = ["DropdownMenuItem", "ContextMenuItem", "NavigationMenuItem", "TabsTrigger", "ToggleGroupItem", "CalendarDayButton"]
        recipes = [(name, 'label="Centered" value="example"', "Centered") for name in items] + [
            ("CollapsibleTrigger", 'label="Centered"', "Centered"),
            ("Toggle", 'label="Centered"', "Centered"),
            ("Select", 'label="Choice" placeholder="Placeholder"', "Placeholder"),
            ("Select", """label="Choice" value="one" bind-items="[{id:'one',label:'Selected'}]" """, "Selected"),
            ("Combobox", 'label="Choice" placeholder="Placeholder"', "Placeholder"),
            ("Combobox", 'label="Choice" value="one" valueLabel="External value" bind-enabled="false"', "External value"),
        ]
        choices = []
        for name, props, label in recipes:
            compound = name in {"Select", "Combobox"}
            for tall in (False, True):
                height = ' class="h-14"' if tall and not compound else ""
                source = build(theme(f'<ui:{name} {props}{height}/>'))
                if tall and compound:
                    source = source.replace("rc-button-outline px-3 h-8", "rc-button-outline px-3 h-14")
                choices.append({"name": name, "label": label, "tall": tall, "source": source})
        marks = {}
        for name in ("Checkbox", "RadioGroupItem", "Switch"):
            value = ' value="example"' if name == "RadioGroupItem" else ""
            marks[name] = [build(theme(f'<ui:{name}{value} label="Choice mark" class="{height}"/>')) for height in ("", "h-14")]
        output = json.dumps({"buttons": buttons, "choices": choices, "marks": marks})

    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(output + "\n")
    else:
        print(output)


if __name__ == "__main__":
    run()
