import { ProgramNeed, ProgramState } from "../vt/programStatus";

export struct SidebarAgent {
	id: string;
	pane: int32;
	session: int32;
	sessionName: string;
	repo: string;
	title: string;
	app: string;
	state: ProgramState;
	need: ProgramNeed;
	progress: int32;
	message: string;
	focused: boolean;
}

export struct SidebarPane {
	id: int32;
	title: string;
	cwd: string;
	branch: string;
	focused: boolean;
	badge: string;
}

export struct SidebarTab {
	id: int32;
	session: int32;
	title: string;
	active: boolean;
	attention: boolean;
	panes: SidebarPane[];
}

export struct SidebarSession {
	id: int32;
	name: string;
	named: boolean;
	cwd: string;
	detail: string;
	active: boolean;
	tabs: SidebarTab[];
}

export struct SidebarHost {
	id: int32;
	label: string;
	state: string;
	latency: string;
	reason: string;
	header: boolean;
	shown: boolean;
	live: boolean;
	sessions: SidebarSession[];
	agents: SidebarAgent[];
	metadataError: string;
	tabs: SidebarTab[];
	home: string;
}

export function machineName(h: SidebarHost): string {
	return h.id == 0 ? "This computer" : h.label;
}

export function shownPath(path: string, home: string): string {
	if (home == "" || !path.startsWith(home)) { return path; }
	const rest = path.slice(home.length);
	return rest == "" || rest.startsWith("/") || rest.startsWith("\\") ? `~${rest}` : path;
}

test "a path under its machine's home shows as ~, others in full" {
	assert shownPath("/Users/le/metascript", "/Users/le") == "~/metascript";
	assert shownPath("/Users/le", "/Users/le") == "~";
	assert shownPath("/Users/leo/src", "/Users/le") == "/Users/leo/src";
	assert shownPath("/home/le/src", "") == "/home/le/src";
	assert shownPath("C:\\Users\\le\\src", "C:\\Users\\le") == "~\\src";
}

export function counted(n: int32, one: string, many: string): string {
	return `${n} ${n == 1 ? one : many}`;
}

export struct ViewTheme {
	foreground: string;
	background: string;
	accent: string;
	dim: string;
}
