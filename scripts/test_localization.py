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
    r'(?:\b(?:Text(?:\.rich)?|TextSpan|SelectableText(?:\.rich)?|RichText|'
    r'(?!rpcError)\w*(?:Error|Exception)|'
    r'on\w*(?:Error|Warning|Status|Message|Hint|Feedback)(?:\s*\??\.\s*call)?|'
    r'reportStatus|reportLocalized|_setStatus|showMessage|'
    r'print|debugPrint|(?:stdout|stderr)\.write(?:ln)?)\s*\(|'
    r'\b(?:tooltip|hint|hintText|labelText|helperText|errorText|semanticLabel|semanticsLabel|'
    r'prefixText|suffixText|barrierLabel|confirmText|cancelText|helpText|title|message|'
    r'label|status|name|text|caption|description|subtitle)\s*(?::|=(?![=>])))')
DISPLAY_FUNCTION = re.compile(
    r'\bString\??\s+(?:get\s+)?\w*(?i:Hint|Message|Label|Caption|Warning|Status|Tooltip|Feedback|'
    r'Title|Description|Summary|Prompt|Help|Error)\b\s*')
FUNCTION_BODY = re.compile(r'\s*(=>|\{)')
RETURN = re.compile(r'\breturn\b')
BINDING = re.compile(
    r'\b(?:const|final|var|String\??)(?:\s+\w+(?:<[\w<>?, ]+>)?\??)?\s+(\w+)\s*=(?![=>])|[{}]')
EXPRESSION = re.compile(
    r'\b(?:json(?:Bool|Decode|Enum|Integer|List|Number|Object|SheetType|String|StringMap)|'
    r'newId|_terminalJson|Process\.run|File)\s*(?P<call>\()|'
    r'(?<=\w)(?P<index>\[)|(?P<argument>(?<=[(,])\s*\w+:)|'
    r'(?P<string>#)|(?P<ref>(?<![\w.])\w+\b)')
PHRASE = re.compile(r'\b[A-Za-z]{2,}[ \t]+[A-Za-z]{2,}\b')
WORD = re.compile(r'[A-Za-z]{2,}')
UNIT = re.compile(r'(?:[cmk]?m[²³]?|kg|[mkM]?(?:A|V|W|Hz|Ω|VA|Ah|Wh)|°C|px)')
SINGLE = re.compile(r'^[A-Z][a-z]+[ .!?:…]*$')
CORE = 'packages/ecad_core/lib/src/'
SHARED = {
    'app': {
        'exportWidthMm': '{width} mm', 'framePitchMm': '{value} mm',
        'cursorPositionReading': 'X {x}  Y {y} {scale}mm',
        'textTool': 'Text', 'model': 'Model: {text}', 'labelImport': 'Import · {value}',
        'xY': 'X {x} · Y {y} · {id}', 'mountingScaleCaption': '{name} · mm · 1:{scale}',
        'singlePoleFilter': '1P', 'twoPoleFilter': '2P', 'threePoleFilter': '3P', 'fourPoleFilter': '4P',
    },
    'core': {'combined': '{first} {next}', 'functionMotor': 'Motor', 'templateBoardLocation': '+DB1'},
    'symbols': {'varistor': 'Varistor'},
}
ENGLISH = re.compile(
    r'(?<!-)\b(?:sheet|device|project|wire|template|select|click|save|cancel|close|press|insert|'
    r'settings|preferences|open|delete|remove|copy|paste|cut|edit|apply|clear|search|replace|show|'
    r'hide|create|add|undo|redo|error|warning|properties|layer|name|file|position|report|drawing|'
    r'width|height|price|step|next|previous|option|unknown|'
    r'the|with|cannot|please|invalid|missing|must|failed)\b', re.I)
CZECH_ASCII = re.compile(
    r'\b(?:zmena|polohy|poloha|zmenit|ulozit|zrusit|nastaveni|otevrit|pridat|odebrat|zavrit|'
    r'pouzit|zobrazit|vybrat|odstranit|smazat|kopirovat|vlozit|chyba|soubor|projekt|projektu|'
    r'vlastnosti|vodic|vrstva|vykaz|predchozi|dalsi|nazev|sirka|vyska|polozku|neznamy|strana)\b', re.I)
