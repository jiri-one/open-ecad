#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = 'packages/ecad_core/'
TEST_DIRS = ('test/', CORE + 'test/', 'integration_test/', 'test_driver/', 'native/import/tests/')
HEADER = b'// SPDX-License-Identifier: GPL-3.0-or-later AND MIT'


def notice_paths(text):
    section = text.partition('## OpenECraft\n')[2].split('\n## ', 1)[0]
    if not section:
        raise ValueError('Missing OpenECraft section')
    for line in section.splitlines():
        line = line.strip()
        if not line.startswith('|'):
            continue
        cell = line.split('|')[1].strip()
        if cell in {'File', '---'}:
            continue
        base = CORE
        for entry in cell.split(','):
            match = re.fullmatch(r'(?:(app|widget|dart)\s+)?`([^`]+)`', entry.strip(), re.I)
            if not match:
                raise ValueError(f'Invalid OpenECraft file entry: {entry}')
            scope, path = match.groups()
            if scope:
                base = CORE if scope.lower() == 'dart' else ''
            if path.endswith('.rs'):
                yield 'native/import/src/' + path
            else:
                yield path if path.startswith(CORE) else base + path


def source_headers():
    paths = subprocess.check_output(
        ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'], cwd=ROOT)
    for name in paths.decode().split('\0'):
        path = ROOT / name
        if not path.is_file() or path.is_symlink():
            continue
        with path.open('rb') as source:
            line = source.readline(256)
            if line.startswith(b'#!'):
                line = source.readline(256)
            yield name, line.strip()


def notice_errors(text, headers):
    listed = set(notice_paths(text))
    for path in sorted(listed):
        if path not in headers:
            yield f'Missing file: {path}'
        elif not path.startswith(TEST_DIRS) and headers[path] != HEADER:
            yield f'Missing MIT header: {path}'
    for path, header in headers.items():
        if b'SPDX-License-Identifier:' in header and b' AND MIT' in header and path not in listed:
            yield f'Missing OpenECraft notice: {path}'


class NoticeTest(unittest.TestCase):
    def test_repository(self):
        text = (ROOT / 'THIRD_PARTY_NOTICES.md').read_text(encoding='utf-8')
        errors = list(notice_errors(text, dict(source_headers())))
        if errors:
            self.fail('\n'.join(errors))

    def test_missing_header_and_unlisted_source(self):
        text = """## OpenECraft
| `archive.rs` | `src/archive.rs` |
| `lib/src/model.dart`, App `lib/view.dart`, `lib/list.dart` | `lib/other.dart` | Display |
| Dart `packages/ecad_core/test/model_test.dart` | `tests.rs` | Queries |
| Widget `test/removed_test.dart` | `tests.rs` | Preview |
"""
        headers = {
            'native/import/src/archive.rs': HEADER,
            CORE + 'lib/src/model.dart': b'// SPDX-License-Identifier: GPL-3.0-or-later',
            'lib/view.dart': HEADER,
            'lib/list.dart': HEADER,
            'lib/other.dart': HEADER,
            CORE + 'test/model_test.dart': HEADER,
            'test/model_test.dart': HEADER,
        }
        self.assertCountEqual(notice_errors(text, headers), [
            'Missing file: test/removed_test.dart',
            'Missing MIT header: packages/ecad_core/lib/src/model.dart',
            'Missing OpenECraft notice: lib/other.dart',
            'Missing OpenECraft notice: test/model_test.dart',
        ])


if __name__ == '__main__':
    unittest.main()
