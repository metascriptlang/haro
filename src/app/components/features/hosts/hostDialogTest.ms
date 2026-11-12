import { accessor } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode,
	MockNode,
	fireEventWith,
	mockHost,
	mockNode,
	mockToString,
	render,
} from "../../../../../../neon/src/render/host";
import { CellMetrics } from "../../ui/cellText";
import { HostAsk, HostDialog, HostDialogModel, askAdd, open, shut } from "./hostDialog";

function button(node: MockNode, label: string): MockNode | null {
	if (node.events.some((e): boolean => e.name == "onPress") &&
		mockToString(node).includes(`>${label}<`)) { return node; }
	for (const child of node.children) {
		const found = button(child, label);
		if (found !== null) { return found; }
	}
	return null;
}

test "the host dialog submits arguments and reads the command's error state" {
	const model = HostDialogModel.open();
	model.askAdd();
	model.label = "build";
	model.address = "user@build";
	const metrics: CellMetrics = {
		fontSize: accessor((): number => 14),
		fontFamily: accessor((): string => "monospace"),
		cellWidth: accessor((): number => 8),
		rowHeight: accessor((): number => 16),
	};
	const host = mockHost();
	const root = mockNode("root");
	let submitted = "";
	let accept = false;
	const dispose = render(element(<HostDialog
		model={model}
		metrics={metrics}
		onPick={(id: int32): void => {}}
		onAdd={(label: string, address: string): void => {
			submitted = `${label}:${address}`;
			model.setError(accept ? "" : "declined");
			if (accept) { model.shut(); }
		}}
		onClose={(): void => { model.shut(); }}
	/>), host, root as unknown as HostNode);
	try {
		const add = button(root, "Add");
		assert add !== null, mockToString(root);
		if (add === null) { return; }
		fireEventWith(add, "onPress", neonEvent("click"));
		flush();
		assert submitted == "build:user@build", submitted;
		assert model.ask() == HostAsk.Add;
		assert model.error() == "declined";
		assert mockToString(root).includes("declined");
		accept = true;
		fireEventWith(add, "onPress", neonEvent("click"));
		flush();
		assert model.ask() == HostAsk.Closed;
		assert model.error() == "";
	} finally { dispose(); }
}
