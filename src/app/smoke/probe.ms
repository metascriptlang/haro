import { View, text } from "../frame";

export function dump(this view: View, label: string): void {
	console.log(`smoke: ${label}`);
	const n = view.grid.length() as int32;
	for (let i = 0; i < n; i++) {
		const shown = view.text(i);
		if (shown != "") {
			console.log(`smoke: row ${i}: ${shown}`);
		}
	}
}

export function shows(this view: View, wanted: string): boolean {
	const n = view.grid.length() as int32;
	for (let i = 0; i < n; i++) {
		if (view.text(i) == wanted) {
			return true;
		}
	}
	return false;
}

export function containsText(this view: View, wanted: string): boolean {
	const n = view.grid.length() as int32;
	for (let i = 0; i < n; i++) {
		if (view.text(i).includes(wanted)) {
			return true;
		}
	}
	return false;
}

const WAIT_MS: float64 = 8000;
const POLL_MS = 100;

export async function pause(ms: number): Promise<int32> {
	return await new Promise<int32>((resolve: (value: int32) => void): void => {
		setTimeout((): void => {
			resolve(0);
		}, ms);
	});
}

export async function until(holds: () => boolean): Promise<boolean> {
	const start: float64 = performance.now();
	while (!holds()) {
		if (performance.now() - start > WAIT_MS) {
			return false;
		}
		const _waited = await pause(POLL_MS);
	}
	return true;
}

export interface Tally {
	failed: int32;
}

export function checked(this t: Tally, ok: boolean, what: string): void {
	console.log(`smoke-panes: ${ok ? "ok" : "FAIL"}: ${what}`);
	if (!ok) {
		t.failed += 1;
	}
}

export function report(this t: Tally, name: string): int32 {
	const verdict = t.failed == 0 ? "PASS" : `FAIL ${t.failed}`;
	console.log(`${name}: ${verdict}`);
	return t.failed == 0 ? 0 : 1;
}
