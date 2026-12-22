import { Accessor, untrack } from "../../../../../neon/src/core/signal";
import { onSettled } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";
import { For } from "../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../neon/src/render/node";
import { Style } from "../../../../../neon/src/render/style";
import { View } from "../../../../../neon/src/components/primitives";
import { ToastProps } from "../../../surface/dialog";
import { Overridable } from "../features/views/overridable";
import { UserViews, dismissToast } from "../../views/userViews";

const TOAST_DISPLAY_MS: int32 = 5000;
const TOAST_BOX: Style = { width: 340, maxWidth: "100%",
	flexDirection: "column", flexShrink: 0, pointerEvents: "box-none" };

function ToastSlot(props: { views: UserViews; toast: ToastProps }): NeonNode {
	const views = props.views;
	const toast = props.toast;
	onSettled((): Cleanup | null => {
		const timer = setTimeout((): void => {
			views.dismissToast(toast.id);
		}, TOAST_DISPLAY_MS);
		return (): void => { clearTimeout(timer); };
	});
	return <Overridable views={views} name="toast"
		input={JSON.stringify(toast)} box={TOAST_BOX}
		fallback={(): NeonNode => <View />} />;
}

export function ToastStack(props: { views: UserViews }): NeonNode {
	const views = props.views;
	return <View style={{ position: "absolute", bottom: 16, right: 16, left: 16,
		flexDirection: "column", gap: 8, alignItems: "flex-end",
		pointerEvents: "box-none" }}>
		<For each={views.toasts()} keyed={(toast: ToastProps): string => toast.id}>
			{(toast: Accessor<ToastProps>): NeonNode => <ToastSlot views={views}
				toast={untrack((): ToastProps => toast())} />}
		</For>
	</View>;
}
