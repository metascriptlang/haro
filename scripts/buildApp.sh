#!/bin/sh
# Builds Haro with its server bundles: this machine's, which the window starts here, built here, and every
# out/haro-server/<platform>/ another machine built from the same version, which a window uploads.
# macOS: <out>/Haro.app. Linux: <out>/haro/, run as <out>/haro/haro.
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$root/out/app}"
msc="$(command -v msc)"
bindir="$(cd "$(dirname "$(readlink "$msc" || echo "$msc")")" && pwd)"
if [ -d "$bindir/std" ]; then toolchain="$bindir"; else toolchain="$(dirname "$bindir")"; fi

HARO_SERVER_VERSION="$("$root/scripts/version.sh")"
export HARO_SERVER_VERSION
case "$(uname -s)" in
Linux) fontFlags="-d:voidCff" ;;
*) fontFlags="" ;;
esac
(cd "$root/src/app" && msc build haro.ms --release $fontFlags "--passC=-DHARO_SERVER_BUILD=$HARO_SERVER_VERSION")
case "$(uname -s)" in
Darwin)
	app="$out/Haro.app"
	bash "$root/../ion/scripts/make-app.sh" "$root/src/app/out/release/haro" Haro dev.haro.terminal "$out" \
		--icon="$root/assets/icon.icns"
	res="$app/Contents/Resources"
	servers="$res/servers"
	;;
Linux)
	app="$out/haro"
	rm -rf "$app"
	mkdir -p "$app"
	cp "$root/src/app/out/release/haro" "$app/haro"
	res="$app/resources"
	servers="$app/servers"
	;;
*) echo "buildApp: no Haro app for $(uname -s)" >&2; exit 1 ;;
esac
mkdir -p "$res"
cp -R "$root/assets" "$res/assets"
mkdir -p "$res/neon"
(cd "$root/../neon" && find src -name '*.ms' -o -name '*.cms' -o -name '*.jms' -o -name '*.rms') |
	(cd "$root/../neon" && cpio -pdm "$res/neon" 2>/dev/null)
printf 'const config = { deps: { "neon": "file:../../neon" } };\nexport default config;\n' > "$res/assets/haro/build.ms"
mkdir -p "$res/metascript"
cp -R "$toolchain/std" "$res/metascript/std"
"$root/scripts/buildServer.sh"
rm -rf "$servers"
mkdir -p "$servers"
for bundle in "$root"/out/haro-server/*/; do
	platform="$(basename "$bundle")"
	if [ "$(cat "$bundle/version" 2>/dev/null)" = "$HARO_SERVER_VERSION" ]; then
		cp -R "$bundle" "$servers/$platform"
	else
		echo "buildApp: out/haro-server/$platform is another version than $HARO_SERVER_VERSION, not shipped" >&2
	fi
done
ls "$servers"
if [ "$(uname -s)" = Darwin ]; then
	codesign --force --deep --sign - "$app"
	codesign --verify --deep --strict "$app"
fi
