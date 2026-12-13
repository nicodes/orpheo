"""Package the tested Orpheo build for a release, and check the release archive set.

    python tools/release.py version            print the version in src/version.goose
    python tools/release.py check-tag TAG      fail unless TAG is v<version> (the tag a release is published under)
    python tools/release.py package            pack .artifacts/build into dist/ and check the archive (on its runner)
    python tools/release.py checksums          check the five archives in dist/ and write dist/checksums.txt
    python tools/release.py notes TAG          print the release notes: the annotated tag's message
    python tools/release.py installers         fail when docs/ serves an installer that differs from the source

The version a release reports cannot disagree with its tag: `tools/build.py` fails unless the built executable prints
the version in src/version.goose, `package` fails unless the packed executable prints it too, and the release
workflow publishes only under the tag `check-tag` accepts for that same version.

Strudel is AGPL-licensed and is fetched by the browser at run time; Orpheo ships none of it. `package` and `checksums`
fail when an archive holds anything but the executable, LICENSE and THIRD_PARTY_NOTICES.txt, or when any of them
contains text that only Strudel's own code carries (STRUDEL_MARKERS). The notices must name the Loon and Aukio
versions app/main.goose pins.
"""

import argparse
import hashlib
from pathlib import Path
import platform
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build import BINARY, OUTPUT, ROOT, version  # noqa: E402

DIST = ROOT / 'dist'
TARGETS = (('Linux', 'x86_64'), ('Linux', 'arm64'), ('Darwin', 'x86_64'), ('Darwin', 'arm64'), ('Windows', 'x86_64'))
NOTICES = 'THIRD_PARTY_NOTICES.txt'
MAGIC = {'Linux': b'\x7fELF', 'Darwin': b'\xcf\xfa\xed\xfe', 'Windows': b'MZ'}
# Text found in Strudel's packages and their licence headers, and in none of Orpheo's files. Orpheo's glue names the
# @strudel/web bundle's address and calls what that bundle exposes; it never contains Strudel's code.
STRUDEL_MARKERS = (
    b'GNU Affero', b'Affero General Public', b'Strudel contributors', b'codeberg.org/uzu/strudel',
    b'github.com/tidalcycles/strudel', b'@strudel/core', b'@strudel/mini', b'@strudel/transpiler', b'@strudel/webaudio',
    b'@strudel/tonal', b'@strudel/codemirror', b'superdough', b'krill', b'sourceMappingURL',
)
PIN = re.compile(r'^import (loon|aukio) from "[^"@]+@(v[0-9.]+)";', re.MULTILINE)


def archive_name(system, arch):
    return f'orpheo_{system}_{arch}.' + ('zip' if system == 'Windows' else 'tar.gz')


def binary_name(system):
    return 'orpheo.exe' if system == 'Windows' else 'orpheo'


def members(system):
    return binary_name(system), 'LICENSE', NOTICES


def check_tag(tag):
    expected = f'v{version()}'
    if tag != expected:
        raise SystemExit(f'the tag {tag} does not match src/version.goose: a release of this source is {expected}')
    if not re.fullmatch(r'v0\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)', tag):
        raise SystemExit(f'{tag} is not a v0.y.z version (Orpheo stays on v0 until the owner launches v1)')


def check_notices():
    text = (ROOT / NOTICES).read_text(encoding='utf-8')
    pins = dict(PIN.findall((ROOT / 'app/main.goose').read_text(encoding='utf-8')))
    if set(pins) != {'loon', 'aukio'}:
        raise SystemExit('app/main.goose must pin Loon and Aukio by version')
    for name, pin in pins.items():
        if f'{name.capitalize()} {pin}' not in text:
            raise SystemExit(f'{NOTICES} must name {name.capitalize()} {pin}, the version app/main.goose pins')


def strudel_free(name, data):
    found = [marker.decode() for marker in STRUDEL_MARKERS if marker in data]
    if found:
        raise SystemExit(f'{name} contains Strudel code or its licence text ({", ".join(found)}); Orpheo ships none')


def read_archive(path):
    """The archive's members, by name, after checking they are exactly the expected regular files."""
    system = path.name.split('_', 2)[1]
    expected = sorted(members(system))
    if path.suffix == '.zip':
        with zipfile.ZipFile(path) as archive:
            entries = archive.infolist()
            if sorted(item.filename for item in entries) != expected:
                raise SystemExit(f'{path.name} holds {sorted(item.filename for item in entries)}, expected {expected}')
            if any(item.is_dir() or (item.external_attr >> 16) & 0o170000 == 0o120000 for item in entries):
                raise SystemExit(f'{path.name} holds something that is not a regular file')
            payloads = {item.filename: archive.read(item) for item in entries}
    else:
        with tarfile.open(path, 'r:gz') as archive:
            entries = archive.getmembers()
            if sorted(item.name for item in entries) != expected or not all(item.isfile() for item in entries):
                raise SystemExit(f'{path.name} must hold exactly the regular files {expected}')
            payloads = {item.name: archive.extractfile(item).read() for item in entries}
    if not payloads[binary_name(system)].startswith(MAGIC[system]):
        raise SystemExit(f'the executable in {path.name} is not a {system} executable')
    for name in ('LICENSE', NOTICES):
        if payloads[name] != (ROOT / name).read_bytes():
            raise SystemExit(f'{name} in {path.name} differs from the source')
    for name, data in payloads.items():
        strudel_free(f'{path.name}/{name}', data)
    return payloads


