#!/bin/sh
# Install a published Orpheo release into a folder you own, on Linux or macOS.
#
#   curl -fsSL https://nicodes.github.io/orpheo/install | sh
#   curl -fsSL https://nicodes.github.io/orpheo/install | sh -s -- --version v0.1.0 --install-dir "$HOME/bin"
#   curl -fsSL https://nicodes.github.io/orpheo/install | sh -s -- --uninstall
#
# It downloads the archive for this system and the release's checksums.txt over HTTPS, checks the archive's SHA-256,
# and replaces the executable in one rename, so a failed or interrupted install leaves the old one in place. It never
# uses sudo. Running it again upgrades to the latest release.
set -eu

tool=orpheo
repo_url=https://github.com/nicodes/orpheo
release=latest
install_dir=${INSTALL_DIR:-"$HOME/.local/bin"}
from_dir=
uninstall=false
work_dir=
stage_dir=
fail() { printf '%s: %s\n' "$tool" "$*" >&2; exit 1; }
cleanup() {
    [ -z "$work_dir" ] || rm -rf "$work_dir"
    [ -z "$stage_dir" ] || rm -rf "$stage_dir"
}
trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version|-v|--install-dir|--from)
            [ "$#" -ge 2 ] || fail "$1 needs a value."
            case "$1" in
                --version|-v) release=$2 ;;
                --install-dir) install_dir=$2 ;;
                --from) from_dir=$2 ;;
            esac
            shift 2 ;;
        --uninstall) uninstall=true; shift ;;
        --help|-h)
            cat <<EOF
Install Orpheo: [--version vX.Y.Z|latest] [--install-dir /absolute/path] [--uninstall]
Defaults: the latest release, into ~/.local/bin (or \$INSTALL_DIR).
--from DIR installs from a folder holding a downloaded release's checksums.txt and archive.
EOF
            exit 0 ;;
        *) fail "Unknown option: $1" ;;
    esac
done
case "$install_dir" in /*) ;; *) fail 'The install directory must be an absolute path.' ;; esac

if [ "$uninstall" = true ]; then
    if [ -f "$install_dir/$tool" ] && [ ! -L "$install_dir/$tool" ]; then
        rm -f "$install_dir/$tool"
        printf 'Removed %s/%s\n' "$install_dir" "$tool"
    else
        printf 'Orpheo is not installed in %s\n' "$install_dir"
    fi
    printf 'Your configuration (~/.config/orpheo, or ~/Library/Application Support/orpheo on macOS) and browser profiles\n'
    printf 'left by a stopped Orpheo (~/.cache/orpheo, or ~/Library/Caches/orpheo) were kept; delete them if you like.\n'
    exit 0
fi

for command in tar mktemp awk grep cut cp chmod mv uname; do
    command -v "$command" >/dev/null 2>&1 || fail "Install $command first."
done
[ -n "$from_dir" ] || command -v curl >/dev/null 2>&1 || fail 'Install curl first.'
if command -v sha256sum >/dev/null 2>&1; then
    checksum_tool=sha256sum
elif command -v shasum >/dev/null 2>&1; then
    checksum_tool=shasum
else
    fail 'A SHA-256 utility (sha256sum or shasum) is required.'
fi
case "$(uname -s)" in
    Linux) platform=Linux ;;
    Darwin) platform=Darwin ;;
    *) fail 'This installer is for Linux and macOS; on Windows, use install.ps1.' ;;
esac
case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    arm64|aarch64) arch=arm64 ;;
    *) fail 'Supported CPU architectures: x86_64 and arm64.' ;;
esac
# A shell translated by Rosetta reports x86_64 on Apple silicon; install the native build.
if [ "$platform" = Darwin ] && [ "$arch" = x86_64 ] && [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || true)" = 1 ]; then
    arch=arm64
fi
fetch() {
    curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 10 --max-time 300 --proto '=https' --proto-redir '=https' "$@"
}
asset=${tool}_${platform}_${arch}.tar.gz
work_dir=$(mktemp -d "${TMPDIR:-/tmp}/$tool-install.XXXXXXXX") || fail 'Could not create a temporary directory.'
if [ -n "$from_dir" ]; then
    [ -f "$from_dir/checksums.txt" ] && [ -f "$from_dir/$asset" ] || fail "$from_dir must hold checksums.txt and $asset."
    printf 'Installing %s from %s (%s %s)...\n' "$tool" "$from_dir" "$platform" "$arch"
    cp "$from_dir/checksums.txt" "$from_dir/$asset" "$work_dir/"
    release='from a folder'
else
    if [ "$release" = latest ]; then
        latest_url=$(fetch --output /dev/null --write-out '%{url_effective}' "$repo_url/releases/latest") \
            || fail 'Could not find the latest release.'
        case "$latest_url" in
            "$repo_url/releases/tag/"*) release=${latest_url##*/} ;;
            *) fail 'No published release was found.' ;;
        esac
    fi
    case "$release" in v*) ;; *) release=v$release ;; esac
    printf '%s\n' "$release" | LC_ALL=C grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || fail 'Use a release version such as v0.1.0.'
    base=$repo_url/releases/download/$release
    printf 'Installing %s %s (%s %s)...\n' "$tool" "$release" "$platform" "$arch"
    fetch "$base/checksums.txt" --output "$work_dir/checksums.txt" || fail 'Could not download the release checksums.'
    fetch "$base/$asset" --output "$work_dir/$asset" || fail "Could not download $asset."
