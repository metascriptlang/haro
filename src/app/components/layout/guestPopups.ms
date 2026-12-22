import { Accessor, untrack } from "../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../neon/src/render/node";
import { View } from "../../../../../neon/src/components/primitives";
import { GuestPopupEntry } from "../../views/overlays";
import { PopupSlot } from "../features/views/overridable";
import { UserViews, dismissPopup } from "../../views/userViews";
import { GuestOverlay } from "./guestOverlay";
import { PopupStack } from "./popupStack";

export function GuestPopups(props: {
	views: UserViews;
	active: Accessor<boolean>;
	restore: () => void;
}): NeonNode {
	const views = props.views;
	const dismiss = (id: string): void => { views.dismissPopup(id); };
	return <PopupStack entries={views.popups} active={props.active}
		dismiss={dismiss} restore={props.restore}>
		{(popup: Accessor<GuestPopupEntry>): NeonNode => {
			const entry = untrack((): GuestPopupEntry => popup());
			return <GuestOverlay overlay={entry.overlay}
				dismiss={(): void => { dismiss(entry.id); }}>
				<PopupSlot views={views} id={entry.id} name={entry.overlay.view}
					input={entry.overlay.input}
					fallback={(): NeonNode => <View />} />
			</GuestOverlay>;
		}}
	</PopupStack>;
}