def run(executable, *args):
    return subprocess.run([str(executable), *args], capture_output=True, text=True, encoding='utf-8',
                          stdin=subprocess.DEVNULL, timeout=60)


def start_packed(executable):
    """The packed executable starts and describes itself without a terminal."""
    done = run(executable, '--version')
    if done.returncode != 0 or done.stdout.strip() != f'orpheo {version()}':
        raise SystemExit(f'the packed executable reports {done.stdout.strip()!r}, expected orpheo {version()}')
    done = run(executable, '--help')
    if done.returncode != 0 or 'orpheo [DIR]' not in done.stdout:
        raise SystemExit('the packed executable does not describe its command line')
    done = run(executable, '--print-config')
    if done.returncode != 0 or not done.stdout.startswith('# Orpheo configuration.'):
        raise SystemExit('the packed executable does not print its configuration')
    print(f'{executable.name}: --version, --help and --print-config work')


def package():
    system = platform.system()
    machine = platform.machine().lower()
    arch = {'aarch64': 'arm64', 'amd64': 'x86_64'}.get(machine, machine)
    if (system, arch) not in TARGETS:
        raise SystemExit(f'{system} {arch} is not a release target')
    check_notices()
    sources = {binary_name(system): OUTPUT / BINARY, 'LICENSE': ROOT / 'LICENSE', NOTICES: ROOT / NOTICES}
    DIST.mkdir(exist_ok=True)
    path = DIST / archive_name(system, arch)
    if path.suffix == '.zip':
        with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as archive:
            for name, source in sources.items():
                archive.write(source, name)
    else:
        with tarfile.open(path, 'w:gz') as archive:
            for name, source in sources.items():
                info = archive.gettarinfo(str(source), arcname=name)
                info.uid = info.gid = 0
                info.uname = info.gname = ''
                info.mode = 0o755 if name == 'orpheo' else 0o644
                with source.open('rb') as data:
                    archive.addfile(info, data)
    payloads = read_archive(path)
    with tempfile.TemporaryDirectory(prefix='archive-', dir=ROOT / '.artifacts') as scratch:
        executable = Path(scratch) / binary_name(system)
        executable.write_bytes(payloads[binary_name(system)])
        executable.chmod(0o755)
        start_packed(executable)
    print(path)


def checksums():
    names = sorted(archive_name(*target) for target in TARGETS)
    actual = sorted(item.name for item in DIST.iterdir() if item.name != 'checksums.txt')
    if actual != names:
        raise SystemExit(f'dist/ holds {actual}, expected {names}')
    check_notices()
    lines = []
    for name in names:
        read_archive(DIST / name)
        lines.append(f'{hashlib.sha256((DIST / name).read_bytes()).hexdigest()}  {name}\n')
    (DIST / 'checksums.txt').write_text(''.join(lines), encoding='ascii', newline='\n')
    print(''.join(lines), end='')


def notes(tag):
    """The release notes are the annotated tag's message, written and reviewed before the tag is pushed."""
    kind = subprocess.check_output(['git', 'cat-file', '-t', tag], cwd=ROOT, text=True).strip()
    if kind != 'tag':
        raise SystemExit(f'{tag} is a lightweight tag: push an annotated tag whose message is the release notes')
    text = subprocess.check_output(['git', 'tag', '-l', '--format=%(contents)', tag], cwd=ROOT, text=True,
                                   encoding='utf-8')
    text = re.sub(r'-----BEGIN (PGP|SSH) SIGNATURE-----.*', '', text, flags=re.DOTALL).strip()
    if len(text.splitlines()) < 3:
        raise SystemExit(f'the message of {tag} is too short to be the release notes')
    print(text)


def installers():
    """The documentation site serves install.sh as docs/install and install.ps1 as docs/install.ps1, byte for byte, from
    the release on; before that it serves neither."""
    for served, source in (('docs/install', 'install.sh'), ('docs/install.ps1', 'install.ps1')):
        if (ROOT / served).exists() and (ROOT / served).read_bytes() != (ROOT / source).read_bytes():
            raise SystemExit(f'{served} differs from {source}: copy {source} over it')
    print('The installers the site serves match the source.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('operation', choices=['version', 'check-tag', 'package', 'checksums', 'notes', 'installers'])
    parser.add_argument('tag', nargs='?')
    options = parser.parse_args()
    if options.operation in ('check-tag', 'notes') and not options.tag:
        parser.error(f'{options.operation} needs a tag')
    if options.operation == 'version':
        print(version())
    elif options.operation == 'check-tag':
        check_tag(options.tag)
    elif options.operation == 'package':
        package()
    elif options.operation == 'checksums':
        checksums()
    elif options.operation == 'installers':
        installers()
    else:
        notes(options.tag)
