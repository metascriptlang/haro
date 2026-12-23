import { ensureDir, exists, writeFile } from "std/fs";
import { homeDir } from "std/os";
import { cwd } from "std/process";
import { Predicting } from "../controller/predict";
import { RowNote, RowTint } from "../grid/lines";
import { Action } from "../input/bindings";
import { KeyAction, KeyMod, NO_MODS, keyEvent, modSet } from "../keys/keys";
import { CommandDone, Rgb } from "../vt/vt";
import { DividerStyle, PaneCwd, SidebarSide } from "./config";
import { evaluate } from "./evaluate";
import { HookPane } from "./hookPane";
import { Hooks, answerKey, commandDone, prompted } from "./hooks";
import { parse } from "./parse";

const INSTALLED = `${homeDir().replaceAll("\\", "/")}/.metascript`;

test "a config is evaluated against the std it is given, and a missing one is named" {
	const dir = `${cwd()}/out/rootedConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	assert writeFile(path, `export const config = { fontSize: 13 };\n`).ok;
	const missing = evaluate(path, dir, `${cwd()}/assets/haro`, `${dir}/noStd`);
	assert !missing.ok;
	if (!missing.ok) {
		assert missing.error.includes(
			`${dir}/noStd/std/core/system/index.ms`,
		), missing.error;
	}
}

test "a config typed with HaroConfig evaluates, and a misspelt field is the checker's error" {
	const dir = `${cwd()}/out/typedConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const api = `${cwd()}/assets/haro`;
	const head = `import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = `;
	const body =
		`{ fontSize: 13, copyOnSelect: true, keybinds: [{ keys: "super+w", text: "x", mode: "alt" }, ` +
		`{ keys: "super+q", action: "close_window", mode: "~alt" }, ` +
		`{ keys: "super+j", action: "increase_font_size" }] };\n`;
	assert writeFile(path, `${head}${body}`).ok;
	const typed = evaluate(path, dir, api, INSTALLED);
	assert typed.ok;
	if (typed.ok) {
		const c = parse(typed.value.json);
		assert c.ok &&
			c.value.fontSize == 13 &&
			c.value.keybinds.length == 3 &&
			c.value.copyOnSelect;
	}
	assert exists(`${dir}/build.ms`);
	assert writeFile(path, `${head}{ fontSiz: 13 };\n`).ok;
	const misspelt = evaluate(path, dir, api, INSTALLED);
	assert !misspelt.ok;
	if (!misspelt.ok) {
		assert misspelt.error.includes("/config.ms:3:");
		assert misspelt.error.includes(
			"'fontSiz' does not exist in type 'HaroConfig'",
		);
	}
	assert writeFile(
		path,
		`${head}{ keybinds: [{ keys: "a", text: "x", mode: "Alt" }] };\n`,
	).ok;
	const wrongMode = evaluate(path, dir, api, INSTALLED);
	assert !wrongMode.ok;
	if (!wrongMode.ok) {
		assert wrongMode.error.includes("/config.ms:3:"), wrongMode.error;
	}
}

test "a config typed with HaroConfig sets the pane, sidebar and server fields and binds a workspace action" {
	const dir = `${cwd()}/out/workspaceConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const config =
		`import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = {\n` +
		`\tdividerStyle: "line", focusedDividerColor: "#7aa2f7", paneGap: 2, paneTitle: "none",\n` +
		`\tpaneResizeStep: 4, sidebarPosition: "right", sidebarVisible: false, sidebarWidth: 30,\n` +
		`\tconfirmClose: false, newPaneCwd: "start", serverTailnet: true, serverTailnetPort: 9001,\n` +
		`\tremoteHosts: [{ label: "build", address: "me@build" }], remotePrediction: "off",\n` +
		`\tkeybinds: [{ keys: "ctrl+shift+backslash", action: "new_tab_on_host" }],\n};\n`;
	assert writeFile(path, config).ok;
	const typed = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert typed.ok, typed.ok ? "" : typed.error;
	if (!typed.ok) {
		return;
	}
	const c = parse(typed.value.json);
	assert c.ok, c.ok ? "" : c.error;
	if (!c.ok) {
		return;
	}
	assert c.value.dividerStyle == DividerStyle.Line &&
		c.value.dividerColor === null;
	assert c.value.paneGap == 2 &&
		c.value.paneResizeStep == 4 &&
		c.value.sidebarWidth == 30;
	assert c.value.sidebarPosition == SidebarSide.Right &&
		!c.value.sidebarVisible;
	assert !c.value.confirmClose && c.value.newPaneCwd == PaneCwd.Start;
	assert c.value.serverTailnet && c.value.serverTailnetPort == 9001;
	assert c.value.remoteHosts.length == 1 &&
		c.value.remoteHosts[0].label == "build";
	assert c.value.remoteHosts[0].address == "me@build";
	assert c.value.remotePrediction == Predicting.Off;
	assert c.value.keybinds[0].action == Action.NewTabOnHost;
}

test "a config spreads saigonNight from the haro package and keeps its own fields over it, a cursor field among them" {
	const dir = `${cwd()}/out/themedConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const config = `import { HaroConfig, saigonNight } from "haro";\n\nexport const config: HaroConfig = { ...saigonNight, fontSize: 13, cursor: { dust: 0 } };\n`;
	assert writeFile(path, config).ok;
	const themed = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert themed.ok;
	if (themed.ok) {
		const c = parse(themed.value.json);
		const background: Rgb = { r: 26, g: 27, b: 38 };
		const brightWhite: Rgb = { r: 192, g: 202, b: 245 };
		assert c.ok && c.value.fontSize == 13 && c.value.background == background;
		assert c.ok &&
			c.value.palette.length == 16 &&
			c.value.palette[15] == brightWhite;
		assert c.ok &&
			c.value.cursor.dust == 0 &&
			c.value.cursor.glitch &&
			c.value.cursor.trail;
	}
}

