import { render, Host, HostNode } from "../../../neon/src/render/host";
import { Style, StyleValue, emptyStyle, setStyleField } from "../../../neon/src/render/style";
import { NeonEvent } from "../../../neon/src/render/event";
import { TextSpan } from "../../../neon/src/render/hostTypes";
import { createSignal, Setter } from "../../../neon/src/core/signal";
import { createRoot } from "../../../neon/src/core/owner";
import { Dispose } from "../../../neon/src/core/types";
import { flush } from "../../../neon/src/core/runtime";
import { createVoidHostWith } from "../../../neon/src/platform/void/host";
import { DevNode } from "../../../neon/src/devtools/driver";
import { Scene2D } from "../../../void/src/void2d/node";
import { create } from "../../../void/src/void2d/scene";
import { rgba } from "../../../void/src/void2d/types";
import { addFont } from "../../../void/src/void2d/font";
import { homeDir } from "std/os";
import { env, exit } from "std/process";
import {
	createInterpreter, evalModule, selectRoutine, callRoutine, implementRoutine, unboxValue,
	RaiserValue, RaiserValueKind, RaiserHostValue, Interpreter, Routine,
	boxInt, boxFloat, boxBool, boxVoid, unboxInt, unboxString, hostValue,
} from "../../../../.metascript/src/embed/index";
import { applyProjectConfig } from "../../../../.metascript/src/compiler/options";
import { Panel } from "./panel";

const PRESSES = 20;
const STYLE_FIELDS = ["width", "height", "flexDirection", "backgroundColor", "flexGrow", "padding", "gap", "color"];

const font = addFont("assets/JetBrainsMonoNL-Regular.ttf");
if (!font.ok) { throw new Error("font"); }
const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), font.value);
const host = vh.host;

const nodes: HostNode[] = [];
let calls = 0;
let failures = 0;

function idOf(n: HostNode | null): int32 {
	if (n === null) { return -1; }
	for (let i = 0; i < nodes.length; i++) {
		if (nodes[i] === n) { return i as int32; }
	}
	nodes.push(n);
	return (nodes.length - 1) as int32;
}

function nodeAt(v: RaiserValue): HostNode {
	return nodes[unboxInt(v) as int32];
}

function styleOf(v: RaiserHostValue): Style {
	const style = emptyStyle();
	for (const name of STYLE_FIELDS) {
		const f = v.field(name);
		if (f.root.kind == RaiserValueKind.String) { setStyleField(style, name, f.text()); }
		else if (f.root.kind == RaiserValueKind.Int) { setStyleField(style, name, f.root.intVal as number); }
		else if (f.root.kind == RaiserValueKind.Float) { setStyleField(style, name, f.root.floatVal); }
	}
	return style;
}

const spanSetters: ((Setter<TextSpan[]>) | null)[] = [];

function setSpans(id: int32, texts: RaiserHostValue): void {
	const spans: TextSpan[] = [];
	for (let i = 0; i < texts.length(); i++) { spans.push({ text: texts.at(i as int32).text() }); }
	while (spanSetters.length <= id) { spanSetters.push(null); }
	const known = spanSetters[id];
	if (known !== null) {
		known(spans);
		return;
	}
	const paragraph = host.paragraph;
	if (paragraph === null || paragraph === undefined) { throw new Error("the native host draws no paragraph"); }
	createRoot((dispose: () => void): void => {
		const [read, write] = createSignal<TextSpan[]>(spans);
		spanSetters[id] = write;
		paragraph(host, nodes[id], null, null, read);
	});
}

let interp: Interpreter | null = null;
let dispatch: Routine | null = null;

function implement(): void {
	implementRoutine("ui.createElement", (a: RaiserValue[]): RaiserValue => { calls++; return boxInt(idOf(host.createElement(unboxString(a[0])))); });
	implementRoutine("ui.createText", (a: RaiserValue[]): RaiserValue => { calls++; return boxInt(idOf(host.createText(unboxString(a[0])))); });
	implementRoutine("ui.setText", (a: RaiserValue[]): RaiserValue => { calls++; host.setText(nodeAt(a[0]), unboxString(a[1])); return boxVoid(); });
	implementRoutine("ui.setAttr", (a: RaiserValue[]): RaiserValue => { calls++; host.setAttr(nodeAt(a[0]), unboxString(a[1]), unboxString(a[2])); return boxVoid(); });
	implementRoutine("ui.removeAttr", (a: RaiserValue[]): RaiserValue => { calls++; host.removeAttr(nodeAt(a[0]), unboxString(a[1])); return boxVoid(); });
	implementRoutine("ui.setStyle", (a: RaiserValue[]): RaiserValue => { calls++; host.setStyle(nodeAt(a[0]), styleOf(unboxValue(a[1]))); return boxVoid(); });
	implementRoutine("ui.addEvent", (a: RaiserValue[]): RaiserValue => {
		calls++;
		const handler = unboxInt(a[2]);
		const name = unboxString(a[1]);
		host.addEvent(nodeAt(a[0]), name, (e: NeonEvent): void => {
			const i = interp;
			const d = dispatch;
			if (i === null || d === null) { return; }
			const got = callRoutine(i, d, [
				hostValue(boxInt(handler)), hostValue(boxFloat(e.x)), hostValue(boxFloat(e.y)), hostValue(boxFloat(e.timeStamp)),
				hostValue(boxFloat(e.button)), hostValue(boxBool(e.pressed)), hostValue(boxBool(e.pointerOrigin)),
			]);
			if (!got.ok && failures++ < 3) { console.log(`dispatch of ${name} (handler ${handler}, event type ${e.type}) failed: ${got.error}`); }
		});
		return boxVoid();
	});
	implementRoutine("ui.append", (a: RaiserValue[]): RaiserValue => { calls++; host.append(nodeAt(a[0]), nodeAt(a[1])); return boxVoid(); });
	implementRoutine("ui.insertBefore", (a: RaiserValue[]): RaiserValue => {
		calls++;
		const before = unboxInt(a[2]) as int32;
		host.insertBefore(nodeAt(a[0]), nodeAt(a[1]), before < 0 ? null : nodes[before]);
		return boxVoid();
	});
	implementRoutine("ui.removeChild", (a: RaiserValue[]): RaiserValue => { calls++; host.removeChild(nodeAt(a[0]), nodeAt(a[1])); return boxVoid(); });
	implementRoutine("ui.parentOf", (a: RaiserValue[]): RaiserValue => { calls++; return boxInt(idOf(host.parentOf(nodeAt(a[0])))); });
	implementRoutine("ui.release", (a: RaiserValue[]): RaiserValue => { calls++; host.release(nodeAt(a[0])); return boxVoid(); });
	implementRoutine("ui.nextSibling", (a: RaiserValue[]): RaiserValue => { calls++; return boxInt(idOf(host.nextSibling(nodeAt(a[0])))); });
	implementRoutine("ui.setSpans", (a: RaiserValue[]): RaiserValue => { calls++; setSpans(unboxInt(a[0]) as int32, unboxValue(a[1])); return boxVoid(); });
	implementRoutine("ui.firstChild", (a: RaiserValue[]): RaiserValue => { calls++; return boxInt(idOf(host.firstChild(nodeAt(a[0])))); });
}

