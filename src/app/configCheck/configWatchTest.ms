import { ensureDir, removeAll, writeFile } from "std/fs";
import { cwd } from "std/process";
import { ConfigWatch, check, forFile } from "../configWatch";

const HEAD = 'import { HaroConfig } from "haro";\n\n' +
	"export const config: HaroConfig = ";

test "ConfigWatch.check never replaces last-good config notice stamp hooks or error" {
	const dir = `${cwd().replaceAll("\\", "/")}/out/configCheck/watcher`;
	assert ensureDir(dir).ok;
	defer removeAll(dir);
	const path = `${dir}/config.ms`;
	const watcher = ConfigWatch.forFile(path);
	watcher.loaded.config.fontSize = 29;
	watcher.loaded.stamp = "last-good stamp";
	watcher.loaded.notice = "last-good notice";
	watcher.error = "last error";
	const loaded = watcher.loaded;
	assert writeFile(path, HEAD + "{ fontSize: 13 };\n").ok;
	assert watcher.check().ok;
	assert watcher.loaded === loaded;
	assert watcher.loaded.config.fontSize == 29;
	assert watcher.loaded.stamp == "last-good stamp";
	assert watcher.loaded.notice == "last-good notice";
	assert watcher.loaded.hooks === null;
	assert watcher.error == "last error";
	assert writeFile(path, HEAD + "{ fontSize: -1 };\n").ok;
	assert !watcher.check().ok;
	assert watcher.loaded === loaded;
	assert watcher.loaded.config.fontSize == 29;
	assert watcher.loaded.stamp == "last-good stamp";
	assert watcher.error == "last error";
	assert removeAll(path).ok;
	assert !watcher.check().ok;
	assert watcher.loaded === loaded;
	assert watcher.loaded.config.fontSize == 29;
}
