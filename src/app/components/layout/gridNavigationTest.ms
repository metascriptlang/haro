import { createSignal } from "../../../../../neon/src/core/signal";
import { flush } from "../../../../../neon/src/core/runtime";
import { PixelRatio } from "../../../../../neon/src/api/pixelRatio";
import { element } from "../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../neon/src/components/primitives";
import { render } from "../../../../../neon/src/render/host";
import { voidHost } from "../features/workspace/chromeTestSupport";
import { GridNavigation } from "./gridNavigation";

test "window resize gives spare pixels to both sides of navigation and whole rows to the terminal" {
	const vh = voidHost();
	const [bar, setBar] = createSignal<float64>(32);
	const [row, setRow] = createSignal<float64>(20);
	const dispose = render(element(<GridNavigation rowHeight={row} reserved={14}
		bar={() => <View style={{ width: 33, height: bar() }} />}
		body={() => <View style={{ flexGrow: 1, paddingTop: 14 }}>
			<View style={{ width: 37, flexGrow: 1 }} /></View>} />),
		vh.host, vh.root);
	try {
		const scale = PixelRatio.get();
		for (const base of [32, 57]) {
			setBar(base);
			for (const cell of [16, 20]) {
				setRow(cell);
				for (const room of [200, 201, 217, 220, 199]) {
					flush();
					vh.layout(300.0, (base + 14 + room) as float32, scale as float32);
					const boxes = vh.tree.nodes.flatMap((n) => n !== null &&
						(n.style?.width == 33 || n.style?.width == 37)
						? [vh.describe(n)] : []);
					assert boxes.length == 2;
					const [nav, terminal] = boxes;
					const below = terminal.y - 14 - (nav.y + nav.h);
					assert Math.abs(nav.y - below) * scale <= 1,
						`padding ${nav.y} vs ${below}`;
					assert terminal.h == room - room % cell,
						`grid ${terminal.h} of ${room}`;
				}
			}
		}
	} finally { dispose(); }
}
