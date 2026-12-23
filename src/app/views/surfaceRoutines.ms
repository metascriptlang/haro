import {
	HostCall,
	HostPromise,
	HostRoutine,
	RaiserHostFn,
	RaiserValue,
	boxInt,
	boxString,
	boxVoid,
	hostPromise,
	hostPromiseValue,
	hostString,
	rejectHostPromise,
	resolveHostPromise,
	unboxInt,
	unboxString,
} from "msc/embed/index";
import { untrack } from "../../../../neon/src/core/signal";
import { OverlayRequest } from "../../surface/dialog";
import {
	AppCommand,
	HaroSurface,
	HostPane,
	SurfaceMetrics,
} from "../../surface/surface";
import { resolveWith, wrapped } from "./answers";
import { awaitCommand, closeInbox, openInbox } from "./inbox";
import { overlayOwner, servedGeneration, servedSurface } from "./serving";
import {
	UserViews,
	dismissPopup,
	dismissToast,
	gives,
	notify,
} from "./userViews";

function paneOf(text: string): HostPane {
	const pane = JSON.parse<HostPane>(text);
	if (!pane.ok) {
		throw new Error(`haro surface: a pane did not decode: ${pane.error}`);
	}
	return pane.value;
}

function metricsOf(h: HaroSurface): SurfaceMetrics {
	return {
		fontSize: h.metrics.fontSize(),
		fontFamily: h.metrics.fontFamily(),
		cellWidth: h.metrics.cellWidth(),
		rowHeight: h.metrics.rowHeight(),
	};
}

function read(h: HaroSurface, name: string, arg: string): string {
	return match (name) {
		"hosts" => wrapped(h.hosts()),
		"titleBar" => wrapped(h.titleBar()),
		"sidebarCols" => wrapped(h.sidebarCols()),
		"sidebarShown" => wrapped(h.sidebarShown()),
		"sidebarLeft" => wrapped(h.sidebarLeft()),
		"theme" => wrapped(h.theme()),
		"frame" => wrapped(h.frame()),
		"closePrompt" => wrapped(h.closePrompt()),
		"hostDialog" => wrapped(h.hostDialog()),
		"tabRename" => wrapped(h.tabRename()),
		"agentFinder" => wrapped(h.agentFinder()),
		"resume" => wrapped(h.resume()),
		"window" => wrapped(h.window()),
		"keys" => wrapped(h.keys()),
		"settings" => wrapped(h.settings()),
		"metrics" => wrapped(metricsOf(h)),
		"notice" => wrapped(h.notice(paneOf(arg))),
		"paneBackground" => wrapped(h.paneBackground(paneOf(arg))),
		"store" => wrapped(h.store.get(arg)),
		_ => {
			throw new Error(`haro surface: no value named ${name}`);
		},
	};
}

async function settlePaneText(
	pane: HostPane,
	promise: HostPromise,
): Promise<void> {
	try {
		resolveWith(promise, await servedSurface().paneText(pane));
	} catch (e) {
		rejectHostPromise(promise, `haro paneText: ${e.message}`);
	}
}

function run(text: string): void {
	const command = JSON.parse<AppCommand>(text);
	if (!command.ok) {
		throw new Error(`haro surface: a command did not decode: ${command.error}`);
	}
	servedSurface().run(command.value);
}

function openOverlay(v: UserViews, text: string): string {
	const decoded = JSON.parse<OverlayRequest>(text);
	if (!decoded.ok) {
		throw new Error(
			`internal: an overlay request did not decode: ${decoded.error}`,
		);
	}
	const asked = decoded.value;
	if (asked.kind != "dialog" && asked.kind != "popup") {
		throw new Error(
			`haro openOverlay: no overlay kind "${asked.kind}"; ` +
				`use "dialog" or "popup"`,
		);
	}
	if (!v.gives(asked.view)) {
		throw new Error(
			`haro openOverlay: no view named "${asked.view}" is registered`,
		);
	}
	const atPointer = asked.kind == "popup" && asked.at === null;
	return v.overlays.openPopup(atPointer ? { ...asked, at: v.pointer } : asked);
}

export function surfaceRoutines(): HostRoutine[] {
	const list: HostRoutine[] = [];
	const add = (
		name: string,
		signature: string,
		routine: RaiserHostFn,
	): void => {
		list.push({ name: name, signature: signature, routine: routine });
	};
	add(
		"haro.read",
		"(string, string) => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			boxString(
				call,
				untrack((): string =>
					read(
						servedSurface(),
						unboxString(call, a[0]),
						unboxString(call, a[1]),
					),
				),
			),
	);
	add(
		"haro.paneText",
		"(string) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const promise = hostPromise(call);
			const _reading = settlePaneText(
				paneOf(unboxString(call, a[0])),
				promise,
			);
			return hostPromiseValue(promise);
		},
	);
	add(
		"haro.run",
		"(string) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			run(unboxString(call, a[0]));
			return boxVoid();
		},
	);
	add(
		"haro.store",
		"(string, string) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			servedSurface().store.set(
				unboxString(call, a[0]),
				unboxString(call, a[1]),
			);
			return boxVoid();
		},
	);
	add(
		"haro.openInbox",
		"(string) => int32",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			boxInt(openInbox(unboxString(call, a[0]), servedGeneration())),
	);
	add(
		"haro.nextCommand",
		"(int32) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const promise = hostPromise(call);
			const inbox = unboxInt(a[0]) as int32;
			const waiting = awaitCommand(inbox, (command: string): void => {
				resolveHostPromise(promise, hostString(command));
			});
			if (!waiting.ok) {
				rejectHostPromise(promise, waiting.error);
			}
			return hostPromiseValue(promise);
		},
	);
	add(
		"haro.closeInbox",
		"(int32) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			closeInbox(unboxInt(a[0]) as int32);
			return boxVoid();
		},
	);
	add(
		"haro.overlay.open",
		"(string) => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const v = overlayOwner("openOverlay");
			return boxString(call, openOverlay(v, unboxString(call, a[0])));
		},
	);
	add(
		"haro.overlay.close",
		"(string) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			overlayOwner("closeOverlay").dismissPopup(unboxString(call, a[0]));
			return boxVoid();
		},
	);
	add(
		"haro.toast.post",
		"(string, string) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			overlayOwner("notify").notify(
				unboxString(call, a[0]),
				unboxString(call, a[1]),
			);
			return boxVoid();
		},
	);
	add(
		"haro.toast.dismiss",
		"(string) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			overlayOwner("dismissToast").dismissToast(unboxString(call, a[0]));
			return boxVoid();
		},
	);
	return list;
}
