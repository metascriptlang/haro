import { Accessor, untrack } from "../../../../../neon/src/core/signal";
import { createEffect, onSettled } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";
import { For } from "../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { View, ViewHandle } from "../../../../../neon/src/components/primitives";

export struct PopupEntry {
	id: string;
}

export function PopupStack(props: {
	entries: Accessor<PopupEntry[]>;
	children: (entry: Accessor<PopupEntry>) => NeonNode;
	dismiss: (id: string) => void;
	restore: () => void;
}): NeonNode {
	createEffect(
		(): boolean => props.entries().length === 0,
		(empty: boolean, prev: boolean | null): Cleanup | null => {
			if (empty && prev === false) { props.restore(); }
			return null;
		}
	);

	return <For each={props.entries()} keyed={(e: PopupEntry): string => e.id}>
		{(entry: Accessor<PopupEntry>): NeonNode => {
			const id = untrack((): string => entry().id);
			const isTop = (): boolean => {
				const e = props.entries();
				return e.length > 0 && e[e.length - 1].id === id;
			};
			return <PopupLayer
				entry={entry()}
				isTop={isTop()}
				dismiss={(): void => props.dismiss(id)}
				render={props.children}
			/>;
		}}
	</For>;
}

function PopupLayer(props: {
	entry: Accessor<PopupEntry>;
	isTop: Accessor<boolean>;
	dismiss: () => void;
	render: (entry: Accessor<PopupEntry>) => NeonNode;
}): NeonNode {
	let handle: ViewHandle | null = null;

	onSettled((): Cleanup | null => {
		if (props.isTop()) { handle?.focus(); }
		return null;
	});

	createEffect(
		(): boolean => props.isTop(),
		(top: boolean, prev: boolean | null): Cleanup | null => {
			if (top && prev === false) { handle?.focus(); }
			return null;
		}
	);

	const key = (e: NeonEvent): void => {
		if (e.code === "Escape") {
			e.stopPropagation();
			props.dismiss();
		}
	};

	return <View
		style={{ position: "absolute", top: 0, left: 0, right: 0, bottom: 0 }}
		focusable
		ref={(h: ViewHandle): void => { handle = h; }}
		onPointerUp={(e: NeonEvent): void => { e.stopPropagation(); }}
		onKeyDown={key}>
		{props.render(props.entry)}
	</View>;
}
