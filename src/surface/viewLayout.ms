import { parseColor } from "../../../neon/src/components/svg/color";
import { ViewTheme } from "./sidebar";

export interface LayoutBorder {
	width: float64;
	color: string;
}

export interface HaroLayout {
	kind: "row" | "column" | "stack" | "block";
	id?: string;
	view?: string;
	input?: string;
	children?: HaroLayout[];
	active?: string;
	px?: float64;
	weight?: float64;
	hidden?: boolean;
	gap?: float64;
	padding?: float64;
	background?: string;
	border?: LayoutBorder;
	radius?: float64;
	minSize?: float64;
	maxSize?: float64;
}

export const SHIPPED_VIEWS: string[] = [
	"brand", "tabs", "sessions", "agents", "terminals", "status",
	"topBar", "sidebar", "statusBar",
];

export const THEME_COLOURS: string[] = ["foreground", "background", "accent", "dim"];

export function layoutColour(value: string | null, theme: ViewTheme): string | null {
	// Parked: the null check before the match is the compiler card
	// 2026-11-01-match-on-a-nullable-string-scrutinee-throws-internal-equality; match on value directly once it lands.
	if (value === null) { return null; }
	return match (value) {
		"foreground" => theme.foreground,
		"background" => theme.background,
		"accent" => theme.accent,
		"dim" => theme.dim,
		_ => value,
	};
}

export function checkLayout(root: HaroLayout, names: string[]): Result<void, string> {
	const ids = new Set<string>();
	function visit(node: HaroLayout, path: string): Result<void, string> {
		const id = node.id;
		if (id !== null) {
			if (id == "" || ids.has(id)) {
				return Result.err(`${path}: empty or duplicate layout id '${id}'`);
			}
			ids.add(id);
		}
		const at = id ?? path;
		if (node.px !== null && node.weight !== null) {
			return Result.err(`${at}: choose px or weight, not both`);
		}
		for (const n of [node.px, node.gap, node.padding, node.radius, node.border?.width, node.minSize, node.maxSize]) {
			if (n !== null && (!Number.isFinite(n) || n < 0)) {
				return Result.err(`${at}: dimensions must be finite and non-negative`);
			}
		}
		for (const colour of [node.background, node.border?.color]) {
			if (colour !== null && !THEME_COLOURS.includes(colour) && !parseColor(colour).ok) {
				return Result.err(`${at}: '${colour}' is neither a theme colour (${THEME_COLOURS.join(", ")}) nor a CSS colour`);
			}
		}
		const weight = node.weight;
		if (weight !== null && (!Number.isFinite(weight) || weight <= 0)) {
			return Result.err(`${at}: weight must be finite and positive`);
		}
		const minSize = node.minSize;
		const maxSize = node.maxSize;
		if (minSize !== null && maxSize !== null && minSize > maxSize) {
			return Result.err(`${at}: minSize must not exceed maxSize`);
		}
		const view = node.view;
		const children = node.children;
		if (node.active !== null && node.kind != "stack") {
			return Result.err(`${at}: only a stack can select an active child`);
		}
		if (node.kind == "block") {
			if (children !== null) { return Result.err(`${at}: a block cannot have children`); }
			if (view === null || (!SHIPPED_VIEWS.includes(view) && !names.includes(view))) {
				return Result.err(`${at}: unknown view '${view ?? ""}'`);
			}
			return Result.ok(null);
		}
		if (node.input !== null) { return Result.err(`${at}: only a block can have view input`); }
		if (view !== null || children === null) {
			return Result.err(`${at}: ${node.kind} needs children instead of a view`);
		}
		if (node.active !== null && !children.some((c: HaroLayout): boolean => c.id == node.active)) {
			return Result.err(`${at}: '${node.active}' is not a child of this stack`);
		}
		for (let i = 0; i < children.length; i++) {
			try visit(children[i], `${at}.children[${i}]`);
		}
		return Result.ok(null);
	}
	return visit(root, "layout");
}

export interface LayoutTweak {
	id: string;
	hidden: boolean | null;
	active: string | null;
	px: float64 | null;
	weight: float64 | null;
}

function nodeById(node: HaroLayout, id: string): HaroLayout | null {
	if (node.id == id) { return node; }
	for (const child of node.children ?? []) {
		const found = nodeById(child, id);
		if (found !== null) { return found; }
	}
	return null;
}

export function tweakedLayout(node: HaroLayout, tweaks: LayoutTweak[]): HaroLayout {
	const t = node.id === null ? null : tweaks.find((x: LayoutTweak): boolean => x.id == node.id);
	const children = node.children === null ? null
		: node.children.map((child: HaroLayout): HaroLayout => tweakedLayout(child, tweaks));
	if (t === null) { return { ...node, children }; }
	const sized = t.px !== null || t.weight !== null;
	return {
		...node, children,
		hidden: t.hidden ?? node.hidden,
		active: t.active ?? node.active,
		px: sized ? t.px : node.px,
		weight: sized ? t.weight : node.weight,
	};
}

function tweakOf(tweaks: LayoutTweak[], id: string): LayoutTweak {
	return tweaks.find((x: LayoutTweak): boolean => x.id == id)
		?? { id, hidden: null, active: null, px: null, weight: null };
}

function replaced(tweaks: LayoutTweak[], next: LayoutTweak): LayoutTweak[] {
	return [...tweaks.filter((x: LayoutTweak): boolean => x.id != next.id), next];
}

function shownNode(root: HaroLayout | null, tweaks: LayoutTweak[], id: string): Result<HaroLayout, string> {
	if (root === null) { return Result.err(`no layout in views.ms has a node '${id}'`); }
	const node = nodeById(tweakedLayout(root, tweaks), id);
	if (node === null) { return Result.err(`the layout has no node '${id}'`); }
	return Result.ok(node);
}

