import { Rgb } from "../vt/color";

const HEX = "0123456789abcdef";

function hexBytes(): string[] {
	let table: string[] = [];
	for (let n = 0; n < 256; n++) { table.push(HEX[n >> 4] + HEX[n & 15]); }
	return table;
}

const HEX_BYTES = hexBytes();

export function hexOf(this c: Rgb): string {
	return `#${HEX_BYTES[c.r]}${HEX_BYTES[c.g]}${HEX_BYTES[c.b]}`;
}

test "UI hex colors preserve every channel byte" {
	for (let value: int32 = 0; value < 256; value++) {
		const byte = value as uint8;
		const pair = value.toString(16).padStart(2, "0");
		assert hexOf({ r: byte, g: 0, b: 255 }) == `#${pair}00ff`;
		assert hexOf({ r: 255, g: byte, b: 0 }) == `#ff${pair}00`;
		assert hexOf({ r: 0, g: 255, b: byte }) == `#00ff${pair}`;
	}
}
