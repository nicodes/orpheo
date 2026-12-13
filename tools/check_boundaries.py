"""Check the layering: src/ is the headless core, app/ the terminal loop.

src/ must stay testable without a terminal: it never mentions Aukio, never imports Loon's live terminal or a
generated platform file, and never reads the clock. Only app/ may. That holds in every folder under src/ (the panels in
src/panels/, the chart painters in src/charts/) as much as at its top. The product never asks which operating system
it runs on, except in the one documented place in app/session.goose. Every panel file is imported by orpheo.goose,
so a panel cannot be left out of the build. Product code is Goose only.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
HEADLESS = ('src', 'tests')
RULES = (
    (re.compile(r'\baukio', re.IGNORECASE), 'mentions Aukio; only app/ may use it'),
    (re.compile(r'^\s*import\s+(loon\.terminal|platform\.)', re.MULTILINE), 'imports the live terminal or a platform file'),
    (re.compile(r'\b(clock_ns|time_ns|sleep_ms)\s*\('), 'reads the clock or sleeps'),
)


OS_BRANCH = re.compile(r'Windows_NT|env\(\s*"OS"|\bos_name\b|\bplatform_name\b')
OS_EXCEPTION = 'app/session.goose'


def main():
    problems = []
    for folder in ('src', 'app'):
        for path in sorted((ROOT / folder).rglob('*.goose')):
            relative = path.relative_to(ROOT).as_posix()
            if 'platform' in path.relative_to(ROOT).parts or relative == OS_EXCEPTION:
                continue
            if OS_BRANCH.search(path.read_text(encoding='utf-8')):
                problems.append(f'{relative} branches on the operating system; only {OS_EXCEPTION} may')
    imports = (ROOT / 'orpheo.goose').read_text(encoding='utf-8')
    for path in sorted((ROOT / 'src/panels').glob('*.goose')):
        if f'import .src.panels.{path.stem};' not in imports:
            problems.append(f'{path.relative_to(ROOT).as_posix()} is not imported by orpheo.goose')
    for folder in HEADLESS:
        for path in sorted((ROOT / folder).rglob('*.goose')):
            if 'platform' in path.relative_to(ROOT).parts:
                continue
            text = path.read_text(encoding='utf-8')
            for pattern, message in RULES:
                if pattern.search(text):
                    problems.append(f'{path.relative_to(ROOT).as_posix()} {message}')
    for path in sorted(ROOT.rglob('*')):
        relative = path.relative_to(ROOT)
        if relative.parts[0] in ('.git', '.artifacts') or '__pycache__' in relative.parts or not path.is_file():
            continue
        if path.suffix in ('.c', '.h', '.cc', '.cpp', '.hpp', '.m', '.mm', '.rs', '.zig'):
            problems.append(f'{relative.as_posix()} is not Goose; the product is Goose only')
    if problems:
        sys.exit('\n'.join(problems))
    print('src/ (with src/panels/, src/charts/ and src/cdp/) and tests/ are headless; Aukio and the live terminal appear only in '
          'app/, and only app/session.goose tells the operating systems apart.')


if __name__ == '__main__':
    main()