OBSOLETE_CS = re.compile(r'razíte?k|rozvaděč|(?:jedno|více)čarov\w*\s+schém\w*', re.I)
PLURAL = re.compile(r'\{(\w+)\s*,\s*plural\s*,')
BRANCH = re.compile(r'\s*(\w+|=\d+)\s*\{')
DECIMAL = re.compile(r'(?<!\.toInt\(\))\.toString\(\s*\)|\.toStringAs(?:Fixed|Precision)\((?!\s*0\s*\))')
FORMATTER = re.compile(r'\b(?:localDecimal|(?:Languages\.)?decimal)\s*\(')
NON_DECIMAL_RECEIVERS = {
    'lib/services/assistant_service.dart': r'\berror$',
    'lib/widgets/continuation_picker.dart': r'\b[ab]\.key$',
    'lib/widgets/findings_panel.dart': r'\bcount\?$',
    CORE + 'drawing_frames.dart': r'\bbuffer$',
}
TECHNICAL = {
    'lib/app/controller.dart': (r"exportComplete\(pdf \? (?:'PDF' : )?", {'PDF', 'SVG'}),
    'lib/app/workspace.dart': (r'title:', {'Open ECAD'}),
    'lib/services/desktop_window.dart': (r'title:', {'Open ECAD'}),
    'lib/app/typography.dart': (r'TextSpan\(\s*text:', {'Ágj'}),
    'lib/app/dialogs.dart': (r'hintText:', {'http://localhost:11434'}),
    'lib/widgets/sheet_filter.dart': (
        r'return', {'$prefix${mm(format.shortSide)} × ${mm(format.longSide)} mm'}),
    'lib/widgets/continuation_editor.dart': (r'SelectableText\(', {
        '{ref} · {page} · {column} · {label} · {device} · {device.short} · {pin}'}),
    'lib/services/export_pdf_objects.dart': (r'stream\.putString\(', {
        ']TJ 3 Tr ${scale.toStringAsFixed(6)} Tz [', ']TJ 100 Tz 0 Tr EMC [',
        ']TJ ${font.name} ${run.size.toStringAsFixed(6)} Tf [', ']TJ EMC ['}),
    'lib/services/export_fonts.dart': (r'static const svgFamily =', {'Noto Sans'}),
    'lib/services/frame_layout.dart': (r'_measure\(', {'Mg'}),
    'lib/services/keyboard_shortcuts.dart': (
        r'(?:if \(\w+\)|LogicalKeyboardKey\.\w+ =>)', {'Ctrl', 'Shift', 'Alt', 'Esc', 'Space', 'PgUp', 'PgDown'}),
    'lib/services/wire_route_description.dart': (r'Expando<_WireRouteDescriptions>\(',
                                                {'wire route descriptions'}),
    'lib/services/project_import.dart': (r'XTypeGroup\(\s*label:', {'PDF'}),
    'lib/services/project_export.dart': (r'creator:', {'Open ECAD'}),
    CORE + 'demo.dart': (r'(?:manufacturer|label):', {'Demo Works', 'PE', 'SIGNAL-A'}),
    CORE + 'sheet_templates.dart': (r'\|\|', {'í', 'ř', 'ť'}),
    CORE + 'iec_power.dart': (r'(?:DeviceKind.freqmeter,|unit[: =]+|\.text\([\d., ]+,)',
                              {'Hz', 'Wh', 'Ah', 'Pmax'}),
    CORE + 'assistant_actions.dart': (r'description:', {
        'Port designation on the active sheet, e.g. -Q1:2, or a continuation label.'}),
    'packages/ecad_core/bin/open_ecad.dart': (r'args.contains\(', {'--json'}),
    # Converter failures carry stable codes; the interface translates them.
    'packages/ecad_core/lib/edz_import.dart': (
        r'(?:EdzImportException\(|\?|:)',
        {'oecad-import.exe', 'oecad-import', 'unavailable', 'limit_exceeded', 'timeout',
         'process_failed', 'unsupported_version', 'invalid_response'}),
}


