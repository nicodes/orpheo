"""The installers (install.sh on Linux and macOS, install.ps1 on Windows) install a checked archive and refuse the rest.

Each case builds a release folder holding an archive of the built executable and a checksums.txt, then runs the
installer with --from (-From) that folder, so nothing is downloaded. A case that must fail also checks that the
executable already installed is left exactly as it was. One more case on POSIX runs the download path against a
stand-in curl, to check the addresses the installer asks for.
"""

import hashlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest
import zipfile

from harness import BINARY, ROOT, VERSION

WINDOWS = os.name == 'nt'
NAME = 'orpheo.exe' if WINDOWS else 'orpheo'
ASSET = 'orpheo_Windows_x86_64.zip' if WINDOWS else None


def posix_asset():
    system = os.uname().sysname
    machine = os.uname().machine
    arch = 'arm64' if machine in ('arm64', 'aarch64') else 'x86_64'
    return f'orpheo_{system}_{arch}.tar.gz'


def write_archive(path, entries):
    """entries: (name, bytes or None for a link) in order."""
    if path.suffix == '.zip':
        with zipfile.ZipFile(path, 'w') as archive:
            for name, data in entries:
                archive.writestr(name, data or b'')
        return
    with tarfile.open(path, 'w:gz') as archive:
        for name, data in entries:
            entry = tarfile.TarInfo(name)
            entry.uid = entry.gid = 1001
            if data is None:
                entry.type, entry.linkname = tarfile.SYMTYPE, '/etc/passwd'
                archive.addfile(entry)
            else:
                entry.mode, entry.size = 0o755, len(data)
                archive.addfile(entry, io.BytesIO(data))


def installer(*args, env=None):
    if WINDOWS:
        command = ['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', str(ROOT / 'install.ps1'), *args]
    else:
        command = ['sh', str(ROOT / 'install.sh'), *args]
    return subprocess.run(command, capture_output=True, text=True, encoding='utf-8', stdin=subprocess.DEVNULL,
                          timeout=120, env=env)


def flag(name):
    return {'from': '-From', 'dir': '-InstallDir', 'uninstall': '-Uninstall'}[name] if WINDOWS else {
        'from': '--from', 'dir': '--install-dir', 'uninstall': '--uninstall'}[name]


class Installer(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp(prefix='orpheo-installer-'))
        self.release = self.folder / 'release'
        self.bin = self.folder / 'bin'
        self.release.mkdir()
        self.asset = ASSET or posix_asset()

    def tearDown(self):
        shutil.rmtree(self.folder, ignore_errors=True)

    def prepare(self, entries, digest=None, extra_line=False):
        archive = self.release / self.asset
        write_archive(archive, entries)
        actual = hashlib.sha256(archive.read_bytes()).hexdigest()
        lines = f'{digest or actual}  {self.asset}\n'
        if extra_line:
            lines += f'{actual}  {self.asset}\n'
        (self.release / 'checksums.txt').write_text(lines, encoding='ascii')

    def install(self, *more):
        return installer(flag('from'), str(self.release), flag('dir'), str(self.bin), *more)

    def test_installs_upgrades_and_uninstalls(self):
        self.prepare([(NAME, BINARY.read_bytes()), ('LICENSE', b'MIT\n')])
        for _ in range(2):  # the second run is an upgrade over the first
            done = self.install()
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            self.assertIn(f'Installed orpheo {VERSION}', done.stdout)
            self.assertIn('Chromium-family browser', done.stdout)
            reported = subprocess.run([str(self.bin / NAME), '--version'], capture_output=True, text=True)
            self.assertEqual(reported.stdout.strip(), f'orpheo {VERSION}')
        self.assertEqual(sorted(path.name for path in self.bin.iterdir()), [NAME], 'no staging file is left behind')
        done = installer(flag('dir'), str(self.bin), flag('uninstall'))
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertFalse((self.bin / NAME).exists())
        self.assertIn('were kept', done.stdout)

    def test_refusals_keep_the_installed_executable(self):
        good = BINARY.read_bytes()
        cases = {
            'checksum': ([(NAME, good)], '0' * 64, False),
            'two checksums': ([(NAME, good)], None, True),
            'missing executable': ([('another-file', good)], None, False),
            'duplicate executable': ([(NAME, good), (NAME, good)], None, False),
            'executable that does not run': ([(NAME, b'not a program\n')], None, False),
        }
        if not WINDOWS:
            cases['link'] = ([(NAME, None)], None, False)
        for scenario, (entries, digest, extra) in cases.items():
            with self.subTest(scenario=scenario):
                self.bin.mkdir(exist_ok=True)
                (self.bin / NAME).write_bytes(b'previous executable\n')
                self.prepare(entries, digest, extra)
                done = self.install()
                self.assertNotEqual(done.returncode, 0, done.stdout)
                self.assertEqual((self.bin / NAME).read_bytes(), b'previous executable\n')
                self.assertEqual(sorted(path.name for path in self.bin.iterdir()), [NAME])

    def test_relative_install_directory_is_refused(self):
        self.prepare([(NAME, BINARY.read_bytes())])
        done = installer(flag('from'), str(self.release), flag('dir'), 'relative/bin')
        self.assertNotEqual(done.returncode, 0)
        self.assertIn('absolute path', done.stdout + done.stderr)

    @unittest.skipIf(WINDOWS, 'the stand-in curl is a shell script')
    def test_download_addresses(self):
        self.prepare([(NAME, BINARY.read_bytes())])
        tools = self.folder / 'tools'
        tools.mkdir()
        log = self.folder / 'requests'
        (tools / 'curl').write_text(f'''#!/bin/sh
set -eu
output=
url=
while [ "$#" -gt 0 ]; do
 case "$1" in
 --output) output=$2; shift 2;;
 --write-out|--retry|--connect-timeout|--max-time|--proto|--proto-redir) shift 2;;
 https://*) url=$1; shift;;
 *) shift;;
 esac
done
echo "$url" >> "{log}"
case "$url" in
 https://github.com/nicodes/orpheo/releases/latest) printf 'https://github.com/nicodes/orpheo/releases/tag/v0.1.2';;
 https://github.com/nicodes/orpheo/releases/download/v0.1.2/checksums.txt) cp "{self.release}/checksums.txt" "$output";;
 https://github.com/nicodes/orpheo/releases/download/v0.1.2/{self.asset}) cp "{self.release}/{self.asset}" "$output";;
 *) echo "unexpected download: $url" >&2; exit 22;;
esac
''', encoding='utf-8')
        (tools / 'curl').chmod(0o755)
        env = dict(os.environ, PATH=f'{tools}{os.pathsep}{os.environ["PATH"]}')
        done = installer(flag('dir'), str(self.bin), env=env)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn('Installing orpheo v0.1.2', done.stdout)
        self.assertEqual(len(log.read_text().splitlines()), 3)
        done = installer('--version', '0.1.2', flag('dir'), str(self.bin), env=env)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        done = installer('--version', 'main', flag('dir'), str(self.bin), env=env)
        self.assertNotEqual(done.returncode, 0)
        self.assertIn('such as v0.1.0', done.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
