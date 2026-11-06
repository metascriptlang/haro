import { resolve } from "std/fs/path";
when (windows) {
	import { env, execFileCapture } from "std/process";
} else when (macos) {
	@passL("-framework CoreText -framework CoreFoundation");
	@include("CoreText/CoreText.h");

	extern const kCTFontFamilyNameAttribute: Ptr<void> from "kCTFontFamilyNameAttribute";
	extern const kCTFontStyleNameAttribute: Ptr<void> from "kCTFontStyleNameAttribute";
	extern const kCTFontURLAttribute: Ptr<void> from "kCTFontURLAttribute";
	extern function CTFontCollectionCreateFromAvailableFonts(options: Ptr<void> | null): Ptr<void>;
	extern function CTFontCollectionCreateMatchingFontDescriptors(
		collection: Ptr<void>,
	): Ptr<void> | null;
	extern function CTFontDescriptorCopyAttribute(
		descriptor: Ptr<void>,
		attribute: Ptr<void>,
	): Ptr<void> | null;
	extern function CFArrayGetCount(array: Ptr<void>): int64;
	extern function CFArrayGetValueAtIndex(array: Ptr<void>, index: int64): Ptr<void>;
	extern function CFGetTypeID(object: Ptr<void>): uint64;
	extern function CFStringGetTypeID(): uint64;
	extern function CFURLGetTypeID(): uint64;
	extern function CFStringGetCString(s: Ptr<void>, buf: Span<uint8>, encoding: uint32): uint8;
	extern function CFURLGetFileSystemRepresentation(
		url: Ptr<void>,
		resolve: uint8,
		buf: Span<uint8>,
	): uint8;
	extern function CFRelease(object: Ptr<void>): void;

	const UTF8: uint32 = 0x08000100;

	function untilNul(buf: Vec<uint8>): string {
		let n = 0;
		while (buf[n] != 0) { n++; }
		return buf[0..n].asString();
	}

	function attributeText(descriptor: Ptr<void>, attribute: Ptr<void>): string | null {
		const value = CTFontDescriptorCopyAttribute(descriptor, attribute);
		if (value === null) { return null; }
		let buf: Vec<uint8> = new Array(1024);
		const ok = CFGetTypeID(value) == CFStringGetTypeID() &&
			CFStringGetCString(value, buf, UTF8) != 0;
		CFRelease(value);
		return ok ? untilNul(buf) : null;
	}

	function attributePath(descriptor: Ptr<void>): string | null {
		const url = CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute);
		if (url === null) { return null; }
		let buf: Vec<uint8> = new Array(4096);
		const ok = CFGetTypeID(url) == CFURLGetTypeID() &&
			CFURLGetFileSystemRepresentation(url, 1, buf) != 0;
		CFRelease(url);
		return ok ? untilNul(buf) : null;
	}

	function familyFiles(family: string): Vec<FontFile> {
		let files: Vec<FontFile> = [];
		const all = CTFontCollectionCreateFromAvailableFonts(null);
		const found = CTFontCollectionCreateMatchingFontDescriptors(all);
		if (found !== null) {
			for (let i: int64 = 0; i < CFArrayGetCount(found); i++) {
				const d = CFArrayGetValueAtIndex(found, i);
				const name = attributeText(d, kCTFontFamilyNameAttribute);
				if (name === null || name.toLowerCase() != family.toLowerCase()) { continue; }
				const style = attributeText(d, kCTFontStyleNameAttribute);
				const path = attributePath(d);
				if (style !== null && path !== null) {
					files.push({ name: `${family} ${style}`, path: path });
				}
			}
			CFRelease(found);
		}
		CFRelease(all);
		return files;
	}
} else {
	import { execFileCapture } from "std/process";
}

export struct Faces {
	regular: string;
	bold: string | null;
	italic: string | null;
	boldItalic: string | null;
}

struct FontFile {
	name: string;
	path: string;
}

const MACHINE_FONTS = "HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts";
const USER_FONTS = "HKCU\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts";
const VALUE_SEPARATOR = "    REG_SZ    ";

function withoutFormatSuffix(name: string): string {
	const open = name.lastIndexOf(" (");
	return open > 0 && name.endsWith(")") ? name.slice(0, open) : name;
}

