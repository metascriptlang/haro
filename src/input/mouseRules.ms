import { KeyMod, modSet } from "../keys/keys";
import { chordOf } from "./keySyntax";

const AUTOSCROLL_EDGE_PX: float64 = 1;

export function autoscrollOf(yPx: float64, heightPx: float64): int32 {
	if (yPx <= AUTOSCROLL_EDGE_PX) { return -1; }
	if (yPx > heightPx - AUTOSCROLL_EDGE_PX) { return 1; }
	return 0;
}

when (macos) {
	export const OPEN_MOD: KeyMod = KeyMod.Super;
} else {
	export const OPEN_MOD: KeyMod = KeyMod.Ctrl;
}

export function opensLinks(mods: BitSet<KeyMod>): boolean {
	return chordOf(mods) == modSet(OPEN_MOD);
}

export function rectangular(mods: BitSet<KeyMod>): boolean {
	when (macos) {
		return mods.has(KeyMod.Alt);
	} else {
		return mods.has(KeyMod.Ctrl) && mods.has(KeyMod.Alt);
	}
}

export function claimsMouse(tracking: boolean, shift: boolean): boolean {
	return tracking && !shift;
}

test "rectangular selection takes Option on macOS and Ctrl with Alt elsewhere" {
	const none = 0 as BitSet<KeyMod>;
	assert !rectangular(none);
	assert !rectangular(none.incl(KeyMod.Shift));
	when (macos) {
		assert rectangular(none.incl(KeyMod.Alt));
		assert !rectangular(none.incl(KeyMod.Ctrl));
	} else {
		assert rectangular(none.incl(KeyMod.Ctrl).incl(KeyMod.Alt));
		assert !rectangular(none.incl(KeyMod.Alt));
		assert !rectangular(none.incl(KeyMod.Ctrl));
	}
}

test "only the open modifier alone opens links: Cmd on macOS, Ctrl elsewhere" {
	const none = 0 as BitSet<KeyMod>;
	assert opensLinks(none.incl(OPEN_MOD));
	assert opensLinks(
		none.incl(OPEN_MOD).incl(KeyMod.CapsLock).incl(KeyMod.NumLock),
	);
	assert !opensLinks(none);
	assert !opensLinks(none.incl(OPEN_MOD).incl(KeyMod.Shift));
	assert !opensLinks(none.incl(OPEN_MOD).incl(KeyMod.Alt));
	assert !opensLinks(none.incl(KeyMod.Alt));
	when (macos) {
		assert !opensLinks(none.incl(KeyMod.Ctrl));
	} else {
		assert !opensLinks(none.incl(KeyMod.Super));
	}
}

test "an app that tracks the mouse owns it unless shift is held" {
	assert claimsMouse(true, false);
	assert !claimsMouse(true, true);
	assert !claimsMouse(false, false);
	assert !claimsMouse(false, true);
}

test "a drag within a pixel of the top or the bottom scrolls that way" {
	assert autoscrollOf(-40, 300) == -1;
	assert autoscrollOf(1, 300) == -1;
	assert autoscrollOf(2, 300) == 0;
	assert autoscrollOf(299, 300) == 0;
	assert autoscrollOf(299.5, 300) == 1;
	assert autoscrollOf(420, 300) == 1;
}
