"""Assembly checks; these do not replace Relo SDK preflight."""
from pathlib import Path
import tempfile
import unittest
import xml.etree.ElementTree as ET
from bundle import bundle, read_data
from screens import SCREENS

HERE = Path(__file__).parent

class BundleTests(unittest.TestCase):
    def test_real_python_screen_recipes(self):
        for screen, names in {
            "Explore": {"Card", "Rating", "SaveHotel", "HotelCard"},
            "HotelDetails": {"Card", "Rating", "SaveHotel", "HotelMap"},
        }.items():
            entry, components = SCREENS[screen]
            source, origins = bundle(entry, components, HERE)
            ui = ET.fromstring(source)
            definitions = [e.get("name") for e in ui if e.tag == "Component"]
            self.assertEqual(set(definitions), names)
            self.assertEqual(len(definitions), len(names))
            self.assertEqual(set(origins), names)
            self.assertEqual(len(ui), len(names) + 1)
            self.assertEqual(ui[-1].tag, "Column")
            self.assertEqual((source, origins), bundle(entry, components, HERE))

    def assemble(self, files, components=()):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, source in files.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(source)
            return bundle(root / "Screen.xml", [root / name for name in components], root)

    def test_bare_screen_without_definitions(self):
        source, origins = self.assemble({"Screen.xml": '<Column><Text text="Hello"/></Column>'})
        self.assertEqual(ET.fromstring(source).tag, "Column")
        self.assertEqual(origins, {})

    def test_optional_wrapper(self):
        bare = self.assemble({"Screen.xml": '<Column/>'})
        wrapped = self.assemble({"Screen.xml": '<UI><Column/></UI>'})
        self.assertEqual(bare, wrapped)

    def test_invalid_screen_roots(self):
        for source in [
            '<Component name="Card"><Column/></Component>',
            '<UI/>', '<UI><Column/><Row/></UI>',
            '<UI><Component name="Card"><Column/></Component></UI>',
            '<UI state="{}"><Column/></UI>',
            '<For each="x" in="data.items" key="x.id"><Text/></For>',
            '<Column><UI><Row/></UI></Column>',
            '<Column><Component name="Card"><Row/></Component></Column>',
        ]:
            with self.subTest(source=source), self.assertRaises(ValueError):
                self.assemble({"Screen.xml": source})
        with self.assertRaises(ET.ParseError):
            self.assemble({"Screen.xml": '<Column/><Row/>'})

    def test_missing_python_selected_file(self):
        with self.assertRaises(FileNotFoundError):
            self.assemble({"Screen.xml": '<Column/>'}, ['Missing.xml'])

    def test_shared_files_are_deduplicated(self):
        source, _ = self.assemble({
            "Screen.xml": '<Card/>',
            "Card.xml": '<Component name="Card"><Column/></Component>',
        }, ['Card.xml', './Card.xml'])
        self.assertEqual(len(ET.fromstring(source).findall('Component')), 1)

    def test_python_controls_filenames(self):
        source, origins = self.assemble({
            "Screen.xml": '<Card/>',
            "partials/card-v2.xml": '<Component name="Card"><Column/></Component>',
        }, ['partials/card-v2.xml'])
        self.assertEqual(origins, {'Card': 'partials/card-v2.xml'})
        self.assertEqual(ET.fromstring(source)[0].get('name'), 'Card')

    def test_duplicate_exports(self):
        with self.assertRaisesRegex(ValueError, "Duplicate component Card"):
            self.assemble({
                "Screen.xml": '<Column/>',
                "a.xml": '<Component name="Card"><Column/></Component>',
                "b.xml": '<Component name="Card"><Row/></Component>',
            }, ['a.xml', 'b.xml'])

    def test_path_escape_and_symlink(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            root = base / "source"
            root.mkdir()
            (base / "Outside.xml").write_text('<Component name="Outside"><Column/></Component>')
            entry = root / "Screen.xml"
            entry.write_text('<Column/>')
            with self.assertRaisesRegex(ValueError, "inside"):
                bundle(entry, [base / 'Outside.xml'], root)
            (root / "Outside.xml").symlink_to(base / "Outside.xml")
            with self.assertRaisesRegex(ValueError, "inside"):
                bundle(entry, [root / 'Outside.xml'], root)

    def test_xml_cannot_import_files(self):
        with self.assertRaisesRegex(ValueError, "XML imports are unsupported"):
            self.assemble({"Screen.xml": '<Column><Import src="./Card.xml"/></Column>'})

    def test_dtd(self):
        with self.assertRaisesRegex(ValueError, "DTD"):
            self.assemble({"Screen.xml": '<!DOCTYPE Column><Column/>'})

    def test_invalid_data(self):
        with tempfile.TemporaryDirectory() as directory:
            data = Path(directory) / "data.json"
            for value in ['{"x": 1, "x": 2}', '[]', '{"x": NaN}']:
                data.write_text(value)
                with self.assertRaises(ValueError):
                    read_data(data)

if __name__ == "__main__":
    unittest.main()
