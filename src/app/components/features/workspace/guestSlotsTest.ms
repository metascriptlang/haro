import { ensureDir, realpath, removeAll, writeFile } from "std/fs";
import { homeDir } from "std/os";
import { cwd } from "std/process";
import { accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, fireEventWith, mockHost, mockNode, mockToString, render,
} from "../../../../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, FrameView, HostId, HostPane, PaneId, ICON_CLOSE,
} from "../../../../surface/surface";
import { eventNodes, mockSurface } from "../../../surfaceTestSupport";
import { close, reload } from "../../../views/reload";
import { UserViews, ViewSources } from "../../../views/userViews";
import { paneHeaderSlot } from "./guestSlots";
import { PaneFrame } from "./paneFrame";
import { pressIcon, twoPanes } from "./paneTestSupport";

function sourcesFor(name: string): ViewSources {
	const dir = `${cwd()}/out/guestSlotsTest/${name}`;
	const _gone = removeAll(dir);
	if (!ensureDir(`${dir}/config`).ok) {
		throw new Error(`cannot create ${dir}/config`);
	}
	return {
		file: `${dir}/config/views.ms`,
		api: `${cwd()}/assets/haro`,
		neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	};
}

test "pane header registered via UserViews shows qualified pane ids and falls back to stock after deregistration" {
	const s = sourcesFor("paneHeader");
	const viewSrc = "import { HaroViews, NeonNode, View, Text, ViewProps } " +
		"from \"haro/views\";\n" +
		"function PaneHeaderView(props: ViewProps): NeonNode {\n" +
		"\treturn <View><Text>{props.input ?? \"\"}</Text></View>;\n" +
		"}\n" +
		"export const views: HaroViews = " +
		"{ other: PaneHeaderView, paneHeader: PaneHeaderView };\n";
	if (!writeFile(s.file, viewSrc).ok) {
		throw new Error(`cannot write ${s.file}`);
	}
	const views = new UserViews(s);
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const initial = twoPanes();
	const h = mockSurface();
	h.frame = accessor((): FrameView => initial);
	const commands: AppCommand[] = [];
	h.run = (c: AppCommand): void => { commands.push(c); };
	const built: HostPane[] = [];
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		header={paneHeaderSlot(views)}
		pane={(at: HostPane): NeonNode => {
			built.push(at);
			return <View style={{ flexGrow: 1 }} />;
		}} />),
		mockHost(), root as unknown as HostNode);
	try {
		flush();
		assert !mockToString(root).includes('"pane":'),
			`negative: stock before reload has no pane id: ${mockToString(root)}`;
		const loaded = views.reload();
		flush();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const str = mockToString(root);
		for (const id of [1, 2]) {
			const at: HostPane = { host: 7 as HostId, pane: id as PaneId };
			assert str.includes(JSON.stringify(at)),
				`missing ${JSON.stringify(at)}: ${str}`;
		}
		assert built.length == 2, `body mounts: ${built.length}`;
		const without = viewSrc.replace(", paneHeader: PaneHeaderView", "");
		assert writeFile(s.file, without).ok;
		const unloaded = views.reload();
		flush();
		assert unloaded.ok, unloaded.ok ? "" : unloaded.error;
		assert unloaded.value.join(",") == "other";
		const after = mockToString(root);
		assert !after.includes('"pane":'),
			`expected no pane ids after removal: ${after}`;
		const headers = eventNodes(root, "onPointerEnter");
		assert headers.length == 2, `expected 2 headers: ${headers.length}`;
		fireEventWith(headers[1], "onPointerEnter", neonEvent("pointerenter"));
		flush();
		assert mockToString(headers[1]).includes(ICON_CLOSE),
			`expected stock ICON_CLOSE after fallback: ${mockToString(headers[1])}`;
		pressIcon(headers[1], ICON_CLOSE);
		const closeCmd = commands[commands.length - 1];
		assert closeCmd.kind == AppCommandKind.ClosePane,
			`expected ClosePane: ${closeCmd.kind.toString()}`;
		if (closeCmd.kind == AppCommandKind.ClosePane) {
			const target: HostPane = { host: 7 as HostId, pane: 2 as PaneId };
			assert closeCmd.pane == target,
				`close target: ${JSON.stringify(closeCmd.pane)}`;
		}
		assert built.length == 2, `body mounts after reload: ${built.length}`;
		assert errors.length == 0, `unexpected errors: ${errors.join("\n")}`;
	} finally {
		dispose();
		views.close();
	}
}
