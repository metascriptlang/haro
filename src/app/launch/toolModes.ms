import { resolve } from "std/fs/path";
import { cwd } from "std/process";
import { commandHelp } from "../../command/cli";
import { ToolInvocation, ToolKind, toolHelp } from "../../command/frontDoor";
import { askWindow, findWindow } from "../../command/windowControl";
import {
	WindowReply,
	WindowReplyKind,
	WindowRequest,
	WindowRequestKind,
} from "../../command/windowWire";
import { configPath } from "../../config/paths";
import { ConfigWatch, check, forFile } from "../configWatch";

export function refuse(error: string): int32 {
	console.error(`haro: ${error}`);
	return 1;
}

function printReply(reply: WindowReply): int32 {
	match (reply.kind) {
		WindowReplyKind.Status => {
			console.log(JSON.stringify(reply.status));
		},
		WindowReplyKind.Accepted => {
			console.log(JSON.stringify(reply));
		},
		WindowReplyKind.Shot => {
			console.log(reply.path);
		},
		WindowReplyKind.Failed => {
			return refuse(reply.message);
		},
	};
	return 0;
}

async function askRunning(
	pid: int32 | null,
	request: WindowRequest,
): Promise<int32> {
	const found = await findWindow(pid);
	if (!found.ok) {
		return refuse(found.error);
	}
	const got = await askWindow(found.value, request);
	return got.ok ? printReply(got.value) : refuse(got.error);
}

function checkConfigFile(file: string): int32 {
	const checked = ConfigWatch.forFile(file).check();
	if (!checked.ok) {
		return refuse(checked.error);
	}
	console.log(`haro: ${file}: config is valid`);
	return 0;
}

export async function runTool(tool: ToolInvocation): Promise<int32> {
	match (tool.kind) {
		ToolKind.Help => {
			console.log(toolHelp());
			return 0;
		},
		ToolKind.Commands => {
			console.log(commandHelp());
			return 0;
		},
		ToolKind.Check => {
			return checkConfigFile(tool.file ?? configPath());
		},
		ToolKind.Do => {
			return await askRunning(tool.window, {
				kind: WindowRequestKind.Run,
				command: tool.command,
			});
		},
		ToolKind.Status => {
			return await askRunning(tool.window, {
				kind: WindowRequestKind.Status,
			});
		},
		ToolKind.Shot => {
			return await askRunning(tool.window, {
				kind: WindowRequestKind.Shot,
				path: resolve(tool.path, cwd()),
			});
		},
	};
}
