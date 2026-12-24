import { BuildNode, LazyPath, addArgs, addFileArg, addPrefixedOutputDirectoryArg, clearEnvironment, describe, installDirectory, resolved, step, systemCommand } from "std/build";
import { repoPath } from "./repo";
import { zig } from "./toolchain";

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

// The build store keys a command by its whole environment, and no two ssh sessions
// have the same one: with it inherited, every job built the library again. The
// script finds what tar, git and zig need by itself.
const BUILT = `set -euo pipefail
PATH=/usr/bin:/bin:/usr/sbin:/sbin:/cmd; export PATH HOME=~; tree=$PWD
if command -v cygpath > /dev/null; then
	tree=$(cygpath -m "$PWD")
	export SYSTEMROOT="$(cygpath -w -W)" LOCALAPPDATA="$(cygpath -w -F 28)"; export TEMP="$LOCALAPPDATA\\Temp" TMP="$LOCALAPPDATA\\Temp"
fi
zig=$1; source=$2; cache=$tree/$3; copied=$4; out=$5; shift 5
patches=(); while [ "$1" != "--" ]; do patches+=("$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"); shift; done; shift
[ -n "$(ls -A "$source" 2>/dev/null)" ] || { echo "$source holds no files (an uninitialised submodule): run git submodule update --init $source" >&2; exit 1; }
work=$tree/out/.zig-work.$$; rm -rf "$work"; mkdir -p "$work/src" "$out"; trap 'rm -rf "$work"' EXIT
tar -C "$source" --exclude=.git -cf - . | tar -C "$work/src" -xf -
for p in "\${patches[@]}"; do patch -s -d "$work/src" -p1 -i "$p"; done
(cd "$work/src" && find . -type f | LC_ALL=C sort) > "$work/files"
digest=$(sed "s|^\\.|$work/src|" "$work/files" | git hash-object --no-filters --stdin-paths | paste -d" " - "$work/files" | git hash-object --stdin)
(cd "$work/src" && "$zig" build "$@" "-Dversion-string=0.0.0-dev+\${digest:0:7}" --cache-dir "$cache" --prefix "$work/prefix")
for f in "$work"/prefix/lib/*; do case "$(basename "$f")" in *"$copied"*) cp -R "$f" "$out/" ;; esac; done`;

export function zigLibrary(z: ZigLibrary): BuildNode {
	const built = systemCommand(["bash", "--norc", "-c", BUILT, z.description], { inputs: z.sources, description: z.description });
	built.clearEnvironment();
	built.addFileArg(zig());
	built.addArgs([z.source, z.cache, z.copied]);
	const out = built.addPrefixedOutputDirectoryArg("", "lib");
	for (const patch of z.patches) { built.addFileArg(patch); }
	built.addArgs(["--", ...z.zigArgs]);
	const installed = installDirectory({ source: out, installSubdir: z.installSubdir });
	installed.describe(`install ${z.description}`);
	const checked = z.checked ?? null;
	if (checked === null) { return installed; }
	return step({
		description: `${z.description}: checked`,
		inputs: [installed],
		make: (): void => { checked(repoPath(`out/${z.installSubdir}/${z.library}`).resolved()); },
	});
}
