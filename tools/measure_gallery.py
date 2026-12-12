"""Build the chart gallery optimized and print what its screens cost to draw.

    python tools/measure_gallery.py [frames]

Builds gallery/main.goose with `goose build` (the C compiler's optimized build, not the unoptimizing `goose run`) into
.artifacts/gallery and runs its headless mode: each screen at 160x45 and 80x24 cells, `frames` frames (600 by
default) at a 30-frames-a-second animation step, painted into memory, diffed against the previous frame and encoded
as terminal output in true colour and in 256 colours.
"""

from pathlib import Path
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / '.artifacts' / 'gallery'
BINARY = OUTPUT / ('gallery.exe' if os.name == 'nt' else 'gallery')


def main():
    frames = sys.argv[1] if len(sys.argv) > 1 else '600'
    OUTPUT.mkdir(parents=True, exist_ok=True)
    subprocess.run(['goose', 'build', '--offline', 'gallery/main.goose', '-o', str(BINARY)], cwd=ROOT, check=True)
    return subprocess.call([str(BINARY), '--headless', frames], cwd=ROOT)


if __name__ == '__main__':
    sys.exit(main())
