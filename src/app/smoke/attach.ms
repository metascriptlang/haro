import { exit } from "std/process";
import { Action } from "../../input/bindings";
import { Linked } from "../../client/link";
import {
	WorkspaceView,
	attachTo,
	detachPanes,
	primary,
} from "../workspaceView";
import { Tally, checked, report, until } from "./probe";
import { act, focusedId, modelOf, paneHas, typedMarker } from "./window";

async function reattached(
	t: Tally,
	v: WorkspaceView,
	reconnect: () => Promise<Result<Linked, string>>,
): Promise<boolean> {
	await v.detachPanes();
	t.checked(
		v.primary().panes.running.length == 0,
		"the window dropped its panes and its connection",
	);
	const again = await reconnect();
	if (!again.ok) {
		t.checked(false, `the window reconnected: ${again.error}`);
		return false;
	}
	await v.attachTo(again.value.link, again.value.attached);
	return true;
}

async function keepingAltScreen(
	t: Tally,
	v: WorkspaceView,
	reconnect: () => Promise<Result<Linked, string>>,
): Promise<void> {
	modelOf(v, 1)?.io.text(
		"printf 'under%salt\\n' -; printf '\\033[?1049h\\033[2J\\033[Hon%salt' -\r",
		performance.now(),
	);
	t.checked(
		await until((): boolean => paneHas(v, 1, "on-alt")),
		"pane 1 entered the alternate screen",
	);
	if (!(await reattached(t, v, reconnect))) {
		return;
	}
	t.checked(
		await until(
			(): boolean => paneHas(v, 1, "on-alt") && !paneHas(v, 1, "under-alt"),
		),
		"after reconnecting, pane 1 still shows the alternate screen",
	);
	modelOf(v, 1)?.io.text("printf '\\033[?1049l'\r", performance.now());
	t.checked(
		await until(
			(): boolean => paneHas(v, 1, "under-alt") && paneHas(v, 1, "attach-1"),
		),
		"leaving the alternate screen shows the normal screen kept across the reconnect",
	);
}

export async function smokeAttach(
	v: WorkspaceView,
	reconnect: () => Promise<Result<Linked, string>>,
	stopServer: () => void,
): Promise<void> {
	const t: Tally = { failed: 0 };
	t.checked(
		await until(
			(): boolean =>
				v.area.cols > 0 && v.primary().panes.cellWidth > 0 && modelOf(v, 1) !== null,
		),
		"the window attached and shows the server's first pane",
	);
	await typedMarker(t, v, 1, "attach-1");
	act(v, Action.SplitRight);
	t.checked(
		await until((): boolean => focusedId(v) == 2 && modelOf(v, 2) !== null),
		"split right asks the server, which opens pane 2",
	);
	await typedMarker(t, v, 2, "attach-2");
	if (await reattached(t, v, reconnect)) {
		t.checked(
			await until(
				(): boolean => paneHas(v, 1, "attach-1") && paneHas(v, 2, "attach-2"),
			),
			"after reconnecting, both panes show their text",
		);
	}
	await keepingAltScreen(t, v, reconnect);
	const code = t.report("smoke-attach");
	await v.detachPanes();
	stopServer();
	exit(code);
}
