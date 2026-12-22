import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../neon/src/core/signal";
import { LayoutTweak } from "../../surface/viewLayout";
import { ViewStore } from "../../surface/surface";

const LAYOUT_TWEAKS_KEY = "layout.tweaks";

export interface LayoutTweaksModel {
	store: ViewStore;
	all: Accessor<LayoutTweak[]>;
	setAll: Setter<LayoutTweak[]>;
}

function storedTweaks(
	store: ViewStore,
	note: (line: string) => void,
): LayoutTweak[] {
	const text = store.get(LAYOUT_TWEAKS_KEY);
	if (text === null) { return []; }
	const parsed = JSON.parse<LayoutTweak[]>(text);
	if (!parsed.ok) {
		note(
			`view store: ${LAYOUT_TWEAKS_KEY} is not a list of ` +
				`layout tweaks (${parsed.error}); ignored`,
		);
		return [];
	}
	return parsed.value;
}

export function open(
	this typeof LayoutTweaksModel,
	store: ViewStore,
	note: (line: string) => void,
): LayoutTweaksModel {
	const [all, setAll] = createSignal<LayoutTweak[]>(storedTweaks(store, note));
	return { store, all, setAll };
}

export function keep(this t: LayoutTweaksModel, tweaks: LayoutTweak[]): void {
	t.setAll(tweaks);
	t.store.set(LAYOUT_TWEAKS_KEY, JSON.stringify(tweaks));
}
