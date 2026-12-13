"""The release checks in tools/release.py refuse what must never be published: a tag that disagrees with the source,
an archive with anything but the executable and its two notices, and Strudel code in any of them."""

import io
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

from harness import BINARY, ROOT, VERSION

sys.path.insert(0, str(ROOT / 'tools'))
import release  # noqa: E402


def tool(*args):
    return subprocess.run([sys.executable, str(ROOT / 'tools/release.py'), *args], capture_output=True, text=True,
                          encoding='utf-8')


class Release(unittest.TestCase):
    def test_tag_must_match_the_source(self):
        self.assertEqual(tool('check-tag', f'v{VERSION}').returncode, 0)
        major, minor, patch = map(int, VERSION.split('.'))
        for tag in (f'v{major}.{minor}.{patch + 1}', VERSION, f'v{VERSION}-rc1', 'latest'):
            done = tool('check-tag', tag)
            self.assertNotEqual(done.returncode, 0, tag)
            self.assertIn('does not match src/version.goose', done.stderr)

    def test_notices_name_the_pinned_libraries(self):
        release.check_notices()

    def archive(self, folder, entries):
        path = Path(folder) / 'orpheo_Linux_x86_64.tar.gz'
        with tarfile.open(path, 'w:gz') as archive:
            for name, data in entries:
                entry = tarfile.TarInfo(name)
                entry.size = len(data)
                archive.addfile(entry, io.BytesIO(data))
        return path

    def test_archive_contents(self):
        elf = b'\x7fELF' + b'\0' * 64
        good = [('orpheo', elf), ('LICENSE', (ROOT / 'LICENSE').read_bytes()),
                ('THIRD_PARTY_NOTICES.txt', (ROOT / 'THIRD_PARTY_NOTICES.txt').read_bytes())]
        with tempfile.TemporaryDirectory() as folder:
            release.read_archive(self.archive(folder, good))
            refused = {
                'an extra file': good + [('strudel.mjs', b'export {}')],
                'a missing notice': good[:2],
                'Strudel in the executable': [('orpheo', elf + b'This program is free software ... GNU Affero')] + good[1:],
                'a Strudel package in the executable': [('orpheo', elf + b'"@strudel/mini"')] + good[1:],
                'a changed licence': [good[0], ('LICENSE', b'none'), good[2]],
                'not a Linux executable': [('orpheo', b'MZ' + b'\0' * 64)] + good[1:],
            }
            for scenario, entries in refused.items():
                with self.subTest(scenario=scenario), self.assertRaises(SystemExit):
                    release.read_archive(self.archive(folder, entries))

    def test_the_built_executable_has_no_strudel_code(self):
        release.strudel_free(BINARY.name, BINARY.read_bytes())


if __name__ == '__main__':
    unittest.main(verbosity=2)
