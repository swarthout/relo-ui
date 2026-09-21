#!/usr/bin/env python3
"""Build a local, zoomable gallery from the emulator walkthrough's PNG files."""

import argparse
import hashlib
from html import escape
import json
from pathlib import Path

PAGE = """<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Relo Android walkthrough</title>
<style>
  body { font: 16px system-ui; background: #fafafa; color: #18181b; margin: 32px; }
  h1 { margin-bottom: 8px; }
  main { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 24px; }
  figure { margin: 0; background: white; padding: 12px; border-radius: 14px; }
  img { width: 100%; border-radius: 8px; }
  figcaption { padding: 12px 4px; }
  a:focus { outline: 3px solid #146c52; }
</style>
<h1>Relo Android — example walkthrough</h1>
<p>Actual Android emulator screenshots. Examples use the local Python backend;
the last two frames are dedicated dark-theme and large-text layout fixtures.
Click a frame to inspect it at full resolution.
Map and AI responses are self-contained demos.</p>
<main>
<!-- SCREENSHOTS -->
</main>
</html>
"""


def build_gallery(root):
    files = sorted(
        path for path in root.glob("*.png") if not path.name.startswith("overview")
    )
    if not files:
        raise ValueError(f"No screenshots in {root}")

    cards = []
    sections = []
    manifest = []
    for path in files:
        title = path.stem.replace("-", " ")
        filename = escape(path.name)
        cards.append(
            f'<figure><a href="{filename}">'
            f'<img loading="lazy" src="{filename}" alt="{escape(title)}">'
            f"</a><figcaption>{escape(title)}</figcaption></figure>"
        )
        sections.append(f"## {title}\n\n![{path.stem}]({path.name})")
        manifest.append(
            {"file": path.name, "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
        )

    (root / "index.html").write_text(
        PAGE.replace("<!-- SCREENSHOTS -->", "\n".join(cards))
    )
    (root / "README.md").write_text(
        "# Relo Android screenshot walkthrough\n\n"
        "Actual Android emulator frames from the example and appearance tests. "
        "Map and AI are local demos.\n\n" + "\n\n".join(sections) + "\n"
    )
    (root / "manifest.json").write_text(
        json.dumps(
            {
                "capture": "ScreenshotWalkthroughTest and AppearanceTest",
                "count": len(files),
                "files": manifest,
            },
            indent=2,
        )
        + "\n"
    )
    print(f"{len(files)} screenshots: {root / 'index.html'}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "directory",
        nargs="?",
        type=Path,
        default=Path("artifacts/android/screenshots-api36"),
    )
    args = parser.parse_args()
    build_gallery(args.directory)


if __name__ == "__main__":
    main()
