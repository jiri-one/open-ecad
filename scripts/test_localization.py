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
ACCENT = re.compile(f'[{CZECH}]', re.IGNORECASE)
SLOT = r'\$\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\}|\$\w+'
TOKEN = re.compile(
    r'''//[^\n]*|/\*.*?\*/|(?P<raw>\br)?(?P<quote>'{3}|"{3}|'|")'''
    r'''(?P<value>(?:\\.|''' + SLOT + r'''|(?!(?P=quote)).)*?)(?P=quote)''', re.S)
VISIBLE = re.compile(
    r'(?:\b(?:Text(?:\.rich)?|TextSpan|\w*(?:Error|Exception)|reportStatus|showMessage|'
    r'print|debugPrint|(?:stdout|stderr)\.write(?:ln)?)\s*\(|'
    r'\b(?:tooltip|hintText|labelText|helperText|errorText|semanticLabel|title|message|'
    r'label|status|name|text|caption|description|subtitle)\s*[:=])'
    r'\s*(?:[\w.]+\s*\(\s*)*$')
PHRASE = re.compile(r'\b[A-Za-z]{2,}[ \t]+[A-Za-z]{2,}\b')
WORD = re.compile(r'[A-Za-z]{2,}')
SINGLE = re.compile(r'^[A-Z][a-z]+[ .!?:…]*$')
CORE = 'packages/ecad_core/lib/src/'
TECHNICAL = {
    'lib/app/workspace.dart': (r'title:', {'Open ECAD'}),
    'lib/services/desktop_window.dart': (r'title:', {'Open ECAD'}),
    'lib/app/typography.dart': (r'TextSpan\(\s*text:', {'Ágj'}),
    'lib/app/dialogs.dart': (r'hintText:', {'http://localhost:11434'}),
    'lib/widgets/continuation_picker.dart': (r'const accents =', {CZECH}),
    'lib/widgets/frame_settings_draft.dart': (r'template.name ==', {'Generic'}),
    'lib/services/frame_layout.dart': (r'_measure\(', {'Mg'}),
    'lib/services/keyboard_shortcuts.dart': (
        r'(?:if \(\w+\)|LogicalKeyboardKey\.\w+ =>)', {'Ctrl', 'Shift', 'Alt', 'Esc', 'Space'}),
    'lib/services/wire_route_description.dart': (r'Expando<_WireRouteDescriptions>\(',
                                                {'wire route descriptions'}),
    'lib/services/project_import.dart': (r'XTypeGroup\(\s*label:', {'PDF'}),
    'lib/services/project_export.dart': (r'creator:', {'Open ECAD'}),
    CORE + 'demo.dart': (r'(?:manufacturer|label):', {'Demo Works', 'PE', 'SIGNAL-A'}),
    CORE + 'sheet_templates.dart': (r'\|\|', {'í', 'ř', 'ť'}),
    CORE + 'domain.dart': (r'jsonObject\(\s*value,', {'Article', 'Component', 'Device', 'Procurement'}),
    CORE + 'iec_power.dart': (r'(?:DeviceKind.freqmeter,|unit[: =]+|\.text\([\d., ]+,)',
                              {'Hz', 'Wh', 'Ah', 'Pmax'}),
    CORE + 'assistant_actions.dart': (r'description:', {
        'Port designation on the active sheet, e.g. -Q1:2, or a continuation label.'}),
    'packages/ecad_core/bin/open_ecad.dart': (r'args.contains\(', {'--json'}),
}