function registryFiles(listing: string, fontsDir: string): Vec<FontFile> {
	let files: Vec<FontFile> = [];
	for (const raw of listing.split("\n")) {
		const line = raw.trim();
		const at = line.indexOf(VALUE_SEPARATOR);
		if (at < 0) { continue; }
		const path = resolve(line.slice(at + VALUE_SEPARATOR.length).trim(), fontsDir);
		for (const name of withoutFormatSuffix(line.slice(0, at)).split(" & ")) {
			files.push({ name: name, path: path });
		}
	}
	return files;
}

function facesAmong(files: Readonly<Span<FontFile>>, family: string): Result<Faces, string> {
	let regular: string | null = null;
	let bold: string | null = null;
	let italic: string | null = null;
	let boldItalic: string | null = null;
	const wanted = family.toLowerCase();
	for (const f of files) {
		const name = f.name.toLowerCase();
		if (!name.startsWith(wanted)) { continue; }
		match (name.slice(wanted.length, name.length)) {
			"" | " regular" => { regular = regular ?? f.path; },
			" bold" => { bold = bold ?? f.path; },
			" italic" => { italic = italic ?? f.path; },
			" bold italic" => { boldItalic = boldItalic ?? f.path; },
			_ => {},
		}
	}
	if (regular === null) { return Result.err(`font family "${family}" is not installed`); }
	return Result.ok({ regular: regular, bold: bold, italic: italic, boldItalic: boldItalic });
}

function facesIn(listing: string, family: string, fontsDir: string): Result<Faces, string> {
	return facesAmong(registryFiles(listing, fontsDir), family);
}

function fontconfigFiles(listing: string): Vec<FontFile> {
	let files: Vec<FontFile> = [];
	for (const line of listing.split("\n")) {
		const fields = line.split("\t");
		if (fields.length != 3) { continue; }
		for (const family of fields[1].split(",")) {
			for (const style of fields[2].split(",")) {
				files.push({ name: `${family} ${style}`, path: fields[0] });
			}
		}
	}
	return files;
}

function collectionPath(this faces: Faces): string | null {
	for (const path of [faces.regular, faces.bold, faces.italic, faces.boldItalic]) {
		if (path === null) { continue; }
		const lower = path.toLowerCase();
		if (lower.endsWith(".ttc") || lower.endsWith(".otc")) { return path; }
	}
	return null;
}

export function installedFaces(family: string): Result<Faces, string> {
	when (windows) {
		let listing = "";
		for (const key of [USER_FONTS, MACHINE_FONTS]) {
			const out = execFileCapture("reg.exe", ["query", key]);
			if (out.ok) { listing += out.value; }
		}
		return facesIn(listing, family, `${env.get("WINDIR")}/Fonts`);
	} else when (macos) {
		return singleFaces(try facesAmong(familyFiles(family), family), family);
	} else {
		const out = execFileCapture("fc-list", ["--format", "%{file}\t%{family}\t%{style}\n"]);
		if (!out.ok) {
			return Result.err(`font family "${family}" cannot be looked up: fc-list did not run`);
		}
		return singleFaces(try facesAmong(fontconfigFiles(out.value), family), family);
	}
}

function singleFaces(faces: Faces, family: string): Result<Faces, string> {
	const collection = faces.collectionPath();
	if (collection !== null) {
		return Result.err(
			`font family "${family}" is in the collection ${collection}, ` +
				"and Haro cannot pick a face out of one yet",
		);
	}
	return Result.ok(faces);
}

const REGISTRY_LISTING = [
	"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts",
	"    Operator Saigon (TrueType)    REG_SZ    C:\\Fonts\\OperatorSaigon-Regular.otf",
	"    Operator Saigon Italic (TrueType)    REG_SZ    C:\\Fonts\\OperatorSaigon-Italic.otf",
	"    Operator Saigon Light (TrueType)    REG_SZ    C:\\Fonts\\OperatorSaigon-Light.otf",
	"    Segoe UI Bold (TrueType)    REG_SZ    segoeuib.ttf",
	"    Segoe UI (TrueType)    REG_SZ    segoeui.ttf",
	"    Segoe UI Bold Italic (TrueType)    REG_SZ    segoeuiz.ttf",
	"    Microsoft YaHei & Microsoft YaHei UI (TrueType)    REG_SZ    msyh.ttc",
	"",
].join("\r\n");

