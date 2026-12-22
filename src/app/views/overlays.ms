import {
	Accessor,
	Setter,
	createSignal,
	untrack,
} from "../../../../neon/src/core/signal";
import { OverlayRequest, ToastProps } from "../../surface/dialog";

const MAX_VISIBLE_TOASTS: int32 = 4;

export struct GuestPopupEntry {
	id: string;
	overlay: OverlayRequest;
}

export class ViewOverlays {
	readonly popups: Accessor<GuestPopupEntry[]>;
	readonly toasts: Accessor<ToastProps[]>;
	private setPopups: Setter<GuestPopupEntry[]>;
	private setToasts: Setter<ToastProps[]>;
	private nextPopup: int32 = 0;
	private nextToast: int32 = 0;

	constructor() {
		const [popups, setPopups] = createSignal<GuestPopupEntry[]>([]);
		this.popups = popups;
		this.setPopups = setPopups;
		const [toasts, setToasts] = createSignal<ToastProps[]>([]);
		this.toasts = toasts;
		this.setToasts = setToasts;
	}

	openPopup(overlay: OverlayRequest): string {
		const id = `p${this.nextPopup}`;
		this.nextPopup += 1;
		this.setPopups((entries: GuestPopupEntry[]): GuestPopupEntry[] => [
			...entries,
			{ id, overlay },
		]);
		return id;
	}

	dismissPopup(id: string): void {
		this.setPopups((entries: GuestPopupEntry[]): GuestPopupEntry[] =>
			entries.filter((e: GuestPopupEntry): boolean => e.id !== id),
		);
	}

	postToast(title: string, body: string): void {
		const id = `t${this.nextToast}`;
		this.nextToast += 1;
		this.setToasts((entries: ToastProps[]): ToastProps[] => [
			...entries.slice(1 - MAX_VISIBLE_TOASTS),
			{ id, title, body },
		]);
	}

	dismissToast(id: string): void {
		this.setToasts((entries: ToastProps[]): ToastProps[] =>
			entries.filter((e: ToastProps): boolean => e.id !== id),
		);
	}

	keepOnly(views: string[]): void {
		if (!views.includes("toast")) {
			this.setToasts([]);
		}
		const open = untrack((): GuestPopupEntry[] => this.popups());
		const kept = open.filter((e: GuestPopupEntry): boolean =>
			views.includes(e.overlay.view),
		);
		if (kept.length < open.length) {
			this.setPopups(kept);
		}
	}
}
