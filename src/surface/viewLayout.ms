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