test "an onKey in config.ms answers the keys it handles and lets the rest through" {
	const dir = `${cwd()}/out/hookedConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const config =
		`import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = {\n` +
		`\tfontSize: 13,\n` +
		`\tonKey: (e) => e.code == "KeyK" && e.super ? { handled: true, send: "clear\\n" } : { handled: false },\n};\n`;
	assert writeFile(path, config).ok;
	const hooked = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert hooked.ok, hooked.ok ? "" : hooked.error;
	if (!hooked.ok) {
		return;
	}
	const c = parse(hooked.value.json);
	assert c.ok && c.value.fontSize == 13;
	const hooks = hooked.value.hooks;
	assert hooks !== null;
	if (hooks === null) {
		return;
	}
	const superK = hooks.answerKey(
		UNHEARD,
		keyEvent(KeyAction.Press, "KeyK", modSet(KeyMod.Super)),
	);
	assert superK.ok && superK.value.handled && superK.value.send == "clear\n";
	const plainK = hooks.answerKey(
		UNHEARD,
		keyEvent(KeyAction.Press, "KeyK", NO_MODS),
	);
	assert plainK.ok && !plainK.value.handled && plainK.value.send == "";
	assert writeFile(
		path,
		`import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = { fontSize: 13 };\n`,
	).ok;
	const plain = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert plain.ok && plain.value.hooks === null;
}

test "an onCommandDone in config.ms gets the exit code, command and duration, and a throw is its error" {
	const dir = `${cwd()}/out/shellHookConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const config =
		`import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = {\n` +
		`\tfontSize: 13,\n` +
		`\tonPrompt: () => {},\n` +
		`\tonCommandDone: (e) => {\n` +
		`\t\tif (e.exitCode === undefined) { throw new Error(\`no code for \${e.command}\`); }\n` +
		`\t\tif (e.exitCode != 0) { throw new Error(\`\${e.command} \${e.exitCode} \${e.durationMs}\`); }\n` +
		`\t},\n};\n`;
	assert writeFile(path, config).ok;
	const hooked = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert hooked.ok, hooked.ok ? "" : hooked.error;
	if (!hooked.ok) {
		return;
	}
	const c = parse(hooked.value.json);
	assert c.ok && c.value.fontSize == 13;
	const hooks = hooked.value.hooks;
	assert hooks !== null;
	if (hooks === null) {
		return;
	}
	assert hooks.prompted(UNHEARD, 0).ok;
	assert hooks.commandDone(UNHEARD, ran(0, "make", 12.5)).ok;
	const failed = hooks.commandDone(UNHEARD, ran(2, "make", 12.5));
	assert !failed.ok && failed.error.includes("make 2 12.5"), failed.ok
		? ""
		: failed.error;
	const unknown = hooks.commandDone(UNHEARD, ran(null, "", null));
	assert !unknown.ok && unknown.error.includes("no code for"), unknown.ok
		? ""
		: unknown.error;
}

function ran(
	exitCode: int32 | null,
	command: string,
	durationMs: float64 | null,
): CommandDone {
	return {
		exitCode: exitCode,
		command: command,
		durationMs: durationMs,
		prompt: null,
		output: null,
		end: 0,
	};
}

const UNHEARD: HookPane = {
	send: (text: string): void => {},
	notify: (title: string, body: string): void => {},
	decorate: (from: int32, to: int32, tint: RowTint): int32 => -1,
	undecorate: (id: int32): void => {},
	annotate: (at: int32, note: RowNote): int32 => -1,
	unannotate: (id: int32): void => {},
};

