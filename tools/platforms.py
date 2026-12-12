"""Write the generated per-OS platform files with each library's own generator.

Goose has no compile-time platform constant, so a program that uses Loon's terminal and Aukio's backend imports one
generated file per library (`import platform.loon;`, `import platform.aukio;`). Each library ships its own
`tools/gen_platform.goose`; this script fetches the library versions app/main.goose pins and runs those generators
from the fetched packages, so the files always come from the pinned library itself. The chart gallery
(gallery/main.goose) gets its Loon file the same way. The output is git-ignored.

    python tools/platforms.py <linux|macos|windows>
"""

from pathlib import Path
import os
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / 'app' / 'main.goose'
GALLERY = ROOT / 'gallery' / 'main.goose'
PIN = re.compile(r'^import (\w+) from "([^"@]+)@([^"]+)";', re.MULTILINE)


def goose_home():
    home = os.environ.get('GOOSE_HOME')
    if not home:
        raise SystemExit('GOOSE_HOME is not set: run this through Mise')
    return Path(home)


def package_dir(source, ref):
    # Goose keeps a fetched package in $GOOSE_HOME/pkg/<host>/<owner>/<repo>/<ref>; "owner/repo" means GitHub. A ref of
    # 7 to 40 hexadecimal digits is a commit, kept under its first 12 digits, and a branch's slashes become underscores
    # (GitCacheKey in Goose's src/packages.h). Release tags are used as they are; the consumer gate pins full commits.
    parts = source.split('/')
    if len(parts) == 2:
        parts = ['github.com', *parts]
    if re.fullmatch(r'[0-9A-Fa-f]{7,40}', ref):
        ref = ref[:12]
    ref = ref.replace('/', '_').replace('\\', '_')
    return goose_home().joinpath('pkg', *parts, ref)


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ('linux', 'macos', 'windows'):
        raise SystemExit('usage: python tools/platforms.py <linux|macos|windows>')
    system = sys.argv[1]
    pins = {name: (source, ref) for name, source, ref in PIN.findall(MAIN.read_text(encoding='utf-8'))}
    for name in ('loon', 'aukio'):
        if name not in pins:
            raise SystemExit(f'app/main.goose does not pin {name}')
    # A root file without the platform imports, so the pinned packages can be fetched before the files exist.
    bootstrap = ROOT / '.artifacts' / 'platform-fetch.goose'
    bootstrap.parent.mkdir(parents=True, exist_ok=True)
    bootstrap.write_text(''.join(f'import {name} from "{source}@{ref}";\n' for name, (source, ref) in pins.items())
                         + 'fn main() {}\n', encoding='utf-8')
    subprocess.run(['goose', 'fetch', str(bootstrap)], cwd=ROOT, check=True)
    generators = {
        'loon': ['app', 'loon', 'loon.terminal'],
        'aukio': ['app', system],
    }
    for name, arguments in generators.items():
        generator = package_dir(*pins[name]) / 'tools' / 'gen_platform.goose'
        if not generator.is_file():
            raise SystemExit(f'{name} {pins[name][1]} has no tools/gen_platform.goose at {generator}')
        subprocess.run(['goose', 'run', '--offline', str(generator), '--', *arguments], cwd=ROOT, check=True)
    for name in generators:
        print((ROOT / 'app' / 'platform' / f'{name}.goose').read_text(encoding='utf-8').strip().splitlines()[-1])
    # The chart gallery is a program of its own on Loon alone, pinned to the same Loon as the app.
    gallery = {name: (source, ref) for name, source, ref in PIN.findall(GALLERY.read_text(encoding='utf-8'))}
    if gallery.get('loon') != pins['loon']:
        raise SystemExit(f'gallery/main.goose must pin Loon as app/main.goose does: {pins["loon"]}')
    generator = package_dir(*pins['loon']) / 'tools' / 'gen_platform.goose'
    subprocess.run(['goose', 'run', '--offline', str(generator), '--', 'gallery', 'loon', 'loon.terminal'], cwd=ROOT,
                   check=True)


if __name__ == '__main__':
    main()
