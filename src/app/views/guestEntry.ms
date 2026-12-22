import { readFile } from "std/fs";
import { dirname } from "std/fs/path";
import { NodeKind, ProgramData } from "msc/ast/node";
import { getDeclName } from "msc/checker/collectPass";
import { createDefineTable } from "msc/compiler/defines";
import { parseSource } from "msc/parser/statements/validation";
import { writeAtomically } from "../../config/packages";
import { ViewSources } from "./userViews";

struct GuestExports {
	views: boolean;
	layout: boolean;
	handleLink: boolean;
}

function exportsOf(file: string): Result<GuestExports, string> {
	const source = readFile(file);
	if (!source.ok) {
		return Result.err(`cannot read ${file}`);
	}
	const parsed = parseSource(source.value, createDefineTable());
	if (!parsed.ok) {
		return Result.err(`${file}: ${parsed.error}`);
	}
	const names = (parsed.value.data as ProgramData).programStmts
		.filter((stmt) => stmt.kind == NodeKind.ExportDecl)
		.map((stmt) => getDeclName(stmt));
	const found: GuestExports = {
		views: names.includes("views"),
		layout: names.includes("layout"),
		handleLink: names.includes("handleLink"),
	};
	if (!found.views && !found.layout && !found.handleLink) {
		return Result.err(`${file}: export a views registry, layout or handleLink`);
	}
	return Result.ok(found);
}

function importsText(neon: string, e: GuestExports): string {
	const guest = JSON.stringify(`${neon}/src/platform/raiser/guest`);
	const hostTypes = JSON.stringify(`${neon}/src/render/hostTypes`);
	const cleanup = JSON.stringify(`${neon}/src/core/cleanup`);
	return (
		`import { mountGuest } from ${guest};\n` +
		`import { NeonNode } from ${hostTypes};\n` +
		`import { onCleanup } from ${cleanup};\n` +
		`import { HaroViews, HaroLayout, LinkAnswer, LinkClick } from "haro/views";\n` +
		`import { closeInbox, haroSurface, nextCommand, openInbox } from "haro/surface";\n` +
		(e.views ? `import { views as written } from "./views";\n` : "") +
		(e.layout ? `import { layout } from "./views";\n` : "") +
		(e.handleLink ? `import { handleLink } from "./views";\n` : "") +
		`export { raiserDispatch, raiserDispose } from ${guest};\n` +
		`export { haroChanged } from "haro/surface";\n`
	);
}

function registryText(e: GuestExports): string {
	return (
		`const views: HaroViews = ${e.views ? "written" : "{}"};\n` +
		`const tree: HaroLayout | null = ${e.layout ? "layout" : "null"};\n` +
		"export function overridden(): string {\n" +
		"\tconst names: string[] = [];\n" +
		"\tfor (const name of views.keys()) { names.push(name); }\n" +
		"\treturn JSON.stringify({ names: names, layout: tree, " +
		`links: ${e.handleLink} });\n}\n`
	);
}

function linkText(e: GuestExports): string {
	const answer = e.handleLink
		? "\tconst decoded = JSON.parse<LinkClick>(click);\n" +
			"\tif (!decoded.ok) { throw new Error(" +
			"`internal: a link click did not decode: ${decoded.error}`); }\n" +
			"\tconst answer: LinkAnswer = handleLink(decoded.value);\n" +
			"\treturn answer;\n"
		: '\tthrow new Error("internal: views.ms gives no handleLink");\n';
	return `export function linkClicked(click: string): string {\n${answer}}\n`;
}

const MOUNTS_TEXT =
	"function mountListening(root: int32, name: string, " +
	"shown: (next: () => Promise<string>) => NeonNode): void {\n" +
	"\tmountGuest(root, (): NeonNode => {\n" +
	"\t\tconst inbox = openInbox(name);\n" +
	"\t\tonCleanup((): void => { closeInbox(inbox); });\n" +
	"\t\treturn shown((): Promise<string> => nextCommand(inbox));\n" +
	"\t});\n}\n" +
	"export function mountView(root: int32, name: string, input: string): void {\n" +
	"\tconst view = views.get(name);\n" +
	"\tif (view === null) { throw new Error(`views.ms gives no ${name} view`); }\n" +
	"\tmountListening(root, name, (next: () => Promise<string>): NeonNode =>\n" +
	"\t\tview({ haro: haroSurface(), input, nextCommand: next }));\n}\n" +
	"export function mountPopup(" +
	"root: int32, name: string, input: string, id: string): void {\n" +
	"\tconst view = views.get(name);\n" +
	"\tif (view === null) { " +
	"throw new Error(`views.ms gives no ${name} popup view`); }\n" +
	"\tmountListening(root, name, (next: () => Promise<string>): NeonNode =>\n" +
	"\t\tview({ haro: haroSurface(), input, popupId: id, nextCommand: next }));\n}\n";

function entryText(s: ViewSources): Result<string, string> {
	const e = try exportsOf(s.file);
	return Result.ok(
		importsText(s.neon, e) + registryText(e) + linkText(e) + MOUNTS_TEXT,
	);
}

export function writeEntry(s: ViewSources): Result<string, string> {
	const path = `${dirname(s.file)}/.haro-views.ms`;
	const text = try entryText(s);
	const was = readFile(path);
	if (!was.ok || was.value != text) {
		try writeAtomically(path, text);
	}
	return Result.ok(path);
}
