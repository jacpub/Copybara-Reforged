"""Offline release checks; never upload, tag or read credentials."""
import importlib.util
import json
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = '1.1.2-reforged-dev.6'
spec = importlib.util.spec_from_file_location('package_beta', ROOT / 'tools/package_beta.py')
package = importlib.util.module_from_spec(spec)
spec.loader.exec_module(package)


class ReleaseChecks(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / 'source'
        shutil.copytree(ROOT / 'Copybara', self.root / 'Copybara')
        shutil.copy2(ROOT / 'NOTICE.txt', self.root / 'NOTICE.txt')
        notes = self.root / 'docs/releases'
        notes.mkdir(parents=True)
        shutil.copy2(ROOT / f'docs/releases/{VERSION}.md', notes / f'{VERSION}.md')
        self.out = Path(self.temp.name) / 'output'

    def build(self):
        return package.build(self.root, VERSION, self.out)

    def test_real_package_and_repeatability(self):
        before = (self.root / 'Copybara/Copybara.lua').read_bytes()
        result = self.build()
        archive = self.out / f'Copybara-Reforged-{VERSION}-Retail.zip'
        first = archive.read_bytes()
        self.assertEqual(result, self.build())
        other = self.out.parent / 'second'
        package.build(self.root, VERSION, other)
        self.assertEqual(first, (other / archive.name).read_bytes())
        self.assertEqual(before, (self.root / 'Copybara/Copybara.lua').read_bytes())
        with zipfile.ZipFile(archive) as z:
            self.assertIsNone(z.testzip())
            self.assertEqual(len(z.namelist()), 80)
            self.assertIn('Copybara/Media/copybara-reforged-tray.tga', z.namelist())
            self.assertTrue(all(n.startswith('Copybara/') for n in z.namelist()))
            self.assertNotIn('Copybara/Copybara_Vanilla.toc', z.namelist())
            self.assertNotIn('Copybara/Copybara_Wrath.toc', z.namelist())
            self.assertEqual(z.read('Copybara/NOTICE.txt'), (self.root / 'NOTICE.txt').read_bytes())
            self.assertEqual(z.read('Copybara/CHANGELOG.md'), (self.root / 'Copybara/CHANGELOG.md').read_bytes())
        cf = json.loads((self.out / 'curseforge-metadata.json').read_text())
        wago = json.loads((self.out / 'wago-metadata.json').read_text())
        self.assertEqual(cf['releaseType'], 'beta')
        self.assertEqual(cf['gameVersionNames'], ['12.1.5'])
        self.assertNotIn('relations', cf)
        self.assertEqual(wago['supported_retail_patch'], '12.1.5')
        self.assertNotIn('supported_forever_patch', wago)

    def test_shared_toc_keeps_both_client_declarations_without_relabeling_retail_metadata(self):
        self.build()
        archive = self.out / f'Copybara-Reforged-{VERSION}-Retail.zip'
        with zipfile.ZipFile(archive) as z:
            toc = z.read('Copybara/Copybara.toc').decode('utf-8')
            interface = re.findall(r'^## Interface: ([^\r\n]+)', toc, re.M)
            self.assertEqual(interface, ['120105, 16001'])
        cf = json.loads((self.out / 'curseforge-metadata.json').read_text())
        wago = json.loads((self.out / 'wago-metadata.json').read_text())
        self.assertEqual(cf['gameVersionNames'], ['12.1.5'])
        self.assertNotIn('supported_forever_patch', wago)

    def test_unknown_or_duplicate_client_interfaces_still_reject(self):
        toc = self.root / 'Copybara/Copybara.toc'
        original = toc.read_text(encoding='utf-8')
        for value in ('16001', '120105, 16001, 11509', '120105, 16001, 16001',
                      '120105, invalid', '160001', '120107, 16001'):
            with self.subTest(interface=value):
                toc.write_text(re.sub(r'^## Interface: [^\r\n]+', '## Interface: '+value,
                                      original, flags=re.M), encoding='utf-8')
                with self.assertRaises(ValueError): self.build()

    def test_reject_versions(self):
        for version in ('../bad', '1.2.3', '1.2.3-beta.1', '1.1.2-;echo bad'):
            with self.subTest(version=version), self.assertRaises(ValueError):
                package.build(self.root, version, self.out)
        self.assertFalse(self.out.exists())

    def test_missing_load_file(self):
        (self.root / 'Copybara/SettingsUI.lua').unlink()
        with self.assertRaisesRegex(ValueError, 'load reference'):
            self.build()

    def test_xml_load_escape(self):
        xml = self.root / 'Copybara/External/EmbeddedLibs/LibSerialize/lib.xml'
        xml.write_text('<Ui><Script file="../../../../../outside.lua"/></Ui>')
        with self.assertRaisesRegex(ValueError, 'load reference'):
            self.build()

    def test_missing_notice(self):
        (self.root / 'NOTICE.txt').unlink()
        with self.assertRaises(ValueError):
            self.build()

    def test_missing_metadata_icon(self):
        (self.root / 'Copybara/Media/copybara-reforged-tray.tga').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing packaged IconTexture'):
            self.build()

    def test_game_texture_format(self):
        import struct
        raw = (self.root / 'Copybara/Media/copybara-reforged-tray.tga').read_bytes()
        self.assertEqual((raw[2], raw[16], raw[17]), (2, 32, 8))
        self.assertEqual(struct.unpack_from('<HH', raw, 12), (64, 64))
        self.assertEqual(len(raw), 18 + 64 * 64 * 4)
        self.assertEqual(raw[21], 0)  # bottom-left alpha

    def test_notes_mismatch(self):
        (self.root / f'docs/releases/{VERSION}.md').write_text('# Wrong version')
        with self.assertRaisesRegex(ValueError, 'notes/version'):
            self.build()

    def test_unreviewed_client(self):
        toc = self.root / 'Copybara/Copybara.toc'
        toc.write_text(toc.read_text(encoding='utf-8').replace('120105', '16001'), encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'Retail interface'):
            self.build()

    def test_unexpected_artifact(self):
        (self.root / 'Copybara/secret.env').write_text('not a credential')
        with self.assertRaisesRegex(ValueError, 'Unexpected packaged file'):
            self.build()

    def test_link_rejection(self):
        target = self.root / 'Copybara/SettingsUI.lua'
        original = Path.is_symlink
        with patch.object(Path, 'is_symlink', lambda p: p == target or original(p)):
            with self.assertRaisesRegex(ValueError, 'Linked source'):
                self.build()

    def test_duplicate_inventory(self):
        original = Path.rglob
        def duplicate(p, pattern):
            entries = list(original(p, pattern))
            return iter(entries + [p / 'SettingsUI.lua'])
        with patch.object(Path, 'rglob', duplicate):
            with self.assertRaisesRegex(ValueError, 'Duplicate/case-colliding'):
                self.build()

    def test_portable_paths(self):
        for name in ('../outside', '/absolute', 'Copybara/CON.txt', 'Copybara/a:',
                     'Copybara/a\\b', 'Copybara/trailing.', 'Copybara/a\x01'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                package.portable(name)

    def test_output_not_in_source(self):
        with self.assertRaisesRegex(ValueError, 'Output cannot'):
            package.build(self.root, VERSION, self.root / 'Copybara/build')

    def test_refuse_different_existing_output(self):
        self.build()
        archive = self.out / f'Copybara-Reforged-{VERSION}-Retail.zip'
        archive.write_bytes(b'keep this')
        with self.assertRaisesRegex(ValueError, 'Refusing different existing output'):
            self.build()
        self.assertEqual(archive.read_bytes(), b'keep this')

    def test_publication_guard(self):
        # Simulate Git answers only: no real tag or repository mutation.
        for branch, dirty, tag, accepted in (
            ('main', '', 'abc', True), ('other', '', 'abc', False),
            ('main', ' M file', 'abc', False), ('main', '', 'old', False),
        ):
            answers = iter((branch, dirty, 'abc', tag))
            with self.subTest(branch=branch, dirty=dirty, tag=tag), patch.object(
                    subprocess, 'check_output', side_effect=lambda *a, **k: next(answers)):
                if accepted:
                    self.assertEqual(package.publication_guard(self.root, VERSION), 'abc')
                else:
                    with self.assertRaises(ValueError):
                        package.publication_guard(self.root, VERSION)
        with patch.object(subprocess, 'check_output', side_effect=subprocess.CalledProcessError(1, ['git'])):
            with self.assertRaises(subprocess.CalledProcessError):
                package.publication_guard(self.root, VERSION)


if __name__ == '__main__':
    unittest.main()
