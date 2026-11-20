#!/bin/sh
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
src="$root/out/ghostty-src"
out="$root/out/ghostty"
snapshot=$(mktemp)
trap 'rm -f "$snapshot"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

case $# in
	0)
		git -C "$root/vendor/ghostty" archive HEAD > "$snapshot"
		;;
	1)
		cp "$1" "$snapshot"
		;;
	*) echo "Usage: $0 [GIT_SOURCE_TAR]" >&2; exit 2 ;;
esac
full_rev=$(git get-tar-commit-id < "$snapshot") || {
	echo "Expected a git source archive with its revision" >&2
	exit 2
}
case "$full_rev" in
	*[!0-9a-f]*|"") echo "Expected an archive revision" >&2; exit 2 ;;
esac
[ "${#full_rev}" -eq 40 ] || { echo "Expected an archive revision" >&2; exit 2; }
rev=$(printf '%.7s' "$full_rev")

rm -rf "$src" "$out"
mkdir -p "$src" "$out"
tar -x -f "$snapshot" -C "$src"
cd "$root"
git apply --directory=out/ghostty-src patches/ghostty-win32-input-mode.patch

cd "$src"
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) set -- -Dtarget=native-windows-gnu ;;
	*) set -- ;;
esac
zig build "$@" -Demit-lib-vt -Doptimize=ReleaseFast -Dversion-string="0.0.0-dev+$rev" \
	--cache-dir "$root/out/zig-cache"
cp -R zig-out/lib/*ghostty-vt* "$out/"