export function hideLayoutNode(
	root: HaroLayout | null, tweaks: LayoutTweak[], id: string, hidden: boolean | null,
): Result<LayoutTweak[], string> {
	const node = try shownNode(root, tweaks, id);
	return Result.ok(replaced(tweaks, { ...tweakOf(tweaks, id), hidden: hidden ?? !(node.hidden ?? false) }));
}

export function selectLayoutChild(
	root: HaroLayout | null, tweaks: LayoutTweak[], stack: string, child: string,
): Result<LayoutTweak[], string> {
	const node = try shownNode(root, tweaks, stack);
	if (node.kind != "stack") { return Result.err(`'${stack}' is a ${node.kind}, not a stack`); }
	if (!(node.children ?? []).some((c: HaroLayout): boolean => c.id == child)) {
		return Result.err(`'${child}' is not a child of the stack '${stack}'`);
	}
	return Result.ok(replaced(tweaks, { ...tweakOf(tweaks, stack), active: child }));
}

export function resizeLayoutNode(
	root: HaroLayout | null, tweaks: LayoutTweak[], id: string, px: float64 | null, weight: float64 | null,
): Result<LayoutTweak[], string> {
	const _node = try shownNode(root, tweaks, id);
	if ((px === null) == (weight === null)) { return Result.err(`resize '${id}': give px or weight, not both or neither`); }
	if (px !== null && (!Number.isFinite(px) || px < 0)) { return Result.err(`resize '${id}': px must be finite and non-negative`); }
	if (weight !== null && (!Number.isFinite(weight) || weight <= 0)) { return Result.err(`resize '${id}': weight must be finite and positive`); }
	return Result.ok(replaced(tweaks, { ...tweakOf(tweaks, id), px, weight }));
}

function sample(): HaroLayout {
	return { kind: "row", id: "root", children: [
		{ kind: "block", id: "side", view: "sessions", px: 268 },
		{ kind: "column", id: "panel", hidden: true, weight: 1, children: [
			{ kind: "stack", id: "pages", active: "files", children: [
				{ kind: "block", id: "files", view: "files" },
				{ kind: "block", id: "inbox", view: "inbox" },
			] },
		] },
	] };
}

test "a layout node toggles, shows and hides, and the tweak wins over the file" {
	const root = sample();
	const shown = hideLayoutNode(root, [], "panel", null);
	assert shown.ok, shown.ok ? "" : shown.error;
	assert nodeById(tweakedLayout(root, shown.value), "panel")!.hidden == false;
	const again = hideLayoutNode(root, shown.value, "panel", null);
	assert again.ok && nodeById(tweakedLayout(root, again.value), "panel")!.hidden == true;
	const hidden = hideLayoutNode(root, [], "side", true);
	assert hidden.ok && nodeById(tweakedLayout(root, hidden.value), "side")!.hidden == true;
	assert again.ok && again.value.length == 1;
}

test "a stack selects only one of its own children" {
	const root = sample();
	const picked = selectLayoutChild(root, [], "pages", "inbox");
	assert picked.ok && nodeById(tweakedLayout(root, picked.value), "pages")!.active == "inbox";
	const stranger = selectLayoutChild(root, [], "pages", "side");
	assert !stranger.ok && stranger.error.includes("not a child"), stranger.ok ? "picked" : stranger.error;
	const notStack = selectLayoutChild(root, [], "panel", "pages");
	assert !notStack.ok && notStack.error.includes("not a stack"), notStack.ok ? "picked" : notStack.error;
}

test "a resize sets px or weight and replaces the other" {
	const root = sample();
	const wide = resizeLayoutNode(root, [], "side", null, 2);
	assert wide.ok;
	const side = nodeById(tweakedLayout(root, wide.value), "side")!;
	assert side.weight == 2 && side.px === null;
	const both = resizeLayoutNode(root, [], "side", 10, 2);
	assert !both.ok && both.error.includes("not both"), both.ok ? "resized" : both.error;
	const negative = resizeLayoutNode(root, [], "side", -1, null);
	assert !negative.ok;
}

test "a node the layout lacks is named in the error" {
	const missing = hideLayoutNode(sample(), [], "nowhere", null);
	assert !missing.ok && missing.error.includes("'nowhere'"), missing.ok ? "hidden" : missing.error;
	const none = hideLayoutNode(null, [], "panel", null);
	assert !none.ok && none.error.includes("views.ms"), none.ok ? "hidden" : none.error;
}

test "a layout colour is a theme colour name or a CSS colour, and anything else is refused by name" {
	const theme: ViewTheme = { foreground: "#eeeeee", background: "#111111", accent: "#7aa2f7", dim: "#555555" };
	assert layoutColour("accent", theme) == "#7aa2f7";
	assert layoutColour("dim", theme) == "#555555";
	assert layoutColour("#123456", theme) == "#123456";
	assert layoutColour(null, theme) === null;
	for (const ok of ["accent", "foreground", "#123456", "transparent", "rgba(0, 0, 0, 0.5)"]) {
		const r = checkLayout({ kind: "column", background: ok, children: [{ kind: "block", view: "sessions" }] }, []);
		assert r.ok, r.ok ? "" : r.error;
	}
	const typo = checkLayout({ kind: "column", id: "side", border: { width: 1, color: "acent" },
		children: [{ kind: "block", view: "sessions" }] }, []);
	assert !typo.ok && typo.error.includes("side: 'acent' is neither a theme colour"), typo.ok ? "accepted" : typo.error;
}
