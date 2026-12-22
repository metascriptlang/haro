import { NeonNode } from "../../../../../../neon/src/render/node";
import { For } from "../../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../../neon/src/components/primitives";
import { Style } from "../../../../../../neon/src/render/style";
import {
	GuestProgram,
	GuestSlot,
	hostString,
} from "../../../../../../neon/src/platform/raiser/native";
import { UserViews } from "../../../views/userViews";

// The slot gets a View of its own: a GuestSlot whose markers share a parent with
// a Show's markers makes the guest's after-reload handler throw, and the fresh
// reload after it stops the process
// (.inbox/neon/2026-11-24-haro-guest-views-need-live-props-and-callback-props.md §Slot under Show).
const ROW_BOX: Style = {
	flexDirection: "row",
	alignItems: "center",
	flexGrow: 1,
	minWidth: 0,
};

function programsFor(v: UserViews, name: string): GuestProgram[] {
	const names = v.names();
	const runner = v.runner;
	return runner !== null && names.includes(name) ? [runner] : [];
}

export function Overridable(props: {
	views: UserViews | null;
	name: string;
	input?: string;
	fallback: () => NeonNode;
	box?: Style;
}): NeonNode {
	const v = props.views;
	if (v === null) {
		return props.fallback();
	}
	return <For each={programsFor(v, props.name)} fallback={props.fallback()}>
		{(program: GuestProgram): NeonNode => <View style={props.box ?? ROW_BOX}>
			{GuestSlot({
				program,
				view: "mountView",
				args: [hostString(props.name), hostString(props.input ?? "{}")],
				fallback: props.fallback(),
			})}
		</View>}
	</For>;
}

export function PopupSlot(props: {
	views: UserViews | null;
	id: string;
	name: string;
	input: string;
	fallback: () => NeonNode;
}): NeonNode {
	const runner = props.views?.runner ?? null;
	if (runner === null) {
		return props.fallback();
	}
	return GuestSlot({
		program: runner,
		view: "mountPopup",
		args: [
			hostString(props.name),
			hostString(props.input),
			hostString(props.id),
		],
		fallback: props.fallback(),
	});
}
