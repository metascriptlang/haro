import { hostname } from "std/os";
import {
	Accessor,
	Setter,
	createSignal,
	untrack,
} from "../../../../neon/src/core/signal";
import { createEffect } from "../../../../neon/src/core/effect";
import { Cleanup } from "../../../../neon/src/core/types";
import {
	GuestProgram,
	callGuest,
	hostString,
} from "../../../../neon/src/platform/raiser/native";
import { OverlayAt, ToastProps } from "../../surface/dialog";
import { LinkClick } from "../../surface/frame";
import { HaroSurface, HostPane } from "../../surface/surface";
import { HaroLayout } from "../../surface/viewLayout";
import { fileUri, isLocalHost } from "../../term/pwd";
import { wrapped } from "./answers";
import { deliverCommand } from "./inbox";
import { GuestPopupEntry, ViewOverlays } from "./overlays";

export interface ViewSources {
	file: string;
	api: string;
	neon: string;
	metascript: string;
}

export struct ViewRegistry {
	names: string[];
	layout: HaroLayout | null;
	links: boolean;
}

const NO_VIEWS: ViewRegistry = { names: [], layout: null, links: false };

export class UserViews {
	readonly sources: ViewSources;
	compiler: GuestProgram | null = null;
	runner: GuestProgram | null = null;
	checker: GuestProgram | null = null;
	loaded: boolean = false;
	loadingViews: boolean = false;
	surface: HaroSurface | null = null;
	readonly layout: Accessor<HaroLayout | null>;
	private setLayout: Setter<HaroLayout | null>;
	layoutText: string = "null";
	readonly names: Accessor<string[]>;
	private setNames: Setter<string[]>;
	handlesLinks: boolean = false;
	readonly overlays: ViewOverlays = new ViewOverlays();
	readonly popups: Accessor<GuestPopupEntry[]>;
	readonly toasts: Accessor<ToastProps[]>;
	pointer: OverlayAt = { x: 0, y: 0 };
	stockNotify: (title: string, body: string, silent: boolean) => void = (
		title: string,
		body: string,
		silent: boolean,
	): void => {};
	onError: (message: string) => void = (message: string): void => {
		console.error(message);
	};

	constructor(sources: ViewSources) {
		this.sources = sources;
		const [layout, setLayout] = createSignal<HaroLayout | null>(null);
		this.layout = layout;
		this.setLayout = setLayout;
		const [names, setNames] = createSignal<string[]>([]);
		this.names = names;
		this.setNames = setNames;
		this.popups = this.overlays.popups;
		this.toasts = this.overlays.toasts;
	}

	show(registry: ViewRegistry): void {
		const text = JSON.stringify(registry.layout);
		if (this.layoutText != text) {
			this.layoutText = text;
			this.setLayout(registry.layout);
		}
		this.setNames(registry.names);
		this.handlesLinks = registry.links;
		this.overlays.keepOnly(registry.names);
	}

	showNone(): void {
		this.show(NO_VIEWS);
	}
}

export function gives(this v: UserViews, view: string): boolean {
	return untrack((): boolean => v.names().includes(view));
}

export function notify(
	this v: UserViews,
	title: string,
	body: string,
	silent: boolean = false,
): void {
	if (v.runner !== null && v.gives("toast")) {
		v.overlays.postToast(title, body);
	} else {
		v.stockNotify(title, body, silent);
	}
}

export function dismissToast(this v: UserViews, id: string): void {
	v.overlays.dismissToast(id);
}

export function dismissPopup(this v: UserViews, id: string): void {
	v.overlays.dismissPopup(id);
}

// A click views.ms answers "handled" stops there; "pass" goes to the stock
// opener, which keeps its own checks. A handler that throws or answers anything
// else stops the click and says why.
export function openLink(
	this v: UserViews,
	click: LinkClick,
	stock: () => void,
): void {
	const runner = v.runner;
	if (runner === null || !v.handlesLinks) {
		stock();
		return;
	}
	const asked = hostString(JSON.stringify(click));
	const answered = callGuest(runner, "linkClicked", [asked]);
	if (!answered.ok) {
		v.linkFailed(answered.error);
		return;
	}
	const answer = answered.value.text();
	match (answer) {
		"handled" => {
		},
		"pass" => {
			stock();
		},
		_ => {
			v.linkFailed(
				`answered "${answer}"; handleLink answers "handled" or "pass"`,
			);
		},
	};
}

function linkFailed(this v: UserViews, problem: string): void {
	v.onError(`views.ms handleLink: ${problem}`);
	v.notify("Link not opened", problem);
}

export function linkClickOf(uri: string, at: HostPane): LinkClick {
	const file = fileUri(uri);
	if (!file.ok) {
		return { uri, kind: "url", path: null, at };
	}
	const local = isLocalHost(file.value.host, hostname());
	return { uri, kind: "file", path: local ? file.value.path : null, at };
}

export function deliver(
	this v: UserViews,
	view: string,
	command: string,
): Result<void, string> {
	const runner = v.runner;
	if (runner === null || !v.gives(view)) {
		return Result.err(`${view}.${command}: views.ms gives no ${view} view`);
	}
	if (!deliverCommand(view, command, runner.generation)) {
		return Result.err(`${view}.${command}: the ${view} view is not shown`);
	}
	return Result.ok(null);
}

function surfaceText(h: HaroSurface): string {
	return [
		wrapped(h.hosts()),
		wrapped(h.theme()),
		wrapped(h.frame()),
		wrapped(h.titleBar()),
		wrapped(h.sidebarCols()),
		wrapped(h.sidebarShown()),
		wrapped(h.sidebarLeft()),
		wrapped(h.closePrompt()),
		wrapped(h.hostDialog()),
		wrapped(h.tabRename()),
		wrapped(h.agentFinder()),
		wrapped(h.resume()),
		wrapped(h.window()),
		wrapped(h.keys()),
		wrapped(h.settings()),
		wrapped(h.metrics.rowHeight()),
		wrapped(h.metrics.cellWidth()),
	].join("|");
}

export function watch(this v: UserViews, h: HaroSurface): void {
	v.surface = h;
	createEffect(
		(): string => surfaceText(h),
		(now: string, was: string | null): Cleanup | null => {
			const runner = v.runner;
			if (was !== null && v.loaded && runner !== null) {
				const told = callGuest(runner, "haroChanged", []);
				if (!told.ok) {
					v.onError(told.error);
				}
			}
			return null;
		},
	);
}