test "a family's faces come from the registry names, user fonts by full path" {
	const f = facesIn(REGISTRY_LISTING, "Operator Saigon", "W:/Fonts");
	assert f.ok;
	assert f.value.regular == "C:/Fonts/OperatorSaigon-Regular.otf";
	assert f.value.italic == "C:/Fonts/OperatorSaigon-Italic.otf";
	assert f.value.bold === null;
	assert f.value.boldItalic === null;
}

test "machine fonts resolve in the fonts folder, and a collection answers each of its names" {
	const segoe = facesIn(REGISTRY_LISTING, "Segoe UI", "W:/Fonts");
	assert segoe.ok;
	assert segoe.value.regular == "W:/Fonts/segoeui.ttf";
	assert segoe.value.bold == "W:/Fonts/segoeuib.ttf";
	assert segoe.value.boldItalic == "W:/Fonts/segoeuiz.ttf";
	const yahei = facesIn(REGISTRY_LISTING, "Microsoft YaHei UI", "W:/Fonts");
	assert yahei.ok;
	assert yahei.value.regular == "W:/Fonts/msyh.ttc";
}

test "a family name matches whatever its case, as Windows font lookup does" {
	const f = facesIn(REGISTRY_LISTING, "segoe ui", "W:/Fonts");
	assert f.ok;
	assert f.value.regular == "W:/Fonts/segoeui.ttf";
	assert f.value.bold == "W:/Fonts/segoeuib.ttf";
}

test "a family with no regular face is refused by name" {
	const missing = facesIn(REGISTRY_LISTING, "Operator", "W:/Fonts");
	assert !missing.ok;
	if (!missing.ok) { assert missing.error == `font family "Operator" is not installed`; }
}

test "a face inside a font collection is found, so the lookup can refuse it by path" {
	const f = facesAmong(
		[{ name: "Menlo Regular", path: "/System/Library/Fonts/Menlo.ttc" }],
		"Menlo",
	);
	assert f.ok;
	assert f.value.collectionPath() == "/System/Library/Fonts/Menlo.ttc";
}

when (macos) {
	test "an installed family's files come from CoreText, and a missing one is refused" {
		const symbols = installedFaces("Apple Symbols");
		assert symbols.ok;
		if (symbols.ok) {
			assert symbols.value.regular == "/System/Library/Fonts/Apple Symbols.ttf";
		}
		assert installedFaces("apple symbols").ok;
		assert !installedFaces("No Such Family Haro").ok;
	}
}

const FONTCONFIG_LISTING = [
	"/f/OperatorMonoLigNerdFontMono-Italic.otf\tOperatorMonoLig Nerd Font Mono\tItalic",
	"/f/OperatorMonoLigNerdFontMono-Regular.otf\tOperatorMonoLig Nerd Font Mono\tRegular",
	"/f/OperatorMonoNerdFontMono-Regular.otf\tOperatorMono Nerd Font Mono,OperatorMono Nerd Font Mono Book\tBook,Regular",
	"/f/DejaVuSansMono-Bold.ttf\tDejaVu Sans Mono\tBold",
	"",
].join("\n");

test "a fontconfig listing gives a family's faces, under each of its family and style names" {
	const lig = facesAmong(fontconfigFiles(FONTCONFIG_LISTING), "OperatorMonoLig Nerd Font Mono");
	assert lig.ok;
	assert lig.value.regular == "/f/OperatorMonoLigNerdFontMono-Regular.otf";
	assert lig.value.italic == "/f/OperatorMonoLigNerdFontMono-Italic.otf";
	assert lig.value.bold === null;
	const plain = facesAmong(fontconfigFiles(FONTCONFIG_LISTING), "OperatorMono Nerd Font Mono");
	assert plain.ok && plain.value.regular == "/f/OperatorMonoNerdFontMono-Regular.otf";
	assert !facesAmong(fontconfigFiles(FONTCONFIG_LISTING), "DejaVu Sans Mono").ok;
}
