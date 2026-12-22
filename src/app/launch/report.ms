import { appendFile, ensureDir, exists, fileSize, rename } from "std/fs";
import { exit } from "std/process";
import { MessageStyle, messageBox } from "../../../../ion/src/index";
import { cacheDir } from "../../config/paths";

export const APP_TITLE = "Haro";
const LOG_LIMIT_BYTES = 1048576;
let logFailed = false;

function append(line: string): Result<void, string> {
	const dir = cacheDir();
	const made = ensureDir(dir);
	if (!made.ok) {
		return Result.err(made.error.toString());
	}
	const path = `${dir}/haro.log`;
	if (exists(path) && fileSize(path) > LOG_LIMIT_BYTES) {
		const rotated = rename(path, `${path}.1`);
		if (!rotated.ok) {
			return Result.err(rotated.error.toString());
		}
	}
	const logged = appendFile(path, `${Date.now()} ${line}\n`);
	if (!logged.ok) {
		return Result.err(logged.error.toString());
	}
	return Result.ok(null);
}

export function note(line: string): void {
	console.log(`haro: ${line}`);
	const logged = append(line);
	if (!logged.ok && !logFailed) {
		logFailed = true;
		console.error(`haro: log write failed: ${logged.error}`);
	}
}

export function fail(message: string): never {
	note(message);
	exit(1);
}

export function failVisibly(message: string): never {
	const shown = messageBox(APP_TITLE, message, [], MessageStyle.Critical);
	if (!shown.ok) {
		note(shown.error);
	}
	fail(message);
}
