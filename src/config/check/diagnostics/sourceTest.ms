import { ensureDir, readDir, removeAll, writeFile } from "std/fs";
import { cwd, pid } from "std/process";
import { homeDir, tmpDir } from "std/os";
import { checkConfig } from "../../source";

const API = `${cwd().replaceAll("\\", "/")}/assets/haro`;
const METASCRIPT = `${homeDir().replaceAll("\\", "/")}/.metascript`;
const HEAD = 'import { HaroConfig } from "haro";\n\n' +
	"export const config: HaroConfig = ";

function scratchEntries(): string {
	return readDir(tmpDir()).filter(
		(name) => name.startsWith(`haro-config-check-${pid}-`),
	).sort().join("|");
}

test "checkConfig preserves available syntax type and unknown-field diagnostic locations" {
	const dir = `${cwd().replaceAll("\\", "/")}/out/configCheck/diagnostics`;
	assert ensureDir(dir).ok;
	defer removeAll(dir);
	const path = `${dir}/config.ms`;
	const sources = [
		HEAD + "{ fontSize: ; };\n",
		HEAD + '{ fontSize: "large" };\n',
		HEAD + "{ fontSiz: 13 };\n",
	];
	const messages = ["Unexpected token", "not assignable", "fontSiz"];
	const scratch = scratchEntries();
	for (let i: int32 = 0; i < sources.length; i++) {
		assert writeFile(path, sources[i]).ok;
		const checked = checkConfig(path, API, METASCRIPT);
		assert !checked.ok;
		if (!checked.ok) {
			if (i == 0) {
				assert checked.error.includes(`${path}: Parse:`), checked.error;
				assert checked.error.includes("at line 3"), checked.error;
			} else {
				assert checked.error.includes(`${path}:3:`), checked.error;
			}
			assert checked.error.includes(messages[i]), checked.error;
		}
	}
	assert scratchEntries() == scratch;
}
