import {
	FoundSession,
	ProgramNeed,
	ProgramState,
	SidebarAgent,
} from "../../../../surface/surface";

export const LIST_HEIGHT: float64 = 320;
export const HEAD_HEIGHT: float64 = 29;
export const AGENT_HEIGHT: float64 = 32;

export struct FinderRow {
	key: string;
	session: FoundSession;
	agent: SidebarAgent | null;
	at: int32;
	top: float64;
}

export function finderRows(sessions: FoundSession[]): FinderRow[] {
	const rows: FinderRow[] = [];
	let at: int32 = 0;
	let top: float64 = 0;
	for (const s of sessions) {
		rows.push({ key: `${s.host}:session:${s.session}`, session: s,
			agent: null, at: -1, top: top });
		top += HEAD_HEIGHT;
		for (const a of s.agents) {
			rows.push({ key: `${s.host}:pane:${a.pane}:agent:${a.id}`,
				session: s, agent: a, at: at, top: top });
			at += 1;
			top += AGENT_HEIGHT;
		}
	}
	return rows;
}

export function scrolledTo(
	rows: FinderRow[],
	picked: int32,
	from: float64,
): float64 {
	const row = rows.find((r: FinderRow): boolean => r.at == picked);
	if (row === null) { return 0; }
	const above = row.at == 0 ? 0 : row.top;
	if (above < from) { return above; }
	const below = row.top + AGENT_HEIGHT - LIST_HEIGHT;
	return below > from ? below : from;
}

function agent(pane: int32): SidebarAgent {
	return {
		id: "", pane: pane, session: 1, sessionName: "haro", repo: "",
		title: "", app: "", state: ProgramState.Idle, need: ProgramNeed.None,
		progress: -1, message: "", focused: false,
	};
}

test "rows put each session's head above its agents and number only the agents" {
	const rows = finderRows([
		{
			host: 0, session: 1, name: "haro", machine: "",
			agents: [agent(1), agent(2)],
		},
		{ host: 3, session: 1, name: "neon", machine: "build", agents: [agent(4)] },
	]);
	assert rows.length == 5;
	assert rows[0].agent === null && rows[0].at == -1 && rows[0].top == 0;
	assert rows[1].at == 0 && rows[1].top == HEAD_HEIGHT;
	assert rows[3].agent === null && rows[4].at == 2;
	assert rows[4].top == 2 * HEAD_HEIGHT + 2 * AGENT_HEIGHT;
	assert rows[0].key != rows[3].key;
}

test "the list scrolls only as far as it takes to show the picked agent" {
	const many: SidebarAgent[] = [];
	for (let i: int32 = 0; i < 20; i++) { many.push(agent(i)); }
	const rows = finderRows([
		{ host: 0, session: 1, name: "s", machine: "", agents: many },
	]);
	assert scrolledTo(rows, 0, 0) == 0;
	assert scrolledTo(rows, 5, 0) == 0;
	const tenth = HEAD_HEIGHT + 10 * AGENT_HEIGHT;
	assert scrolledTo(rows, 10, 0) == tenth + AGENT_HEIGHT - LIST_HEIGHT;
	assert scrolledTo(rows, 10, 200) == 200;
	assert scrolledTo(rows, 2, 200) == HEAD_HEIGHT + 2 * AGENT_HEIGHT;
	assert scrolledTo(rows, 0, 200) == 0;
}