def technical(path, value, prefix, suffix, raw):
    context, allowed = TECHNICAL.get(path, ('', ()))
    if value in allowed and re.search(context + r'\s*$', prefix):
        return True
    if path == 'lib/widgets/sheet_types.dart':
        return value in CZECH and re.match(r"\s*:\s*'[a-z]'", suffix)
    if path == 'lib/services/assistant_service.dart':
        if raw and re.search(r'(?:RegExp\(|DeviceKind\.\w+:)\s*$', prefix):
            return not ACCENT.search(re.sub(r'\[(?:ií|zž|rř|cč)\]', '', value))
        return ((value == CZECH and prefix.rstrip().endswith('const accented ='))
                or (value == 'do vodice' and prefix.endswith('normalized.contains(')))
    if path == CORE + 'mcp/schemas.dart':
        return re.search(r"Tool\(\s*'[a-z_]+',\s*$", prefix)
    if path == CORE + 'drawing_frames.dart':
        return ((value == 'Generic' and prefix.rstrip().endswith('id: builtinId,\n    name:'))
                or (prefix.rstrip().endswith('text:') and
                    re.fullmatch(r'(?:\{\{[a-zA-Z.]+\}\}|[ :·/])+', value)))
    if path == 'lib/widgets/drawing_cursor_dialog.dart':
        return prefix.rstrip().endswith('label:') and re.fullmatch(r'\$\{[^{}]+\} px', value)
    if path in ('lib/services/project_export.dart', 'lib/services/frame_layout.dart'):
        return (not VISIBLE.search(prefix) and not ACCENT.search(value)
                and value.startswith(('<', 'font-family="Noto Sans"'))
                and not re.search(r'>[A-Za-z]{2}', value))
    if path == 'lib/services/export_fonts.dart':
        return value.startswith('@font-face{font-family:"Noto Sans";')
    return False


def literals(path, source):
    for match in TOKEN.finditer(source):
        value = match['value']
        if not value:
            continue
        prefix = source[max(0, match.start() - 180):match.start()]
        if re.search(r'\b(?:import|export|part)\s*$', prefix):
            continue
        text = value if match['raw'] else re.sub(SLOT, ' ', value)
        if VISIBLE.search(prefix) and not match['raw']:
            for slot in re.finditer(SLOT, value):
                for nested in TOKEN.finditer(slot[0]):
                    if nested['value'] and WORD.search(re.sub(SLOT, ' ', nested['value'])):
                        yield source.count('\n', 0, match.start()) + 1, nested['value']
        if (ACCENT.search(value) or (VISIBLE.search(prefix) and WORD.search(text))
                or SINGLE.fullmatch(text.strip()) or PHRASE.search(text)):
            if not technical(path, value, prefix, source[match.end():match.end() + 24], match['raw']):
                yield source.count('\n', 0, match.start()) + 1, value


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

    def test_visible_literals_are_rejected(self):
        for source in (
            "Text('frame template')", "Text('Save!')", "tooltip: format('Unknown')",
            "throw StateError('Could not open ${file.path}.');",
            "status = 'Neni mozne ulozit: ${error}';", "final name = 'Unsaved';",
            "status = 'Uloženo';", "Text('Save project')", "Text(r'Save!')",
            "Text(\n  'Save'\n)", "Text('Open ECAD')", "Text('Generic')",
            """Text("${active ? 'Save' : 'Cancel'}")""",
            "Text('Save ${project.name}?')", "Text('''Save now!''')",
        ):
            with self.subTest(source=source):
                self.assertTrue(list(literals('lib/app/workspace.dart', source)))

    def test_literal_text(self):
        paths = list((ROOT / 'packages/ecad_core/bin').glob('open_ecad.dart'))
        for directory in ('lib', 'packages/ecad_core/lib'):
            paths.extend((ROOT / directory).rglob('*.dart'))
        violations = []
        for path in paths:
            relative = path.relative_to(ROOT).as_posix()
            if (relative.startswith('lib/l10n/generated/')
                    or relative in (CORE + 'l10n/messages.g.dart', 'lib/services/ollama_provider.dart')):
                continue
            for line, value in literals(relative, path.read_text(encoding='utf-8')):
                violations.append(f'{relative}:{line} {value!r}')
        self.assertFalse(violations, '\n'.join(violations))


if __name__ == '__main__':
    unittest.main()
