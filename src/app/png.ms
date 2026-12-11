import { crc32Update } from "std/compress/crc32";
import { deflate } from "std/compress/deflate";
import { decodePng } from "../../../void/src/assets/png";

const SIGNATURE: uint8[] = [137, 80, 78, 71, 13, 10, 26, 10];
const RGBA_8BIT: uint8[] = [8, 6, 0, 0, 0];

function pushU32(out: uint8[], n: uint32): void {
	out.push(((n >> 24) & 255) as uint8);
	out.push(((n >> 16) & 255) as uint8);
	out.push(((n >> 8) & 255) as uint8);
	out.push((n & 255) as uint8);
}

function pushAll(out: uint8[], bytes: Readonly<Span<uint8>>): void {
	for (let i: int32 = 0; i < bytes.length; i++) { out.push(bytes[i]); }
}

function pushChunk(out: uint8[], kind: string, data: uint8[]): void {
	pushU32(out, data.length as uint32);
	const body: uint8[] = [...kind.asBytes()];
	pushAll(body, data);
	pushAll(out, body);
	pushU32(out, crc32Update(0, body));
}

export function encodePng(width: int32, height: int32, rgba: Readonly<Span<uint8>>): Result<uint8[], string> {
	if (width < 1 || height < 1 || rgba.length != width * height * 4) {
		return Result.err(`png: ${rgba.length} bytes are not ${width}x${height} RGBA pixels`);
	}
	const header: uint8[] = [];
	pushU32(header, width as uint32);
	pushU32(header, height as uint32);
	pushAll(header, RGBA_8BIT);
	const stride = width * 4;
	const rows: uint8[] = [];
	for (let y: int32 = 0; y < height; y++) {
		rows.push(0);
		const from = y * stride;
		for (let i: int32 = 0; i < stride; i++) { rows.push(rgba[from + i]); }
	}
	const packed = deflate(rows);
	if (!packed.ok) { return Result.err(`png: ${packed.error}`); }
	const out: uint8[] = [...SIGNATURE];
	pushChunk(out, "IHDR", header);
	const data: uint8[] = [];
	pushAll(data, packed.value);
	pushChunk(out, "IDAT", data);
	pushChunk(out, "IEND", []);
	return Result.ok(out);
}

test "an encoded PNG decodes back to the same RGBA pixels" {
	const width: int32 = 3;
	const height: int32 = 2;
	const rgba: uint8[] = [];
	for (let i: int32 = 0; i < width * height * 4; i++) { rgba.push(((i * 37) & 255) as uint8); }
	const png = encodePng(width, height, rgba);
	assert png.ok, png.ok ? "" : png.error;
	const back = decodePng(png.value, 4, 16);
	assert back.ok, back.ok ? "" : back.error;
	assert back.value.width == width && back.value.height == height;
	for (let i: int32 = 0; i < rgba.length; i++) {
		assert back.value.pixels[i] == rgba[i], `byte ${i}: ${back.value.pixels[i]} != ${rgba[i]}`;
	}
	assert !encodePng(2, 2, rgba).ok;
}
