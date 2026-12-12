"""Check the layering: src/ is the headless core, app/ the terminal loop.

src/ must stay testable without a terminal: it never mentions Aukio, never imports Loon's live terminal or a
generated platform file, and never reads the clock. Only app/ may. Product code is Goose only.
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


def main():
    problems = []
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
    print('src/ and tests/ are headless; Aukio and the live terminal appear only in app/.')


if __name__ == '__main__':
    main()
