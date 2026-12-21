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
    r'(?:\b(?:Text(?:\.rich)?|TextSpan|(?!rpcError)\w*(?:Error|Exception)|'
    r'on\w*(?:Error|Warning|Status|Message|Hint|Feedback)(?:\s*\??\.\s*call)?|'
    r'reportStatus|reportLocalized|_setStatus|showMessage|'
    r'print|debugPrint|(?:stdout|stderr)\.write(?:ln)?)\s*\(|'
    r'\b(?:tooltip|hintText|labelText|helperText|errorText|semanticLabel|title|message|'
    r'label|status|name|text|caption|description|subtitle)\s*(?::|=(?![=>])))')
DISPLAY_FUNCTION = re.compile(
    r'\bString\??\s+(?:get\s+)?\w*(?i:Hint|Message|Label|Caption|Warning|Status|Tooltip|Feedback)\b\s*')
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
SINGLE = re.compile(r'^[A-Z][a-z]+[ .!?:…]*$')
CORE = 'packages/ecad_core/lib/src/'
TECHNICAL = {
    'lib/app/controller.dart': (r"exportComplete\(pdf \? (?:'PDF' : )?", {'PDF', 'SVG'}),
    'lib/app/workspace.dart': (r'title:', {'Open ECAD'}),
    'lib/services/desktop_window.dart': (r'title:', {'Open ECAD'}),
    'lib/app/typography.dart': (r'TextSpan\(\s*text:', {'Ágj'}),
    'lib/app/dialogs.dart': (r'hintText:', {'http://localhost:11434'}),
    'lib/widgets/sheet_filter.dart': (
        r'return', {'$prefix${mm(format.shortSide)} × ${mm(format.longSide)} mm'}),
    'lib/widgets/frame_settings_draft.dart': (r'template.name ==', {'Generic'}),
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
    if path == 'lib/widgets/drawing_cursor_dialog.dart':
        return prefix.rstrip().endswith('label:') and re.fullmatch(r'\$\{[^{}]+\} px', value)
    if path in ('lib/services/project_export.dart', 'lib/services/frame_layout.dart'):
        return (not visible and not ACCENT.search(value)
                and value.startswith(('<', 'font-family="Noto Sans"'))
                and not re.search(r'>[A-Za-z]{2}', value))
    if path == 'lib/services/export_fonts.dart':
        return value.startswith('@font-face{font-family:"Noto Sans";')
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


def visible_strings(source):
    # Hide punctuation in comments and strings without moving source offsets.
    code = TOKEN.sub(lambda m: ('#' if m['quote'] else ' ').ljust(len(m[0])), source)
    scopes = [{}]
    bindings = iter(BINDING.finditer(code))
    binding = next(bindings, None)
    visible = set()
    visited = set()

    def reference(name, position):
        for scope in reversed(scopes):
            if name in scope and scope[name] <= position:
                follow(scope[name])
                break

    def follow(start):
        if start in visited:
            return
        visited.add(start)
        end = expression_end(code, start)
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
                        for name in re.findall(r'\$\{?(\w+)', literal['value']):
                            reference(name, match.start())
            else:
                reference(match[0], match.start())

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
    return visible


def literals(path, source):
    visible = visible_strings(source)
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
                    if nested['value'] and WORD.search(re.sub(SLOT, ' ', nested['value'])):
                        yield source.count('\n', 0, match.start()) + 1, nested['value']
        if (ACCENT.search(value) or (match.start() in visible and WORD.search(text))
                or SINGLE.fullmatch(text.strip()) or PHRASE.search(text)):
            if not technical(path, value, prefix, source[match.end():match.end() + 24],
                             match['raw'], match.start() in visible):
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
