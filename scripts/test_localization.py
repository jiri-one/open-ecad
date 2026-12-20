#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
import json
import re
import runpy
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CZECH = 'áčďéěíňóřšťúůýž'
ALLOWED = {
    'PE', 'SIGNAL-A', 'Benchmark move', 'Noto Sans', 'Open ECAD', 'Demo Works',
    'DI 8 x 24 V DC', 'DO 8 x 24 V DC 0.5 A',
    'PDF', 'Ágj', CZECH, *CZECH,
    'connection corner', 'continuation endpoint', 'corner endpoint', 'do vodice',
    'document fields', 'drawing element', 'frame choice', 'frame field', 'frame line',
    'frame margins', 'frame template envelope', 'frame template', 'frame zones',
    'mounting layout', 'path segment', 'title block', 'wire route descriptions',
}
PHRASE = re.compile(r"""(['"])([A-Za-z][A-Za-z0-9.,!?: -]+ [A-Za-z][A-Za-z -]*)\1""")
LABEL = re.compile(r"""(?:\bText\(|\b(?:tooltip|hintText|labelText|semanticLabel|title|message|label):)\s*(['"])([A-Za-z][A-Za-z0-9 -]*)\1""")
ACCENT = re.compile(f'[{CZECH}]', re.IGNORECASE)


class LocalizationTest(unittest.TestCase):
    def test_catalogue_consistency(self):
        generator = runpy.run_path(str(ROOT / 'scripts/generate_messages.py'))
        for name in ('app', 'core', 'symbols'):
            entries = generator['catalogue'](generator['APP' if name == 'app' else 'CORE'], name)
            for key, value in entries['en'].items():
                self.assertNotRegex(value, ACCENT, f'{name}_en.{key}')

    def test_incomplete_translations_are_rejected(self):
        catalogue = runpy.run_path(str(ROOT / 'scripts/generate_messages.py'))['catalogue']
        example = {'count': 'Total: {n}', '@count': {'placeholders': {'n': {'type': 'int'}}}}
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'app_en.arb').write_text(json.dumps({'@@locale': 'en', **example}))
            for invalid in ({}, {'count': ''}, {'count': ' '}, {'count': '{m}'},
                            {'count': '{n}', '@count': {'placeholders': {'n': {'type': 'String'}}}}):
                (root / 'app_cs.arb').write_text(json.dumps({'@@locale': 'cs', **invalid}))
                with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                    catalogue(root, 'app')

    def test_literal_text(self):
        for directory in ('lib', 'packages/ecad_core/lib', 'packages/ecad_core/bin'):
            for path in (ROOT / directory).rglob('*.dart'):
                if 'l10n' in path.parts or path.name == 'ollama_provider.dart':
                    continue
                source = path.read_text(encoding='utf-8')
                for regex in (PHRASE, LABEL):
                    for match in regex.finditer(source):
                        self.assertIn(match[2], ALLOWED, path.relative_to(ROOT))
                for number, line in enumerate(source.splitlines(), 1):
                    if not ACCENT.search(line):
                        continue
                    if path.name == 'assistant_service.dart':
                        for pattern in ('[ií]', '[zž]', '[rř]', '[cč]'):
                            line = line.replace(pattern, '')
                    for token in ALLOWED:
                        line = line.replace(f"'{token}'", '')
                    self.assertNotRegex(line, ACCENT, f'{path.relative_to(ROOT)}:{number}')


if __name__ == '__main__':
    unittest.main()
