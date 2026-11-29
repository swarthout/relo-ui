import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as E

from relo_components import cli
from relo_components.svg import import_svg

class CLITests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.old=Path.cwd();os.chdir(self.temp.name)
    def tearDown(self):os.chdir(self.old);self.temp.cleanup()
    def run_cli(self,*args):
        out=io.StringIO()
        with contextlib.redirect_stdout(out):cli.main(list(args))
        return out.getvalue()
    def test_copy_all_check_bundle_and_theme_edit(self):
        self.run_cli('init')
        self.run_cli('add',*cli.registry()[1]['items'])
        self.assertIn('Checked',self.run_cli('check'))
        Path('screen.xml').write_text('<ui:Theme xmlns:ui="urn:relo:local:server/ui"><ui:Card><ui:CardTitle text="Hello"/><ui:Input label="Name"/></ui:Card></ui:Theme>')
        self.run_cli('build','--entry','screen.xml','--out','build/document.xml')
        e=E.parse('build/document.xml').getroot()
        self.assertEqual(e.tag,'UI')
        origins = json.loads(Path('build/document.xml.origins.json').read_text())
        self.assertEqual({origins[c.get('name')]['export'] for c in e[:-1]}, {'Theme','Card','CardTitle','Input'})
        theme=Path('server/ui/themes/neutral.json');tokens=json.loads(theme.read_text());tokens['colors']['rc-primary']='#123456';theme.write_text(json.dumps(tokens))
        self.run_cli('build','--entry','screen.xml','--out','build/document.xml')
        self.assertIn('#123456',Path('build/document.xml').read_text())
        self.assertTrue(any(o['export'] == 'CardTitle' for o in origins.values()))
    def test_distinct_builtins_catalog_and_local_exports(self):
        self.run_cli('init')
        self.run_cli('add', 'button')
        self.write('second/Button.xml', '<Component name="Button"><Text text="Another library"/></Component>')
        self.write('screen.xml', """<Column xmlns:ui="urn:relo:registry:relo" xmlns:local="urn:relo:local:server/ui">
          <Button title="Core"/>
          <ui:Button label="Catalog"/>
          <local:Button label="Edited copy"/>
          <ui:Button xmlns:ui="urn:relo:local:second"/>
        </Column>""")
        self.run_cli('build', '--entry', 'screen.xml', '--out', 'build/document.xml')
        root = E.parse('build/document.xml').getroot()
        self.assertEqual('Button', root[-1][0].tag)
        self.assertEqual(4, len({child.tag for child in root[-1]}))
        self.assertEqual(3, len(root.findall('Component')))

    def test_pins_and_namespace_diagnostics(self):
        self.run_cli('init')
        self.write('screen.xml', '<ui:Missing xmlns:ui="urn:relo:registry:relo"/>')
        resolver = cli.Resolver(Path.cwd())
        with self.assertRaisesRegex(ValueError, r'Missing component Missing.*screen.xml:1:1'):
            resolver.assemble(resolver.read(Path('screen.xml')))
        self.write('screen.xml', '<ui:Button xmlns:ui="urn:relo:local:../outside"/>')
        with self.assertRaisesRegex(ValueError, 'Path escapes configured root'):
            resolver.assemble(resolver.read(Path('screen.xml')))
        with self.assertRaisesRegex(ValueError, 'Project pins catalog'):
            cli.Resolver(Path.cwd(), config={'registry': '0.0.0'})

    def test_edits_preserved_and_reviewable(self):
        self.run_cli('init');self.run_cli('add','button')
        file=Path('server/ui/xml/button/Button.xml');file.write_text(file.read_text().replace('px-2.5','px-8'))
        self.assertIn('px-8',self.run_cli('diff','button'))
        self.assertIn('px-8',self.run_cli('update','button','--dry-run'))
        with self.assertRaises(SystemExit):self.run_cli('update','button')
        self.assertIn('px-8',file.read_text())
    def test_local_icons_and_native_names(self):
        self.run_cli('init');self.run_cli('add','input-otp','toast');self.run_cli('icon','add','heart','chart-scatter')
        self.run_cli('check')
        self.assertIn('RcNativeOTP',Path('server/ui/xml/input-otp/InputOTP.xml').read_text())
        self.assertIn('InputOTP',Path('server/ui/xml/input-otp/InputOTP.xml').read_text())
        Path('screen.xml').write_text('<ui:Theme xmlns:ui="urn:relo:local:server/ui"><ui:IconChartScatter/></ui:Theme>')
        self.run_cli('build','--entry','screen.xml','--out','build/document.xml')
        self.assertIn('currentColor',Path('build/document.xml').read_text())
    def test_symlinks_xml_entities_cycles_and_duplicates_rejected(self):
        self.run_cli('init')
        Path('server/ui/escape.xml').symlink_to(self.old/'components/xml/button/Button.xml')
        with self.assertRaises(ValueError):cli.definition_map(Path('server/ui'))
        for xml in ['<!DOCTYPE x [<!ENTITY xx SYSTEM "file:///etc/passwd">]><Text/>','<Text>content</Text>']:
            with self.assertRaises(ValueError):cli.parse_xml(xml)
        with self.assertRaises(ValueError):cli.contained(Path.cwd(),'../outside')
        with self.assertRaises(ValueError):cli.read_json(self.write('bad.json','{"x":1,"x":2}'))
        Path('server/ui/escape.xml').unlink()
        Path('server/ui/a.xml').write_text('<Component name="A" xmlns:ui="urn:relo:local:server/ui"><ui:B/></Component>');Path('server/ui/b.xml').write_text('<Component name="B" xmlns:ui="urn:relo:local:server/ui"><ui:A/></Component>')
        with self.assertRaises(SystemExit):self.run_cli('check')
    def write(self,name,content):p=Path(name);p.parent.mkdir(parents=True,exist_ok=True);p.write_text(content);return p
    def test_icon_updates_preserve_edits_and_show_diff(self):
        self.run_cli('init'); self.run_cli('icon','add','heart')
        file=Path('server/ui/xml/icons/IconHeart.xml')
        file.write_text(file.read_text().replace('strokeWidth=2','strokeWidth=3'))
        self.assertIn('strokeWidth=3',self.run_cli('icon','diff','heart'))
        with self.assertRaises(SystemExit): self.run_cli('icon','update','heart')
        self.assertIn('strokeWidth=3',file.read_text())
        self.run_cli('icon','update','heart','--force')
        self.assertIn('strokeWidth=2',file.read_text())
        self.run_cli('icon','update','heart')

    def test_svg_fails_closed(self):
        base='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">{}</svg>'
        for content in ['<script/>','<use href="https://evil.test"/>','<path d="M0 0L1 1" onclick="alert(1)"/>','<path d="M0 0" transform="scale(2)"/>','<path d="M0 0" fill="url(#paint)"/>','<path d="M0 0L1e999 2"/>']:
            with self.assertRaises(ValueError):import_svg(base.format(content))
        self.assertTrue(import_svg(base.format('<circle cx="12" cy="12" r="10"/>')))

    def test_prune_preserves_multiple_entry_graphs_and_cleans_tracking(self):
        self.run_cli('init'); self.run_cli('add', 'button', 'card', 'dialog')
        self.run_cli('icon', 'add', 'heart', 'x')
        root = Path('server/ui')
        self.write('server/ui/Recipe.xml', '<Component xmlns:ui="urn:relo:local:server/ui" name="Recipe"><ui:Card><ui:CardTitle text="Keep"/></ui:Card></Component>')
        self.write('server/ui/Unused.xml', '<Component name="Unused"><Text text="Unused"/></Component>')
        self.write('a.xml', '<ui:Theme xmlns:ui="urn:relo:local:server/ui"><ui:Recipe/></ui:Theme>')
        self.write('b.xml', '<ui:Button xmlns:ui="urn:relo:local:server/ui"><ui:IconHeart/></ui:Button>')
        edited = root / 'xml/dialog/DialogHeader.xml'
        edited.write_text(edited.read_text().replace('gap-1.5', 'gap-4'))
        with patch('builtins.input', return_value='yes') as prompt:
            out = self.run_cli('prune', '--entry', 'a.xml', '--entry', 'b.xml')
        prompt.assert_called_once()
        self.assertIn('DialogHeader; edited', out)
        self.assertIn('Unused; untracked', out)
        self.assertIn('cached base', out)
        self.assertEqual(set(cli.definition_map(root)), {'Recipe', 'Theme', 'Card', 'CardTitle', 'Button', 'IconHeart'})
        lock = cli.read_json(Path(cli.LOCK))
        self.assertNotIn('dialog', lock['items']); self.assertIn('card', lock['items'])
        self.assertNotIn('xml/icons/IconX.xml', lock['files'])
        self.assertNotIn('xml/dialog/DialogHeader.xml', lock['files'])
        self.assertFalse((root / '.relo-components/bases/xml/dialog/DialogHeader.xml').exists())
        self.assertTrue((root / 'themes/neutral.json').exists()); self.assertTrue((root / 'licenses/LUCIDE.txt').exists())
        self.run_cli('build', '--entry', 'a.xml', '--out', 'build/a.xml')
        self.run_cli('build', '--entry', 'b.xml', '--out', 'build/b.xml')
        with patch('builtins.input') as prompt:
            self.assertIn('No unused', self.run_cli('prune', '--entry', 'a.xml', '--entry', 'b.xml'))
        prompt.assert_not_called()
        self.run_cli('add', 'dialog'); self.run_cli('check')

    def test_prune_preview_cancel_and_eof_do_not_mutate_files(self):
        self.run_cli('init'); self.run_cli('add', 'button')
        self.write('screen.xml', '<ui:Theme xmlns:ui="urn:relo:local:server/ui"><Text text="Hello"/></ui:Theme>')
        before = {p: p.read_bytes() for p in Path('.').rglob('*') if p.is_file()}
        with patch('builtins.input') as prompt:
            out = self.run_cli('prune', '--entry', 'screen.xml', '--dry-run')
        prompt.assert_not_called(); self.assertIn('Button', out)
        for answer in ['n', '', 'y']:
            with patch('builtins.input', return_value=answer):
                self.assertIn('Cancelled', self.run_cli('prune', '--entry', 'screen.xml'))
        for error in [EOFError, KeyboardInterrupt]:
            with patch('builtins.input', side_effect=error):
                self.assertIn('Cancelled', self.run_cli('prune', '--entry', 'screen.xml'))
        self.assertEqual(before, {p: p.read_bytes() for p in Path('.').rglob('*') if p.is_file()})

    def test_prune_keep_retains_dynamic_component_and_dependencies(self):
        self.run_cli('init'); self.run_cli('add', 'button', 'card')
        self.write('server/ui/Dynamic.xml', '<Component xmlns:ui="urn:relo:local:server/ui" name="Dynamic"><ui:Button/></Component>')
        self.write('screen.xml', '<Text text="Hello"/>')
        with patch('builtins.input', return_value='yes'):
            self.run_cli('prune', '--entry', 'screen.xml', '--keep', 'Dynamic')
        self.assertEqual(set(cli.definition_map(Path('server/ui'))), {'Dynamic', 'Button'})

    def test_prune_missing_entries_dependencies_and_cycles_fail_before_prompt(self):
        self.run_cli('init')
        with patch('builtins.input') as prompt:
            with self.assertRaises(SystemExit): self.run_cli('prune')
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'missing.xml')
            for xml in ['<Missing/>', '<UI><Text/><Text/></UI>', '<!DOCTYPE x><Text/>']:
                self.write('screen.xml', xml)
                with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
            self.write('server/ui/A.xml', '<Component name="A" xmlns:ui="urn:relo:local:server/ui"><ui:B/></Component>')
            self.write('server/ui/B.xml', '<Component name="B" xmlns:ui="urn:relo:local:server/ui"><ui:A/></Component>')
            self.write('screen.xml', '<ui:A xmlns:ui="urn:relo:local:server/ui"/>')
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
        prompt.assert_not_called(); self.assertTrue(Path('server/ui/A.xml').exists())

    def test_prune_rechecks_sources_after_confirmation(self):
        self.run_cli('init'); self.run_cli('add', 'button')
        entry = self.write('screen.xml', '<ui:Theme xmlns:ui="urn:relo:local:server/ui"><Text text="Hello"/></ui:Theme>')
        def edit(_):
            entry.write_text('<ui:Theme xmlns:ui="urn:relo:local:server/ui"><ui:Button/></ui:Theme>')
            return 'yes'
        with patch('builtins.input', side_effect=edit):
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
        self.assertTrue(Path('server/ui/xml/button/Button.xml').exists())
        self.assertIn('button', cli.read_json(Path(cli.LOCK))['items'])

    def test_prune_rejects_component_and_cache_symlinks(self):
        self.run_cli('init'); self.run_cli('add', 'button')
        self.write('screen.xml', '<ui:Theme xmlns:ui="urn:relo:local:server/ui"><Text text="Hello"/></ui:Theme>')
        root = Path('server/ui')
        target = self.write('server/ui/raw.txt', '<Component name="Alias"><Text/></Component>')
        alias = root / 'Alias.xml'; alias.symlink_to(target.resolve())
        with patch('builtins.input') as prompt:
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
        prompt.assert_not_called(); self.assertTrue(target.exists()); alias.unlink()
        base = root / '.relo-components/bases/xml/button/Button.xml'; base.unlink()
        base.symlink_to((root / 'xml/button/Button.xml').resolve())
        with patch('builtins.input') as prompt:
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
        prompt.assert_not_called(); self.assertTrue((root / 'xml/button/Button.xml').exists())

    def test_prune_rolls_back_on_lock_write_failure(self):
        self.run_cli('init'); self.run_cli('add', 'button')
        self.write('screen.xml', '<ui:Theme xmlns:ui="urn:relo:local:server/ui"><Text text="Hello"/></ui:Theme>')
        before = {p: p.read_bytes() for p in Path('.').rglob('*') if p.is_file()}
        write = cli.atomic_write
        def fail_lock(path, content):
            if path.name == cli.LOCK: raise OSError('write failed')
            write(path, content)
        with patch('builtins.input', return_value='yes'), patch.object(cli, 'atomic_write', side_effect=fail_lock):
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
        self.assertEqual(before, {p: p.read_bytes() for p in Path('.').rglob('*') if p.is_file()})

    def test_prune_standalone_reads_application_recipes_without_deleting_them(self):
        self.run_cli('init'); self.run_cli('add', 'button', 'card')
        lock_before = Path(cli.LOCK).read_bytes()
        self.write('app/Recipe.xml', '<Component xmlns:ui="urn:relo:local:server/ui" name="Recipe"><ui:Button/></Component>')
        self.write('app/UnusedRecipe.xml', '<Component xmlns:ui="urn:relo:local:server/ui" name="UnusedRecipe"><ui:Card/></Component>')
        self.write('screen.xml', '<Recipe/>')
        with patch('builtins.input', return_value='yes'):
            self.run_cli('prune', '--path', 'server/ui', '--include', 'app', '--entry', 'screen.xml')
        self.assertEqual(set(cli.definition_map(Path('server/ui'))), {'Button'})
        self.assertTrue(Path('app/Recipe.xml').exists()); self.assertTrue(Path('app/UnusedRecipe.xml').exists())
        self.assertEqual(Path(cli.LOCK).read_bytes(), lock_before)
        Path(cli.CONFIG).unlink(); Path(cli.LOCK).unlink()
        with patch('builtins.input') as prompt:
            self.assertIn('No unused', self.run_cli('prune', '--path', 'server/ui', '--include', 'app', '--entry', 'screen.xml'))
        prompt.assert_not_called()

    def test_prune_invalid_include_and_duplicate_exports_fail_before_prompt(self):
        self.run_cli('init'); self.run_cli('add', 'button')
        self.write('screen.xml', '<ui:Button xmlns:ui="urn:relo:local:server/ui"/>')
        with patch('builtins.input') as prompt:
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml', '--include', 'missing')
            self.write('server/ui/duplicate.xml', '<Component name="Button"><Text/></Component>')
            with self.assertRaises(SystemExit): self.run_cli('prune', '--entry', 'screen.xml')
            with self.assertRaises(SystemExit): self.run_cli('prune', '--path', '../outside', '--entry', 'screen.xml')
        prompt.assert_not_called()

if __name__=='__main__':unittest.main()
