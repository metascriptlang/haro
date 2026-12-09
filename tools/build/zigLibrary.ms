import { BuildNode, LazyPath, addFileArg, addPrefixedOutputDirectoryArg, installDirectory, mscExe, path, pathFrom, resolved, step, systemCommand } from "std/build";
import { dirname } from "std/fs/path";

const root = path("../..").resolved();

export interface ZigLibrary {
	description: string;
	source: string;
	sources: LazyPath[];
	patches: LazyPath[];
	installSubdir: string;
	cache: string;
	library: string;
	copied: string;
	zigArgs: string[];
	checked?: ((library: string) => void) | null;
}

const BUILT = `set -euo pipefail
zig=; for z in "$1" "$HOME/.metascript/zig/zig" "$(command -v zig || true)"; do [ -n "$zig" ] || { [ -n "$z" ] && [ -x "$z" ] && zig=$z; }; done; [ -n "$zig" ] || { echo "no zig on PATH, at $HOME/.metascript/zig/zig or at $1" >&2; exit 1; }; source=$2; cache=$PWD/$3; copied=$4; out=$5; shift 5
patches=(); while [ "$1" != "--" ]; do patches+=("$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"); shift; done; shift
[ -n "$(ls -A "$source" 2>/dev/null)" ] || { echo "$source holds no files (an uninitialised submodule): run git submodule update --init $source" >&2; exit 1; }
work=$PWD/out/.zig-work.$$; rm -rf "$work"; mkdir -p "$work/src" "$out"; trap 'rm -rf "$work"' EXIT
tar -C "$source" --exclude=.git -cf - . | tar -C "$work/src" -xf -
for p in "\${patches[@]}"; do patch -s -d "$work/src" -p1 -i "$p"; done
(cd "$work/src" && find . -type f | LC_ALL=C sort) > "$work/files"
digest=$(sed "s|^\\.|$work/src|" "$work/files" | git hash-object --no-filters --stdin-paths | paste -d" " - "$work/files" | git hash-object --stdin)
(cd "$work/src" && "$zig" build "$@" "-Dversion-string=0.0.0-dev+\${digest:0:7}" --cache-dir "$cache" --prefix "$work/prefix")
for f in "$work"/prefix/lib/*; do case "$(basename "$f")" in *"$copied"*) cp -R "$f" "$out/" ;; esac; done`;

export function zigLibrary(z: ZigLibrary): BuildNode {
	const built = systemCommand(["bash", "-c", BUILT, z.description, `${dirname(dirname(mscExe()))}/zig/zig`, z.source, z.cache, z.copied], {
		inputs: [...z.sources, ...z.patches],
		description: z.description,
	});
	const out = built.addPrefixedOutputDirectoryArg("", "lib");
	for (const patch of z.patches) { built.addFileArg(patch); }
	built.addArgs(["--", ...z.zigArgs]);
	const installed = installDirectory({ source: out, installSubdir: z.installSubdir });
	const checked = z.checked ?? null;
	if (checked === null) { return installed; }
	return step({
		description: `${z.description}: checked`,
		inputs: [installed],
		make: (): void => { checked(pathFrom(root, `out/${z.installSubdir}/${z.library}`).resolved()); },
	});
}