fi
expected=$(awk -v name="$asset" '$2 == name || $2 == "*" name { count++; digest=$1 } END { if (count == 1) print digest }' "$work_dir/checksums.txt")
printf '%s\n' "$expected" | LC_ALL=C grep -Eq '^[a-f0-9]{64}$' || fail 'The archive needs exactly one valid release checksum.'
if [ "$checksum_tool" = sha256sum ]; then
    actual=$(sha256sum "$work_dir/$asset" | awk '{print $1}')
else
    actual=$(shasum -a 256 "$work_dir/$asset" | awk '{print $1}')
fi
[ "$actual" = "$expected" ] || fail 'Checksum verification failed; the installed executable was not changed.'

# Unpack only the executable, and only when it is one regular file.
entry_type=$(tar -tvzf "$work_dir/$asset" "$tool" 2>/dev/null | cut -c1)
[ "$entry_type" = '-' ] || fail "The archive must contain one regular $tool file."
[ "$(tar -tzf "$work_dir/$asset" "$tool" | grep -c .)" = 1 ] || fail "The archive must contain one regular $tool file."
mkdir "$work_dir/unpacked"
tar --no-same-owner -xzf "$work_dir/$asset" -C "$work_dir/unpacked" "$tool" || fail "Could not extract $tool."
[ -f "$work_dir/unpacked/$tool" ] && [ ! -L "$work_dir/unpacked/$tool" ] || fail "$tool is not a regular file."

mkdir -p "$install_dir" || fail 'Choose a writable install directory.'
[ ! -d "$install_dir/$tool" ] || fail 'The install destination is a directory.'
stage_dir=$(mktemp -d "$install_dir/.$tool-install.XXXXXXXX") || fail 'Could not stage the executable.'
cp "$work_dir/unpacked/$tool" "$stage_dir/$tool"
chmod 755 "$stage_dir/$tool"
"$stage_dir/$tool" --version >/dev/null 2>&1 || fail 'The downloaded executable does not run on this system; nothing was changed.'
mv -f "$stage_dir/$tool" "$install_dir/$tool"
printf 'Installed %s at %s/%s\n' "$("$install_dir/$tool" --version)" "$install_dir" "$tool"
case ":$PATH:" in
    *":$install_dir:"*) ;;
    *) printf 'Add %s to your PATH to run %s by name.\n' "$install_dir" "$tool" ;;
esac
printf 'Orpheo plays through Strudel in a Chromium-family browser (Chrome, Chromium, Edge or Brave). Without one it\n'
printf 'starts on its silent built-in engine and says how to name a browser.\n'
