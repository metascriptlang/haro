import { AppCommand, AppCommandKind } from "./command";
import { HostId, HostPane } from "../workspace/hosted";
import { PaneId } from "../workspace/tree";

interface Commands {
	run: (command: AppCommand) => void;
}

test "a command callback takes a host and a pane in their typed fields" {
	let seen = "";
	const commands: Commands = {
		run: (command: AppCommand): void => {
			match (command.kind) {
				AppCommandKind.NewTab => {
					const host = command.host;
					assert host !== null;
					if (host !== null) { seen += `new ${host as int32};`; }
				},
				AppCommandKind.ClosePane => {
					const pane = command.pane;
					assert pane !== null;
					if (pane !== null) {
						seen += `close ${pane.host as int32}/${pane.pane as int32};`;
					}
				},
				_ => { assert false; },
			}
		},
	};
	const host = 7 as HostId;
	const pane: HostPane = { host: host, pane: 1 as PaneId };
	commands.run({ kind: AppCommandKind.NewTab, host: host });
	commands.run({ kind: AppCommandKind.ClosePane, pane: pane });
	assert seen == "new 7;close 7/1;", seen;
}
