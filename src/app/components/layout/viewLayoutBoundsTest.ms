import { View } from "../../../../../neon/src/components/primitives";
import { flush } from "../../../../../neon/src/core/runtime";
import { element } from "../../../../../neon/src/macros/ui/element";
import { createVoidHost } from "../../../../../neon/src/platform/void/host";
import { render } from "../../../../../neon/src/render/host";
import { HaroLayout } from "../../../surface/viewLayout";
import { LayoutView } from "./viewLayout";
import { Accessor, accessor } from "../../../../../neon/src/core/signal";
import { ViewTheme } from "../../../surface/sidebar";

const PLAIN_THEME: Accessor<ViewTheme> = accessor((): ViewTheme => ({ foreground: "#eeeeee", background: "#111111", accent: "#7aa2f7", dim: "#555555" }));

test "bounds clamp the split axis without truncating the active stack body" {
	const root: HaroLayout = { kind: "row", maxSize: 10, children: [
		{ kind: "stack", px: 240, maxSize: 150, children: [
			{ kind: "block", view: "sessions", background: "#112233", maxSize: 10 },
		] },
		{ kind: "column", children: [
			{ kind: "block", view: "agents", background: "#223344", px: 30, minSize: 110 },
			{ kind: "block", view: "status", background: "#334455" },
		] },
	] };
	const host = createVoidHost();
	const dispose = render(element(<LayoutView theme={PLAIN_THEME} node={root} block={() => <View />} />),
		host.host, host.root);
	try {
		flush();
		host.layout(600, 400);
		const box = (color: string) => {
			const nodes = host.tree.nodes.flatMap(n =>
				n !== null && n.style?.backgroundColor == color ? [host.describe(n)] : []);
			assert nodes.length == 1, `expected one block ${color}, got ${nodes.length}`;
			return nodes[0];
		};
		const body = box("#112233");
		const top = box("#223344");
		const rest = box("#334455");
		assert body.w == 150 && body.h == 400, `stack body: ${body.w}x${body.h}`;
		assert top.x == 150 && top.w == 450 && top.h == 110,
			`column top: ${top.x},${top.y} ${top.w}x${top.h}`;
		assert rest.x == 150 && rest.y == 110 && rest.w == 450 && rest.h == 290,
			`remaining space: ${rest.x},${rest.y} ${rest.w}x${rest.h}`;
	} finally { dispose(); }
}
