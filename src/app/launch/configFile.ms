import { ensureDir, exists, writeFile } from "std/fs";
import { dirname } from "std/fs/path";
import { openExternal } from "../../../../ion/src/index";
import { note } from "./report";

const CONFIG_STUB =
	`import { HaroConfig } from "haro";\n\n` +
	"export const config: HaroConfig = {};\n";

function fileUrl(path: string): string {
	const slashed = path.replaceAll("\\", "/").replaceAll(" ", "%20");
	return slashed.startsWith("/") ? `file://${slashed}` : `file:///${slashed}`;
}

export function openConfigFile(path: string): void {
	if (!exists(path)) {
		const dir = dirname(path);
		if (!ensureDir(dir).ok) {
			note(`open config: cannot create ${dir}`);
			return;
		}
		if (!writeFile(path, CONFIG_STUB).ok) {
			note(`open config: cannot write ${path}`);
			return;
		}
	}
	openExternal(fileUrl(path));
}
