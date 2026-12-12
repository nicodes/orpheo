"""Check the README: its generated header names the SHA-256 of the body below it, and it is the only tracked Markdown.

The README is published from a private documentation source; the header lets anyone check that the file was not edited
here by hand. The check needs nothing but this repository.
"""

import hashlib
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
HEADER = re.compile(rb'^<!-- Generated from private documentation source\. Do not edit directly\. '
                    rb'Source SHA256: ([0-9a-f]{64}) -->\n\n')


def main():
    data = (ROOT / 'README.md').read_bytes()
    match = HEADER.match(data)
    if not match:
        sys.exit('README.md does not start with the generated-source header and a blank line')
    actual = hashlib.sha256(data[match.end():]).hexdigest()
    if actual != match[1].decode():
        sys.exit(f'README.md body has SHA-256 {actual}, but its header names {match[1].decode()}')
    extra = [path.relative_to(ROOT).as_posix() for path in ROOT.rglob('*.md')
             if path.relative_to(ROOT).parts[0] not in ('.git', '.artifacts') and path != ROOT / 'README.md']
    if extra:
        sys.exit('The root README is the only Markdown file in the repository: ' + ', '.join(sorted(extra)))
    print('README.md matches its source digest and is the only Markdown file.')


if __name__ == '__main__':
    main()
