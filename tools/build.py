"""Build the native Orpheo executable into .artifacts/build and check that it runs."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / '.artifacts'
OUTPUT = ARTIFACTS / 'build'
BINARY = 'orpheo.exe' if os.name == 'nt' else 'orpheo'


def version():
    match = re.search(r'^const VERSION = "(\d+\.\d+\.\d+)";$', (ROOT / 'src/version.goose').read_text(encoding='utf-8'),
                      re.MULTILINE)
    if not match:
        raise SystemExit('src/version.goose has no VERSION')
    return match[1]


def main():
    ARTIFACTS.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='build-', dir=ARTIFACTS) as scratch:
        binary = Path(scratch) / BINARY
        subprocess.run(['goose', 'build', '--offline', 'app/main.goose', '-o', str(binary)], cwd=ROOT, check=True)
        # --version and --help need no terminal.
        actual = subprocess.check_output([str(binary), '--version'], text=True, stdin=subprocess.DEVNULL).strip()
        if actual != f'orpheo {version()}':
            raise SystemExit(f'the build reports {actual!r}, expected orpheo {version()}')
        if 'orpheo [DIR]' not in subprocess.check_output([str(binary), '--help'], text=True, encoding='utf-8',
                                                          stdin=subprocess.DEVNULL):
            raise SystemExit('orpheo --help does not describe the command line')
        OUTPUT.mkdir(exist_ok=True)
        shutil.copy2(binary, OUTPUT / BINARY)
    print(f'Orpheo {version()}: {OUTPUT / BINARY}')


if __name__ == '__main__':
    main()