def technical(path, value, prefix, suffix, raw, visible):
    context, allowed = TECHNICAL.get(path, ('', ()))
    if value in allowed and re.search(context + r'\s*$', prefix):
        return True
    if path == CORE + 'search_text.dart':
        return value in CZECH and re.match(r"\s*:\s*'[a-z]'", suffix)
    if path == 'lib/services/ollama_provider.dart':
        return (not visible and not ACCENT.search(value)
                and prefix.rstrip().endswith('_instructions(String language) =>')
                and 'Use language code $language' in value)
    if path == 'lib/services/assistant_service.dart':
        if raw and re.search(r'(?:RegExp\(|DeviceKind\.\w+:)\s*$', prefix):
            return not ACCENT.search(re.sub(r'\[(?:ií|zž|rř|cč)\]', '', value))
        return value == 'do vodice' and prefix.endswith('normalized.contains(')
    if path == CORE + 'mcp/schemas.dart':
        return re.search(r"Tool\(\s*'[a-z_]+',\s*$", prefix)
    if path == CORE + 'drawing_frames.dart':
        return ((value == 'Generic' and prefix.rstrip().endswith('id: builtinId,\n    name:'))
                or (prefix.rstrip().endswith('text:') and
                    re.fullmatch(r'(?:\{\{[a-zA-Z.]+\}\}|[ :·/])+', value)))
    if path in ('lib/services/project_export.dart', 'lib/services/frame_layout.dart',
                'lib/services/print_resources.dart', 'lib/services/print_composition.dart',
                'lib/services/print_drawing.dart'):
        return (not visible and not ACCENT.search(value)
                and value.lstrip().startswith(('<', 'font-family="Noto Sans"'))
                and not re.search(r'>[A-Za-z]{2}', value))
    return False


def expression_end(code, start, *, group=False):
    depth = 0
    for i in range(start, len(code)):
        char = code[i]
        if not depth and char in ',;)]}':
            return i
        if char in '([{':
            depth += 1
        elif char in ')]}':
            depth -= 1
            if group and not depth:
                return i + 1
    return len(code)


def display_expressions(code):
    for sink in VISIBLE.finditer(code):
        if sink[0].endswith(':') and sink.start() and code[sink.start() - 1] == '.':
            continue
        yield sink.end()
    for function in DISPLAY_FUNCTION.finditer(code):
        start = function.end()
        if code.startswith('(', start):
            start = expression_end(code, start, group=True)
        body = FUNCTION_BODY.match(code, start)
        if not body:
            continue
        if body[1] == '=>':
            yield body.end()
        else:
            end = expression_end(code, body.end() - 1, group=True)
            for result in RETURN.finditer(code, body.end(), end):
                yield result.end()


def plural_branches(value, start):
    branches = set()
    while match := BRANCH.match(value, start):
        if not match[1].startswith('=') and match[1] not in {'zero', 'one', 'two', 'few', 'many', 'other'}:
            raise ValueError(f'Unknown plural branch {match[1]}')
        if match[1] in branches:
            raise ValueError(f'Duplicate plural branch {match[1]}')
        branches.add(match[1])
        start = expression_end(value, match.end() - 1, group=True)
        if not value[match.end():start - 1].strip():
            raise ValueError('Empty plural branch')
    if not value[start:].lstrip().startswith('}'):
        raise ValueError('Malformed plural')
    return branches


def check_translation(name, key, en, cs, parameters):
    if match := OBSOLETE_CS.search(cs):
        raise ValueError(f'Obsolete Czech term: {match[0]}')
    if en.strip() == cs.strip() and SHARED[name].get(key) != en:
        raise ValueError('Untranslated text')
    czech = re.sub(r'\{\w+\}|\bOpen ECAD\b', '', cs)
    if name == 'core' and key == 'cliUsage':
        czech = re.sub(r'\b[Aa]pply\b', '', czech)
        czech = czech.replace('ecad_core:open_ecad report ', '')
    if ENGLISH.search(czech):
        raise ValueError('English text in Czech message')
    if ACCENT.search(en) or CZECH_ASCII.search(re.sub(r'\{\w+\}', '', en)):
        raise ValueError('Czech text in English message')
    for locale, value in [('cs', cs), ('en', en)]:
        for match in PLURAL.finditer(value):
            param = match[1]
            kind = parameters[param]['type']
            if name != 'app' or kind not in ('int', 'num', 'double'):
                raise ValueError(f'Unsupported plural parameter {param}')
            required = {'one', 'other'}
            if locale == 'cs':
                # After "z", all integer totals above one take the genitive plural.
                if param != 'total' or key not in ('pagesReviewedOf', 'inferredSheetTypes'):
                    required.add('few')
                if kind != 'int':
                    required.add('many')
            missing = required - plural_branches(value, match.end())
            if missing:
                raise ValueError(f'{locale}.{param} missing plural branches {sorted(missing)}')


