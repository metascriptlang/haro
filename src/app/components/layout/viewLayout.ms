import { View } from "../../../../../neon/src/components/primitives";
import { createMemo } from "../../../../../neon/src/core/memo";
import { Accessor } from "../../../../../neon/src/core/signal";
import { For, ForKeyedBy, Show } from "../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../neon/src/render/node";
import { Style } from "../../../../../neon/src/render/style";
import { ViewTheme } from "../../../surface/sidebar";
import { HaroLayout, layoutColour } from "../../../surface/viewLayout";

struct Child {
	key: string;
	node: HaroLayout;
	selected: boolean;
}

function children(node: HaroLayout): Child[] {
	const all = node.children ?? [];
	const active = node.active;
	const preferred = active === null ? -1 : all.findIndex(child => child.id == active && !child.hidden);
	const selected = preferred >= 0 ? preferred : all.findIndex(child => !child.hidden);
	return all.map((child, index): Child => ({
		key: child.id === null ? `position:${index}` : `id:${child.id}`,
		node: child,
		selected: node.kind != "stack" || index == selected,
	}));
}

function box(node: HaroLayout, shown: boolean, parentAxis: "row" | "column" | null, theme: ViewTheme): Style {
	return {
		display: shown ? "flex" : "none",
		flexDirection: node.kind == "row" ? "row" : "column",
		flexGrow: node.px === null ? node.weight ?? 1 : 0,
		flexBasis: node.px ?? 0, flexShrink: 0,
		minWidth: parentAxis == "row" ? node.minSize ?? 0 : 0,
		minHeight: parentAxis == "column" ? node.minSize ?? 0 : 0,
		maxWidth: parentAxis == "row" ? node.maxSize : null,
		maxHeight: parentAxis == "column" ? node.maxSize : null,
		gap: node.gap, padding: node.padding, backgroundColor: layoutColour(node.background, theme),
		borderWidth: node.border?.width, borderColor: layoutColour(node.border?.color ?? null, theme),
		borderRadius: node.radius, overflow: "hidden",
	};
}

export function LayoutView(props: {
	node: Accessor<HaroLayout>;
	block: (name: string, input: string) => NeonNode;
	theme: Accessor<ViewTheme>;
	selected?: Accessor<boolean>;
	parentAxis?: Accessor<"row" | "column" | null>;
}): NeonNode {
	const shown = (): boolean =>
		(props.selected?.() ?? true) && !props.node().hidden;
	const visited = createMemo<boolean>(was => was === true || shown());
	const names = (): string[] => {
		const view = props.node().view;
		return view === null ? [] : [view];
	};
	const childAxis = (): "row" | "column" | null => {
		const k = props.node().kind;
		return k == "row" ? "row" : k == "column" ? "column" : null;
	};
	return <View style={box(props.node(), shown(), props.parentAxis?.() ?? null, props.theme())}>
		<Show when={visited()}>
			<For each={names()}>{(name: string): NeonNode =>
				<For each={[props.node().input ?? "{}"]}>{(input: string): NeonNode => props.block(name, input)}</For>}
			</For>
			<ForKeyedBy each={children(props.node())} keyed={(c: Child) => c.key}
				usesIndex={false}>
				{(child: Accessor<Child>): NeonNode =>
					<LayoutView node={child().node} block={props.block} theme={props.theme}
						selected={shown() && child().selected}
						parentAxis={childAxis()} />}
			</ForKeyedBy>
		</Show>
	</View>;
}
