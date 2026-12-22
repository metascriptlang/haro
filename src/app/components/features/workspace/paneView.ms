import { Accessor } from "../../../../../../neon/src/core/signal";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { View } from "../../../../../../neon/src/components/primitives";
import { HaroSurface, HostPane } from "../../../../surface/surface";
import { RunningPane } from "../../../panes";
import { CursorTrail } from "../../content/cursor";
import { Notice } from "../notice/notice";
import { PasteDialog } from "../paste/pasteDialog";
import { cancelDialog, confirmDialog } from "../terminal/paneEvents";
import { PaneModel } from "../terminal/paneModel";
import { TerminalPane } from "../terminal/terminalPane";

export type RunningAt = (at: HostPane) => RunningPane | null;

function modelAt(running: RunningAt, at: HostPane): PaneModel {
	const pane = running(at);
	if (pane === null) {
		throw new Error(`internal: pane ${at.pane as int32} ` +
			"is drawn before it runs");
	}
	return pane.model;
}

export function PaneView(props: {
	haro: HaroSurface;
	at: HostPane;
	running: RunningAt;
	placed: Accessor<boolean>;
	focused: Accessor<boolean>;
}): NeonNode {
	return <View style={{ flexGrow: 1 }}>
		<Show when={props.placed() && props.running(props.at) !== null}>
			<RunningPaneView haro={props.haro} at={props.at}
				running={props.running} focused={props.focused} />
		</Show>
	</View>;
}

function RunningPaneView(props: {
	haro: HaroSurface;
	at: HostPane;
	running: RunningAt;
	focused: Accessor<boolean>;
}): NeonNode {
	const m = modelAt(props.running, props.at);
	return <View style={{ flexGrow: 1 }}>
		<TerminalPane model={m} focused={props.focused} />
		<PasteDialog
			model={m.dialog}
			metrics={m.metrics}
			onConfirm={(): void => { m.confirmDialog(); }}
			onCancel={(): void => { m.cancelDialog(); }}
		/>
		<Notice haro={props.haro} pane={props.at} />
	</View>;
}

function PaneCursor(props: { at: HostPane; running: RunningAt }): NeonNode {
	return <CursorTrail model={modelAt(props.running, props.at).cursor} />;
}

// Every pane's cursor trail draws in one layer after all the panes, so a
// cursor travelling to another pane stays above the panes it crosses.
export function PaneCursors(props: {
	panes: Accessor<HostPane[]>;
	running: RunningAt;
}): NeonNode {
	const drawn = (): HostPane[] => props.panes()
		.filter((at: HostPane): boolean => props.running(at) !== null);
	const paneKey = (at: HostPane): string =>
		`${at.host as int32}:${at.pane as int32}`;
	return <For each={drawn()} keyed={paneKey}>
		{(at: Accessor<HostPane>): NeonNode =>
			<PaneCursor at={at()} running={props.running} />}
	</For>;
}