def visible_strings(source):
    # Hide punctuation in comments and strings without moving source offsets.
    code = TOKEN.sub(lambda m: ('#' if m['quote'] else ' ').ljust(len(m[0])), source)
    scopes = [{}]
    bindings = iter(BINDING.finditer(code))
    binding = next(bindings, None)
    visible = set()
    decimals = set()
    visited = set()

    def reference(name, position, formatted):
        for scope in reversed(scopes):
            if name in scope and scope[name] <= position:
                follow(scope[name], formatted)
                break

    def check_numbers(expression, start, end, formatted, offset=0):
        formats = [(m.end(), expression_end(expression, m.end() - 1, group=True))
                   for m in FORMATTER.finditer(expression, start, end)]

        def localised(position):
            return formatted or any(a <= position < b for a, b in formats)

        decimals.update(offset + m.start() for m in DECIMAL.finditer(expression, start, end)
                        if not localised(m.start()))
        return localised

    def follow(start, formatted=False):
        if (start, formatted) in visited:
            return
        visited.add((start, formatted))
        end = expression_end(code, start)
        localised = check_numbers(code, start, end, formatted)
        skip = start
        for match in EXPRESSION.finditer(code, start, end):
            if match.start() < skip:
                continue
            if match['call'] or match['index']:
                skip = expression_end(code, match.end() - 1, group=True)
            elif match['argument']:
                skip = expression_end(code, match.end())
            elif match['string']:
                if (not code[start:match.start()].rstrip().endswith(('==', '!='))
                        and not code[match.end():end].lstrip().startswith(('=>', '==', '!='))):
                    visible.add(match.start())
                    literal = TOKEN.match(source, match.start())
                    if literal and not literal['raw']:
                        for slot in re.finditer(SLOT, literal['value']):
                            part = TOKEN.sub(lambda t: ' ' * len(t[0]), slot[0])
                            local = check_numbers(part, 0, len(part), localised(match.start()),
                                                  literal.start('value') + slot.start())
                            for name in EXPRESSION.finditer(part):
                                if name['ref']:
                                    reference(name['ref'], match.start(), local(name.start()))
            else:
                reference(match[0], match.start(), localised(match.start()))

    for start in sorted(display_expressions(code)):
        while binding and binding.start() < start:
            if binding[0] == '{':
                scopes.append({})
            elif binding[0] == '}':
                scopes.pop()
            else:
                scopes[-1][binding[1]] = binding.end()
            binding = next(bindings, None)
        follow(start)
    return visible, decimals


def literals(path, source):
    visible, decimals = visible_strings(source)
    for start in sorted(decimals):
        if (path in NON_DECIMAL_RECEIVERS and source.startswith('.toString()', start)
                and re.search(NON_DECIMAL_RECEIVERS[path], source[:start])):
            continue
        yield source.count('\n', 0, start) + 1, 'unformatted decimal'
    for match in TOKEN.finditer(source):
        value = match['value']
        if not value:
            continue
        prefix = source[max(0, match.start() - 180):match.start()]
        if re.search(r'\b(?:import|export|part)\s*$', prefix):
            continue
        text = value if match['raw'] else re.sub(SLOT, ' ', value)
        if match.start() in visible and not match['raw']:
            for slot in re.finditer(SLOT, value):
                for nested in TOKEN.finditer(slot[0]):
                    nested_text = re.sub(SLOT, ' ', nested['value'] or '').strip()
                    if WORD.search(nested_text) and not UNIT.fullmatch(nested_text):
                        yield source.count('\n', 0, match.start()) + 1, nested['value']
        if UNIT.fullmatch(text.strip()):
            continue
        if (ACCENT.search(value) or (match.start() in visible and WORD.search(text))
                or SINGLE.fullmatch(text.strip()) or PHRASE.search(text)):
            if not technical(path, value, prefix, source[match.end():match.end() + 24],
                             match['raw'], match.start() in visible):
                yield source.count('\n', 0, match.start()) + 1, value