interface Heard {
	said: Vec<string>;
}

function paneHeard(heard: Heard): HookPane {
	return {
		send: (text: string): void => {
			heard.said.push(`send ${text}`);
		},
		notify: (title: string, body: string): void => {
			heard.said.push(`notify ${title}|${body}`);
		},
		decorate: (from: int32, to: int32, tint: RowTint): int32 => {
			heard.said.push(
				`decorate ${from}..${to} ${tintText(tint.bg)} ${tintText(tint.fg)}`,
			);
			return 40 + (heard.said.length as int32);
		},
		undecorate: (id: int32): void => {
			heard.said.push(`undecorate ${id}`);
		},
		annotate: (at: int32, note: RowNote): int32 => {
			const colours = `${tintText(note.fg)} ${tintText(note.bg)}`;
			heard.said.push(`annotate ${at} ${note.text} ${colours}`);
			return 40 + (heard.said.length as int32);
		},
		unannotate: (id: int32): void => {
			heard.said.push(`unannotate ${id}`);
		},
	};
}

function tintText(c: Rgb | null): string {
	return c === null ? "-" : `${c.r},${c.g},${c.b}`;
}

test "an onCommandDone that calls send and notify reaches the pane it runs for, and a call outside a hook is the config's error" {
	const dir = `${cwd()}/out/routineConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const head = `import { HaroConfig, notify, send } from "haro";\n\n`;
	assert writeFile(
		path,
		`${head}export const config: HaroConfig = {\n` +
			`\tonCommandDone: (e) => {\n` +
			`\t\tsend(\`echo \${e.command}\\n\`);\n` +
			`\t\tnotify(e.command, \`exit \${e.exitCode}\`);\n` +
			`\t},\n};\n`,
	).ok;
	const hooked = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert hooked.ok, hooked.ok ? "" : hooked.error;
	if (!hooked.ok) {
		return;
	}
	const hooks = hooked.value.hooks;
	assert hooks !== null;
	if (hooks === null) {
		return;
	}
	const heard: Heard = { said: [] };
	assert hooks.commandDone(paneHeard(heard), ran(2, "make", 1.5)).ok;
	assert heard.said.join("|") ==
		"send echo make\n|notify make|exit 2", heard.said.join("|");

	assert writeFile(
		path,
		`${head}send("ls\\n");\nexport const config: HaroConfig = { fontSize: 13 };\n`,
	).ok;
	const outside = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert !outside.ok;
	if (!outside.ok) {
		const named =
			"config.ms called send outside a hook, and send acts only on the pane a hook runs for";
		assert outside.error.includes(named), outside.error;
	}
}

test "a send outside a hook throws at the call, where the config can catch it" {
	const got = hooksOf(
		"caughtOutsideConfig",
		`import { HaroConfig, send } from "haro";\n\n` +
			`let said = 13;\n` +
			`try { send("ls\\n"); } catch (e) { said = e.message.includes("send outside a hook") ? 14 : 15; }\n` +
			`export const config: HaroConfig = { fontSize: said };\n`,
	);
	assert got.ok, got.ok ? "" : got.error;
	const dir = `${cwd()}/out/caughtOutsideConfig`;
	const evaluated = evaluate(
		`${dir}/config.ms`,
		dir,
		`${cwd()}/assets/haro`,
		INSTALLED,
	);
	assert evaluated.ok, evaluated.ok ? "" : evaluated.error;
	if (!evaluated.ok) {
		return;
	}
	const c = parse(evaluated.value.json);
	assert c.ok && c.value.fontSize == 14;
}

test "an onCommandDone that decorates reaches the pane with its anchors and colours, and a bad colour is the hook's error" {
	const dir = `${cwd()}/out/decorateConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const head = `import { HaroConfig, decorate, undecorate } from "haro";\n\n`;
	assert writeFile(
		path,
		`${head}let last = -1;\nexport const config: HaroConfig = {\n` +
			`\tonPrompt: (e) => { if (last >= 0 && e.at > 100) { undecorate(last); } },\n` +
			`\tonCommandDone: (e) => {\n` +
			`\t\tif (e.prompt === undefined) { return; }\n` +
			`\t\tconst background = e.exitCode == 2 ? "#3a1c24" : "red";\n` +
			`\t\tlast = decorate({ from: e.prompt, to: e.end, background: background });\n` +
			`\t\tdecorate({ from: e.end, to: e.end, foreground: "#00FF00" });\n` +
			`\t},\n};\n`,
	).ok;
	const hooked = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert hooked.ok, hooked.ok ? "" : hooked.error;
	if (!hooked.ok) {
		return;
	}
	const hooks = hooked.value.hooks;
	assert hooks !== null;
	if (hooks === null) {
		return;
	}
	const heard: Heard = { said: [] };
	const done: CommandDone = {
		...ran(2, "make", 1.5),
		prompt: 3,
		output: 4,
		end: 5,
	};
	assert hooks.commandDone(paneHeard(heard), done).ok;
	assert hooks.prompted(paneHeard(heard), 101).ok;
	assert hooks.commandDone(paneHeard(heard), { ...ran(2, "make", 1.5), end: 9 })
		.ok;
	assert heard.said.join("|") ==
		"decorate 3..5 58,28,36 -|decorate 5..5 - 0,255,0|undecorate 41", heard.said.join(
		"|",
	);
	const refused = hooks.commandDone(paneHeard(heard), { ...done, exitCode: 1 });
	assert !refused.ok;
	if (!refused.ok) {
		const expected = `decorate's background: "red" is not a #rrggbb colour`;
		assert refused.error.includes(
			`onCommandDone in config.ms failed: `,
		), refused.error;
		assert refused.error.includes(expected), refused.error;
	}

	const topLevel = `${head}decorate({ from: 0, to: 1 });\nexport const config: HaroConfig = {};\n`;
	assert writeFile(path, topLevel).ok;
	const outside = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	assert !outside.ok;
	if (!outside.ok) {
		assert outside.error.includes(
			"called decorate outside a hook",
		), outside.error;
	}
}

function hooksOf(name: string, source: string): Result<Hooks | null, string> {
	const dir = `${cwd()}/out/${name}`;
	const path = `${dir}/config.ms`;
	if (!ensureDir(dir).ok || !writeFile(path, source).ok) {
		return Result.err(`cannot write ${path}`);
	}
	const hooked = evaluate(path, dir, `${cwd()}/assets/haro`, INSTALLED);
	if (!hooked.ok) {
		return Result.err(hooked.error);
	}
	return Result.ok(hooked.value.hooks);
}

test "an onCommandDone that annotates reaches the pane with its anchor, text and colours" {
	const got = hooksOf(
		"annotateConfig",
		`import { HaroConfig, annotate, unannotate } from "haro";\n\n` +
			`export const config: HaroConfig = {\n` +
			`\tonCommandDone: (e) => {\n` +
			`\t\tconst id = annotate({ at: e.end, text: e.command, foreground: "#00ff00" });\n` +
			`\t\tif (e.exitCode == 0) { unannotate(id); }\n` +
			`\t},\n};\n`,
	);
	assert got.ok, got.ok ? "" : got.error;
	const hooks = got.ok ? got.value : null;
	assert hooks !== null;
	if (hooks === null) {
		return;
	}
	const heard: Heard = { said: [] };
	assert hooks.commandDone(paneHeard(heard), {
		...ran(0, "make", null),
		end: 5,
	}).ok;
	assert heard.said.join("|") ==
		"annotate 5 make 0,255,0 -|unannotate 41", heard.said.join("|");
	const refused = hooks.commandDone(paneHeard(heard), {
		...ran(1, "a\tb", null),
		end: 6,
	});
	assert !refused.ok;
	if (!refused.ok) {
		const expected = `annotate's text "a\\tb" holds a control character`;
		assert refused.error.includes(
			`onCommandDone in config.ms failed: `,
		), refused.error;
		assert refused.error.includes(expected), refused.error;
	}
}

test "markFailed from the haro package tints a failed block and notes its exit code and duration" {
	const got = hooksOf(
		"markFailedConfig",
		`import { HaroConfig, markFailed } from "haro";\n\n` +
			`export const config: HaroConfig = { onCommandDone: (e) => { markFailed(e); } };\n`,
	);
	assert got.ok, got.ok ? "" : got.error;
	const hooks = got.ok ? got.value : null;
	assert hooks !== null;
	if (hooks === null) {
		return;
	}
	const heard: Heard = { said: [] };
	const failed: CommandDone = {
		...ran(2, "make", 1300),
		prompt: 3,
		output: 4,
		end: 5,
	};
	assert hooks.commandDone(paneHeard(heard), failed).ok;
	assert hooks.commandDone(paneHeard(heard), { ...failed, exitCode: 0 }).ok;
	assert hooks.commandDone(paneHeard(heard), {
		...failed,
		durationMs: null,
		prompt: 7,
	}).ok;
	assert hooks.commandDone(paneHeard(heard), { ...failed, prompt: null }).ok;
	assert heard.said.join("|") ==
		"decorate 3..5 58,28,36 -|annotate 3 exit 2 · 1.3s - -|" +
			"decorate 7..5 58,28,36 -|annotate 7 exit 2 - -", heard.said.join("|");
}