function shown(n: DevNode, depth: int32): string {
	let line = `${"  ".repeat(depth)}${n.tag}${n.text === "" ? "" : ` "${n.text}"`} ${n.x},${n.y} ${n.w}x${n.h}\n`;
	for (const c of n.children) { line += shown(c, depth + 1); }
	return line;
}

function slot(): HostNode {
	const s = host.createElement("view");
	host.setStyle(s, { width: 200, height: 40 });
	host.append(vh.root, s);
	return s;
}

function clear(s: HostNode): void {
	let child = host.firstChild(s);
	while (child !== null) {
		host.removeChild(s, child);
		child = host.firstChild(s);
	}
}

function press(x: float32, y: float32): void {
	vh.pointerDown(x, y, 0);
	vh.pointerUp(x, y, 0);
	flush();
}

function call(name: string, args: RaiserHostValue[]): void {
	const i = interp;
	if (i === null) { throw new Error("no interpreter"); }
	const routine = selectRoutine(i, name);
	if (!routine.ok) { throw new Error(routine.error); }
	const got = callRoutine(i, routine.value, args);
	if (!got.ok) { throw new Error(`${name}: ${got.error}`); }
}

const first = slot();
const second = slot();

const t0 = performance.now();
let disposeNative: Dispose | null = render(Panel("native"), host, first);
const t1 = performance.now();
console.log(`native mount ${(t1 - t0).toFixed(3)} ms`);
if (env.get("NO_RAISER") != "") {
	vh.layout(400.0, 300.0);
	press(40.0, 20.0);
	console.log(shown(vh.snapshot(), 0));
	exit(0);
}

implement();
const made = createInterpreter(`${homeDir()}/.metascript`, []);
if (!made.ok) { throw new Error(made.error); }
interp = made.value;
const configured = applyProjectConfig(made.value.opts, "probe/raiserUi");
if (!configured.ok) { throw new Error(configured.error); }
const t2 = performance.now();
const ran = evalModule(made.value, "probe/raiserUi/runner.ms");
if (!ran.ok) { throw new Error(ran.error.map((d) => `${d.file}:${d.line}: ${d.message}`).join("\n")); }
const t3 = performance.now();
const found = selectRoutine(made.value, "dispatch");
if (!found.ok) { throw new Error(found.error); }
dispatch = found.value;
console.log(`evalModule ${(t3 - t2).toFixed(0)} ms`);

calls = 0;
const t4 = performance.now();
call("mount", [hostValue(boxInt(idOf(second)))]);
const t5 = performance.now();
console.log(`raiser mount ${(t5 - t4).toFixed(3)} ms, ${calls} host calls`);

vh.layout(400.0, 300.0);
console.log(shown(vh.snapshot(), 0));

press(40.0, 20.0);
press(40.0, 60.0);
press(40.0, 60.0);
vh.layout(400.0, 300.0);
console.log(shown(vh.snapshot(), 0));

calls = 0;
const t6 = performance.now();
for (let i = 0; i < PRESSES; i++) { press(40.0, 60.0); }
const t7 = performance.now();
const t8 = performance.now();
for (let i = 0; i < PRESSES; i++) { press(40.0, 20.0); }
const t9 = performance.now();
console.log(`press+update: raiser ${((t7 - t6) / PRESSES * 1000.0).toFixed(1)} us (${calls / PRESSES} host calls each, ${failures} failed dispatches so far), native ${((t9 - t8) / PRESSES * 1000.0).toFixed(1)} us`);

const d = disposeNative;
if (d !== null) { d(); }
disposeNative = null;
call("unmount", []);
clear(first);
clear(second);
call("mount", [hostValue(boxInt(idOf(first)))]);
vh.layout(400.0, 300.0);
press(40.0, 20.0);
vh.layout(400.0, 300.0);
console.log("after the swap: the first slot holds the raiser panel, the second is empty");
console.log(shown(vh.snapshot(), 0));