class LocalizationTest(unittest.TestCase):
    def test_czech_documentation_terms(self):
        for path in ('README.cs.md', 'docs/architecture.md', 'docs/cabinet-layout.md',
                     'docs/pdf-import.md', 'docs/testing.md', 'docs/windows-native-build.md'):
            with self.subTest(path=path):
                text = (ROOT / path).read_text(encoding='utf-8')
                self.assertEqual(OBSOLETE_CS.findall(text), [])

    def test_catalogue_consistency(self):
        generator = runpy.run_path(str(ROOT / 'scripts/generate_messages.py'))
        for name in ('app', 'core', 'symbols'):
            directory = generator['APP' if name == 'app' else 'CORE']
            entries = generator['catalogue'](directory, name)
            meta = json.loads((directory / f'{name}_en.arb').read_text(encoding='utf-8'))
            for key, value in entries['en'].items():
                params = meta.get('@' + key, {}).get('placeholders', {})
                with self.subTest(catalogue=name, key=key):
                    check_translation(name, key, value, entries['cs'][key], params)

    def test_bad_catalogue_values(self):
        for en, cs in (
            ('Title block fields', 'Pole razítka'),
            ('Cabinet layout', 'Výstavba ROZVADĚČE'),
            ('Single-line diagram', 'Jednočarové schéma'),
            ('Multi-line diagram', 'Vícečarové schéma'),
            ('Save', 'Save'),
            ('Save project', 'Uložit project'),
            ('Show settings', 'Zobrazit settings'),
            ('Zmena polohy', 'Změna polohy'),
            ('Change polohy', 'Změnit polohu'),
            ('Změnit polohu', 'Změna polohy'),
            ('{n} items', '{n, plural, one{1 kus} other{{n} kusů}}'),
            ('{n} items', '{n, plural, one{1 kus} few{{n} kusy} other{{n} kusů}}'),
            ('{n, plural, other{{n} items}}', 'Počet položek: {n}'),
            ('{n} items', '{n, plural, one{} few{2} many{3} other{4}}'),
            ('{n} items', '{n, plural, one{1} one{1} few{2} many{3} other{4}}'),
            ('{n} items', '{n, plural, one{1} few{2} many{3} other{4}'),
        ):
            with self.subTest(en=en, cs=cs), self.assertRaises(ValueError):
                check_translation('app', 'test', en, cs, {'n': {'type': 'num'}})

    def test_plural_categories_and_shared_terms(self):
        types = {'n': {'type': 'int'}}
        cs = '{n, plural, =0{Nic} one{1 kus} few{{n} kusy} other{{n} kusů}}'
        en = '{n, plural, one{1 piece} other{{n} pieces}}'
        check_translation('app', 'test', en, cs, types)
        for bad_en, bad_cs in ((en, cs.replace('other{', 'blah{{n} kusů} other{')),
                               (en.replace('other{', 'unknown{bad} other{'), cs)):
            with self.subTest(en=bad_en, cs=bad_cs), self.assertRaisesRegex(ValueError, 'Unknown plural'):
                check_translation('app', 'test', bad_en, bad_cs, types)
        check_translation('app', 'test', 'Open ECAD settings', 'Nastavení Open ECAD', {})
        check_translation('app', 'test', 'Save {settings} as PDF', 'Uložit {settings} jako PDF', {})
        check_translation('app', 'textTool', 'Text', 'Text', {})

    def test_field_affixes_and_units(self):
        path = 'lib/widgets/editor.dart'
        for name in ('suffixText', 'prefixText'):
            with self.subTest(name=name):
                self.assertEqual(list(literals(path, f"InputDecoration({name}: 'metres')")),
                                 [(1, 'metres')])
                self.assertEqual(list(literals(path, f"InputDecoration({name}: 'mm²')")), [])
        self.assertEqual(list(literals(path, "Text('kg')")), [])
        self.assertTrue(list(literals(path, "Text('Mass in kg')")))
        self.assertEqual(list(literals(path, "Text('${localDecimal(value.toStringAsFixed(2))} mm²')")), [])
        self.assertEqual(list(literals(path, """Text("${area ? 'mm²' : 'mm'}")""")), [])
        self.assertEqual(list(literals(path, "Text('${value.toStringAsFixed(2)} mm²')")),
                         [(1, 'unformatted decimal')])

    def test_number_conversion_in_translations_and_interpolation(self):
        path = 'lib/widgets/editor.dart'
        for source in (
            'double value = 12.5; Text(l10n.exportWidthMm(value.toString()))',
            'Text(l10n.exportWidthMm(value.toString()))',
            "Text('${decimal(1) + raw.toStringAsFixed(2)}')",
            "Text('${raw.toString() + decimal(1)}')",
            "final n = raw.toStringAsFixed(2); Text('${decimal(1) + n}')",
        ):
            with self.subTest(source=source):
                self.assertEqual(list(literals(path, source)), [(1, 'unformatted decimal')])
        for source in (
            'Text(l10n.exportWidthMm(localDecimal(value.toString())))',
            'Text(value.toInt().toString())',
            "Text('${decimal(1) + localDecimal(raw.toStringAsFixed(2))}')",
            "final n = raw.toString(); Text('${decimal(1) + localDecimal(n)}')",
        ):
            with self.subTest(source=source):
                self.assertEqual(list(literals(path, source)), [])

    def test_display_numbers_and_provider_errors(self):
        for source in ("Text(value.toStringAsFixed(1))", "Text('${x.toStringAsFixed(2)}')",
                       "final x = data.toStringAsFixed(3); Text(x)",
                       "SelectableText('retry')", "Semantics(hint: 'close')",
                       "showDialog(barrierLabel: 'cancel')", "String get dialogTitle => 'open';",
                       "throw FormatException('Unknown response');"):
            with self.subTest(source=source):
                self.assertTrue(list(literals('lib/services/ollama_provider.dart', source)))
        for source in ("Text(localDecimal(value.toStringAsFixed(1)))",
                       "Text(decimal(double.parse(width.toStringAsFixed(6))))",
                       "final x = data.toStringAsFixed(2); Text(localDecimal(x))",
                       "Text('${localDecimal(x.toStringAsFixed(2))}')",
                       "Text(value.toStringAsFixed(0))"):
            with self.subTest(source=source):
                self.assertEqual(list(literals('lib/widgets/editor.dart', source)), [])
        both = "final n = v.toStringAsFixed(1); Text(localDecimal(n)); Text(n);"
        self.assertEqual(list(literals('lib/widgets/editor.dart', both)), [(1, 'unformatted decimal')])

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

    def test_expressions_and_local_bindings(self):
        for source, expected in (
            ("Text(labels['id'] ?? 'fallback')", ['fallback']),
            ("Text(ok ? left : 'right')", ['right']),
            ("final left = 'left'; Text(ok ? left:'right')", ['left', 'right']),
            ("Text(ok ? 'retry' : 'close')", ['retry', 'close']),
            ("TextSpan(text: ok ? 'ready' : 'failed')", ['ready', 'failed']),
            ("const copy = 'hotovo'; Text(copy)", ['hotovo']),
            ("Text(['save', 'discard'].first)", ['save', 'discard']),
            ("final labels = ['save', 'discard']; Text(labels.first)", ['save', 'discard']),
            ("const choices = ['retry', 'close']; Text(choices[0])", ['retry', 'close']),
            ("final copy = 'hotovo'; Text('$copy')", ['hotovo']),
            ("String x = 'ready'; final y = x; Text(y)", ['ready']),
            ("void a() { const x = 'db'; } void b() { var x = 'copy'; Text(x); }", ['copy']),
            ("Text('save-now', key: ValueKey('widget'))", ['save-now']),
        ):
            with self.subTest(source=source):
                found = list(literals('lib/app/workspace.dart', source))
                self.assertEqual([value for _, value in found], expected)

    def test_routing_hints_and_callbacks(self):
        path = 'lib/editor/schematic_canvas.dart'
        source = (ROOT / path).read_text()
        for key, text in [('moveUnverifiedRoute', 'unverified!'),
                          ('ambiguousWireWarning', 'ambiguous!')]:
            with self.subTest(key=key):
                token = 'l10n.' + key
                self.assertIn(token, source)
                changed = source.replace(token, repr(text), 1)
                self.assertEqual([v for _, v in literals(path, changed)], [text])
        for source, expected in (
            ("String _moveHint(M m) { return [if (m.ok) 'ok!', 'wait'].join(' '); }",
             ['ok!', 'wait']),
            ("String? get dropWarning => slow ? 'delayed' : null;", ['delayed']),
            ("String dragLabel() { final msg = 'drag'; return msg; }", ['drag']),
            ("widget.onMoveError?.call(() => busy ? 'busy' : 'failed');", ['busy', 'failed']),
            ("final msg = 'blocked'; onWarning.call(msg);", ['blocked']),
            ("onStatus('open');", ['open']),
            ("String routeId() { return 'wire'; } onChanged?.call('wire');", []),
        ):
            with self.subTest(source=source):
                self.assertEqual([v for _, v in literals(path, source)], expected)

    def test_literal_text(self):
        paths = list((ROOT / 'packages/ecad_core/bin').glob('open_ecad.dart'))
        for directory in ('lib', 'packages/ecad_core/lib'):
            paths.extend((ROOT / directory).rglob('*.dart'))
        violations = []
        for path in paths:
            relative = path.relative_to(ROOT).as_posix()
            if (relative.startswith('lib/l10n/generated/')
                    or relative == CORE + 'l10n/messages.g.dart'):
                continue
            for line, value in literals(relative, path.read_text(encoding='utf-8')):
                violations.append(f'{relative}:{line} {value!r}')
        self.assertFalse(violations, '\n'.join(violations))


if __name__ == '__main__':
    unittest.main()
