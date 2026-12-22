import { Accessor } from "../../../../../../neon/src/core/signal";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import {
	NeonEvent,
	neonEvent,
} from "../../../../../../neon/src/render/event";
import {
	AppCommandKind,
	CLOSE_CANCEL,
	CLOSE_CONFIRM,
	CellText,
	DialogActions,
	DialogCard,
	HaroSurface,
	Line,
	ModalLayer,
	Reply,
	modsOf,
	replyToClose,
	spansOf,
} from "../../../../surface/surface";

function keyReply(e: NeonEvent): Reply {
	const mods = modsOf(e.mods);
	if (!mods.ok) { return Reply.Ignore; }
	return replyToClose(e.code, mods.value);
}

export function ConfirmClose(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const prompt = h.closePrompt;
	const confirm = (): void => { h.run({ kind: AppCommandKind.ConfirmClose }); };
	const cancel = (): void => { h.run({ kind: AppCommandKind.CancelClose }); };
	const key = (e: NeonEvent): void => {
		match (keyReply(e)) {
			Reply.Confirm => confirm(),
			Reply.Cancel => cancel(),
			Reply.Ignore => {},
		}
	};
	return <Show when={prompt().visible}>
		<ModalLayer>
			<DialogCard cols={prompt().cols} metrics={h.metrics}
				onKeyDown={key}>
				<For each={prompt().lines} keyed={false}>
					{(line: Accessor<Line>): NeonNode =>
						<CellText metrics={h.metrics} spans={spansOf(line())}
							widths={[]} />}
				</For>
				<DialogActions cancel={CLOSE_CANCEL} confirm={CLOSE_CONFIRM}
					buttonRadius={0} metrics={h.metrics} onCancel={cancel}
					onConfirm={confirm} />
			</DialogCard>
		</ModalLayer>
	</Show>;
}

function keyed(code: string, mask: number): NeonEvent {
	const e = neonEvent("keydown");
	e.code = code;
	e.mods = mask;
	return e;
}

test "enter alone confirms, escape alone cancels, other keys and bad masks are ignored" {
	assert keyReply(keyed("Enter", 0)) == Reply.Confirm;
	assert keyReply(keyed("NumpadEnter", 0)) == Reply.Confirm;
	assert keyReply(keyed("Escape", 0)) == Reply.Cancel;
	assert keyReply(keyed("Enter", 1)) == Reply.Ignore;
	assert keyReply(keyed("KeyW", 0)) == Reply.Ignore;
	assert keyReply(keyed("Enter", -1)) == Reply.Ignore;
}
