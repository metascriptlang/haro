import { mkdirExclusive, readFile, realpath, removeAll, writeFile } from "std/fs";
import { homeDir, tmpDir } from "std/os";
import { cwd, env, envPairs } from "std/process";
import { Text } from "../../../neon/src/components/primitives";
import { createRoot } from "../../../neon/src/core/owner";
import { flush } from "../../../neon/src/core/runtime";
import { Dispose } from "../../../neon/src/core/types";
import { element } from "../../../neon/src/macros/ui/element";
import { HostNode, mockHost, mockNode, mockToString, render } from "../../../neon/src/render/host";
import { NeonNode } from "../../../neon/src/render/node";
import { load } from "../config/source";
import { mockSurface } from "./surfaceTestSupport";
import { Overridable } from "./components/features/views/overridable";
import { close, reload } from "./views/reload";
import { UserViews, watch } from "./views/userViews";

test "saving an empty registry after AgentStrip restores the fallback, and re-adding it remounts the strip" {
	const scratch = `${tmpDir()}/haro-agent-strip-${Date.now()}-${performance.now()}`;
	assert mkdirExclusive(scratch).ok;
	defer removeAll(scratch);
	const home = realpath(scratch).replaceAll("\\", "/");
	assert home != "";
	const dir = `${home}/config`;
	assert mkdirExclusive(dir).ok;
	const repo = cwd().replaceAll("\\", "/");
	const api = `${repo}/assets/haro`;
	const metascript = `${homeDir().replaceAll("\\", "/")}/.metascript`;
	when (macos) { const cacheEnv = "HOME"; }
	else when (windows) { const cacheEnv = "LOCALAPPDATA"; }
	else { const cacheEnv = "XDG_CACHE_HOME"; }
	const before = envPairs().get(cacheEnv);
	assert env.set(cacheEnv, home);
	defer { if (before === null) { env.delete(cacheEnv); } else { env.set(cacheEnv, before); } }

	const config = `${dir}/config.ms`;
	const file = `${dir}/views.ms`;
	const strip = readFile(`${repo}/assets/examples/agentStrip/views.ms`);
	assert strip.ok;
	const empty = 'import { HaroViews } from "haro/views";\nexport const views: HaroViews = {};\n';
	assert writeFile(config, 'import { HaroConfig } from "haro";\n' +
		"export const config: HaroConfig = { shellIntegration: false };\n").ok;
	const views = new UserViews({ file, api, neon: realpath(`${repo}/../neon`), metascript });
	defer views.close();
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const dispose = createRoot((d: Dispose): Dispose => { views.watch(mockSurface()); return d; });
	defer dispose();
	const root = mockNode("root");
	const unmount = render(element(<Overridable views={views} name="statusBar"
		fallback={(): NeonNode => <Text>compiled status bar</Text>} />), mockHost(), root as unknown as HostNode);
	defer unmount();
	let stamp = "";
	for (const source of [strip.value, empty, strip.value]) {
		assert writeFile(file, source).ok;
		const configRead = load(config, api, metascript);
		assert configRead.ok, configRead.ok ? "" : configRead.error;
		assert !configRead.value.config.shellIntegration && configRead.value.stamp != stamp;
		stamp = configRead.value.stamp;
		const registry = views.reload();
		assert registry.ok, registry.ok ? "" : registry.error;
		flush();
		const shown = mockToString(root);
		const removed = source == empty;
		assert registry.value.join(",") == (removed ? "" : "statusBar"), registry.value.join(",");
		assert shown.includes("No focused agent") == !removed, shown;
		assert shown.includes("compiled status bar") == removed, shown;
		assert errors.length == 0, errors.join("\n");
	}
}
