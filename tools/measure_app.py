"""Build the app's screen measurement optimized and print what its screens cost while a file plays.

    python tools/measure_app.py [frames]

Builds tools/measure_app.goose with `goose build` into .artifacts/measure and runs it: the File (deck and stage), Pattern
and Workspace screens at 160x45 and 80x24 cells while the null engine plays, `frames` frames each (300 by default) at
30 frames a second, painted, diffed and encoded in true colour, 256 colours, 16 colours and monochrome.
"""

from pathlib import Path
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / '.artifacts' / 'measure'
BINARY = OUTPUT / ('measure.exe' if os.name == 'nt' else 'measure')


def main():
    frames = sys.argv[1] if len(sys.argv) > 1 else '300'
    OUTPUT.mkdir(parents=True, exist_ok=True)
    subprocess.run(['goose', 'build', '--offline', 'tools/measure_app.goose', '-o', str(BINARY)], cwd=ROOT, check=True)
    return subprocess.call([str(BINARY), frames], cwd=ROOT)


if __name__ == '__main__':
    sys.exit(main())
