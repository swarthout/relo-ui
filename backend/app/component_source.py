"""Use the shared authoring resolver from an installation or repository checkout."""
from pathlib import Path
import sys

checkout = Path(__file__).resolve().parents[2] / "components/cli"
if checkout.is_dir():
    sys.path.insert(0, str(checkout))
from relo_components.authoring import Resolver, definition, qualified, xml_text

COPIED_COMPONENTS = "urn:relo:local:components/relo-components"


def ui_tag(name):
    return qualified(COPIED_COMPONENTS, name)
