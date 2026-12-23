import { RowNote, RowTint } from "../grid/lines";

export interface HookPane {
	send: (text: string) => void;
	notify: (title: string, body: string) => void;
	decorate: (from: int32, to: int32, tint: RowTint) => int32;
	undecorate: (id: int32) => void;
	annotate: (at: int32, note: RowNote) => int32;
	unannotate: (id: int32) => void;
}

export struct KeyAnswer {
	handled: boolean;
	send: string;
}

export const UNHANDLED: KeyAnswer = { handled: false, send: "" };
