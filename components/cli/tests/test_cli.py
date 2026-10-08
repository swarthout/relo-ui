import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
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
        Path('screen.xml').write_text('<RcTheme><RcCard><RcCardTitle text="Hello"/><RcInput label="Name"/></RcCard></RcTheme>')
        self.run_cli('build','--entry','screen.xml','--out','build/document.xml')
        e=E.parse('build/document.xml').getroot()
        self.assertEqual(e.tag,'UI')
        self.assertEqual({c.get('name') for c in e[:-1]},{'RcTheme','RcCard','RcCardTitle','RcInput'})
        theme=Path('server/ui/themes/neutral.json');tokens=json.loads(theme.read_text());tokens['colors']['rc-primary']='#123456';theme.write_text(json.dumps(tokens))
        self.run_cli('build','--entry','screen.xml','--out','build/document.xml')
        self.assertIn('#123456',Path('build/document.xml').read_text())
        self.assertIn('RcCardTitle',json.loads(Path('build/document.xml.origins.json').read_text()))
    def test_edits_preserved_and_reviewable(self):
        self.run_cli('init');self.run_cli('add','button')
        file=Path('server/ui/xml/button/RcButton.xml');file.write_text(file.read_text().replace('px-2.5','px-8'))
        self.assertIn('px-8',self.run_cli('diff','button'))
        self.assertIn('px-8',self.run_cli('update','button','--dry-run'))
        with self.assertRaises(SystemExit):self.run_cli('update','button')
        self.assertIn('px-8',file.read_text())
    def test_prefix_icons_and_native_names(self):
        self.run_cli('init','--prefix','Acme');self.run_cli('add','input-otp','toast');self.run_cli('icon','add','heart','chart-scatter')
        self.run_cli('check')
        self.assertIn('RcNativeOTP',Path('server/ui/xml/input-otp/RcInputOTP.xml').read_text())
        self.assertIn('AcmeInputOTP',Path('server/ui/xml/input-otp/RcInputOTP.xml').read_text())
        Path('screen.xml').write_text('<AcmeTheme><AcmeIconChartScatter/></AcmeTheme>')
        self.run_cli('build','--entry','screen.xml','--out','build/document.xml')
        self.assertIn('currentColor',Path('build/document.xml').read_text())
    def test_symlinks_xml_entities_cycles_and_duplicates_rejected(self):
        self.run_cli('init')
        Path('server/ui/escape.xml').symlink_to(self.old/'components/xml/button/RcButton.xml')
        with self.assertRaises(ValueError):cli.definition_map(Path('server/ui'))
        for xml in ['<!DOCTYPE x [<!ENTITY xx SYSTEM "file:///etc/passwd">]><Text/>','<Text>content</Text>']:
            with self.assertRaises(ValueError):cli.parse_xml(xml)
        with self.assertRaises(ValueError):cli.contained(Path.cwd(),'../outside')
        with self.assertRaises(ValueError):cli.read_json(self.write('bad.json','{"x":1,"x":2}'))
        Path('server/ui/escape.xml').unlink()
        Path('server/ui/a.xml').write_text('<Component name="A"><B/></Component>');Path('server/ui/b.xml').write_text('<Component name="B"><A/></Component>')
        with self.assertRaises(SystemExit):self.run_cli('check')
    def write(self,name,content):p=Path(name);p.write_text(content);return p
    def test_icon_updates_preserve_edits_and_show_diff(self):
        self.run_cli('init'); self.run_cli('icon','add','heart')
        file=Path('server/ui/xml/icons/RcIconHeart.xml')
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

if __name__=='__main__':unittest.main()
