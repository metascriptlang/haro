import { Accessor, createSignal, untrack } from "../../../../../neon/src/core/signal";
import { onSettled } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";
import { flush } from "../../../../../neon/src/core/runtime";
import { element } from "../../../../../neon/src/macros/ui/element";
import { render } from "../../../../../neon/src/render/host";
import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent, neonEvent } from "../../../../../neon/src/render/event";
import { View, ViewHandle } from "../../../../../neon/src/components/primitives";
import { createVoidHostWith } from "../../../../../neon/src/platform/void/host";
import { Scene2D } from "../../../../../void/src/void2d/node";
import { create } from "../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../void/src/void2d/types";
import { DEFAULT_FONT } from "../../../../../void/src/void2d/font";
import { registerChromeFont } from "../ui/chromeText";
import { PopupEntry, PopupStack } from "./popupStack";

test "popup stack: Escape closes top only, state retained, focus chain intact" {
	registerChromeFont();

	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const [entries, setEntries] = createSignal<PopupEntry[]>([]);
	const dismissed: string[] = [];
	let restores = 0;

	// focusBg is set by the background view's ref callback so the test body
	// calls a typed function and avoids a nullable narrowing error.
	let focusBg: () => void = (): void => {};
	const bgKeys: string[] = [];

	let aMountCount = 0;
	let bChildHandle: ViewHandle | null = null;
	const bChildKeys: string[] = [];

	let windowReleases = 0;
	const dispose = render(element(<View style={{ flexGrow: 1 }}
		onPointerUp={(e: NeonEvent): void => { windowReleases++; focusBg(); }}>
		<View focusable
			ref={(h: ViewHandle): void => { focusBg = (): void => { h.focus(); }; }}
			onKeyDown={(e: NeonEvent): void => { bgKeys.push(e.code); }} />
		<PopupStack
			entries={entries}
			dismiss={(id: string): void => {
				setEntries(entries().filter((e: PopupEntry): boolean => e.id !== id));
				dismissed.push(id);
			}}
			restore={(): void => { restores++; focusBg(); }}>
			{(entry: Accessor<PopupEntry>): NeonNode => {
				if (untrack((): string => entry().id) === "A") {
					aMountCount++;
					return <View style={{ width: 100, height: 100 }} />;
				} else {
					onSettled((): Cleanup | null => { bChildHandle?.focus(); return null; });
					return <View focusable
						ref={(h: ViewHandle): void => { bChildHandle = h; }}
						onKeyDown={(e: NeonEvent): void => { bChildKeys.push(e.code); }}
						style={{ width: 100, height: 100 }} />;
				}
			}}
		</PopupStack>
	</View>), vh.host, vh.root);

	const layout = (): void => {
		flush();
		vh.layout(600 as float32, 400 as float32);
		flush();
		vh.layout(600 as float32, 400 as float32);
	};

	const press = (code: string): void => {
		const e = neonEvent("keydown");
		e.code = code;
		vh.keyDown(e);
		layout();
	};

	try {
		layout();
		vh.pointerDown(300, 200, 1);
		vh.pointerUp(300, 200, 1);
		layout();
		assert windowReleases == 1, "window received pointer release before any popup";

		// Baseline: a key reaches the background before any popup opens.
		press("KeyZ");
		assert bgKeys.join(",") === "KeyZ", "baseline: background received KeyZ before any popup";

		// Push A.
		setEntries([{ id: "A" }]);
		layout();
		assert aMountCount === 1, "A's render ran once on push";

		// Push B on top of A.
		setEntries([{ id: "A" }, { id: "B" }]);
		layout();
		assert aMountCount === 1, "A's state retained; not remounted when B opened";

		// B's interactive guest is focused; it receives KeyQ; background still at baseline.
		press("KeyQ");
		assert bChildKeys.join(",") === "KeyQ", "B's interactive guest received KeyQ";
		assert bgKeys.join(",") === "KeyZ", "background still at baseline during B";

		// Escape closes B only; Escape stops at B's layer and does not reach A or background.
		press("Escape");
		assert dismissed.join(",") === "B", "Escape closed only B";
		assert aMountCount === 1, "A's state retained after B closed";

		// Pointer release inside the popup overlay must not leak keyboard focus to the terminal.
		// A's layer container covers the full viewport (position absolute 0 0 0 0).
		vh.pointerDown(300 as float32, 200 as float32, 1);
		flush();
		vh.pointerUp(300 as float32, 200 as float32, 1);
		layout();

		// A's layer still holds focus after pointer release; background still at baseline.
		assert windowReleases == 1, "popup release reached window focus handler";
		const bLenAfterClose = bChildKeys.length;
		press("KeyW");
		assert bChildKeys.length === bLenAfterClose, "B's guest (gone) did not receive KeyW";
		assert bgKeys.join(",") === "KeyZ", "background at baseline; pointer release did not steal focus";

		// Lower popup (A, now topmost) receives its own Escape once the top is gone.
		press("Escape");
		assert dismissed.join(",") === "B,A", "Escape closed A (lower popup received Esc once top closed)";
		assert restores === 1, "restore called once when stack emptied";

		// Background receives next key; neither Escape leaked through.
		press("KeyE");
		assert bgKeys.join(",") === "KeyZ,KeyE", "background received KeyE after restore; no leaked Escape";
	} finally {
		dispose();
	}
}
