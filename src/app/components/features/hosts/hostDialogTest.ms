import { accessor } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, fireEventWith, mockHost, mockNode, mockToString, render,
} from "../../../../../../neon/src/render/host";
import { AppCommand, AppCommandKind, HostDialogView } from "../../../../surface/surface";
import { eventNodes, mockSurface, namedButton } from "../../../surfaceTestSupport";
import {
	HostAsk, HostDialogModel, accept, askAdd, editAddress, editLabel,
	hostDialogView, open, refuse,
} from "./hostDialogModel";
import { HostDialog } from "./hostDialog";

test "host inputs dispatch edits and submission reads command-owned drafts and errors" {
	const model = HostDialogModel.open();
	model.askAdd();
	const h = mockSurface();
	h.hostDialog = accessor((): HostDialogView => model.hostDialogView());
	const commands: AppCommand[] = [];
	let applyEdits = false;
	let submitted = "";
	let accepting = false;
	h.run = (c: AppCommand): void => {
		commands.push(c);
		match (c.kind) {
			AppCommandKind.EditHostLabel => { if (applyEdits) { model.editLabel(c.label); } },
			AppCommandKind.EditHostAddress => { if (applyEdits) { model.editAddress(c.address); } },
			AppCommandKind.SubmitHost => {
				submitted = `${c.label}:${c.address}`;
				if (accepting) {
					model.accept();
				} else {
					model.refuse("declined");
				}
			},
			_ => { throw new Error(`unexpected command ${c.kind.toString()}`); },
		}
	};
	const root = mockNode("root");
	const dispose = render(element(<HostDialog haro={h} />), mockHost(), root as unknown as HostNode);
	try {
		const inputs = eventNodes(root, "onChangeText");
		assert inputs.length == 2;
		const label = neonEvent("change");
		label.value = "build";
		fireEventWith(inputs[0], "onChangeText", label);
		flush();
		assert model.label() == "";
		assert commands.length == 1;
		assert commands[0].kind == AppCommandKind.EditHostLabel;
		applyEdits = true;
		fireEventWith(inputs[0], "onChangeText", label);
		const address = neonEvent("change");
		address.value = "user@build";
		fireEventWith(inputs[1], "onChangeText", address);
		flush();
		assert model.label() == "build" && model.address() == "user@build";
		const add = namedButton(root, "Add");
		fireEventWith(add, "onPress", neonEvent("click"));
		flush();
		assert submitted == "build:user@build", submitted;
		assert model.ask() == HostAsk.Add;
		assert model.error() == "declined";
		assert mockToString(root).includes("declined");
		accepting = true;
		fireEventWith(add, "onPress", neonEvent("click"));
		flush();
		assert model.ask() == HostAsk.Closed;
		assert model.error() == "";
	} finally { dispose(); }
}
