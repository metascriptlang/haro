import { writeFileBytes } from "std/fs";
import { DevActRefusal, ScopeFrame, closeScope, openDevScope, scopeCapture } from "../../../neon/src/devtools/scope";
import { Host, HostNode } from "../../../neon/src/render/host";
import { WindowReply, WindowReplyKind } from "../command/windowWire";
import { encodePng } from "./png";

export type FrameShot = (done: (got: Result<ScopeFrame, string>) => void) => void;

export function notDrawnYet(done: (got: Result<ScopeFrame, string>) => void): void {
	done(Result.err("the window has not drawn yet"));
}

export function captureWindow(host: Host, root: HostNode): FrameShot {
	return (done: (got: Result<ScopeFrame, string>) => void): void => {
		const opened = openDevScope(host, root);
		if (!opened.ok) { done(Result.err(`the window cannot be captured: ${opened.error.toString()}`)); return; }
		const scope = opened.value;
		const asked = scopeCapture(scope, (shot: Result<ScopeFrame, DevActRefusal>): void => {
			closeScope(scope);
			done(shot.ok ? Result.ok<ScopeFrame, string>(shot.value) : Result.err<ScopeFrame, string>(shot.error.detail));
		});
		if (!asked.ok) {
			closeScope(scope);
			done(Result.err(asked.error.detail));
		}
	};
}

export function shotReply(path: string, got: Result<ScopeFrame, string>): WindowReply {
	if (!got.ok) { return { kind: WindowReplyKind.Failed, message: got.error }; }
	const f = got.value;
	const png = encodePng(f.width, f.height, f.rgba);
	if (!png.ok) { return { kind: WindowReplyKind.Failed, message: png.error }; }
	const written = writeFileBytes(path, png.value);
	if (!written.ok) { return { kind: WindowReplyKind.Failed, message: `cannot write ${path}: ${written.error.toString()}` }; }
	return { kind: WindowReplyKind.Shot, path, width: f.width, height: f.height };
}
