class Inbox {
	view: string;
	generation: int32;
	queued: string[] = [];
	waiting: ((command: string) => void)[] = [];

	constructor(view: string, generation: int32) {
		this.view = view;
		this.generation = generation;
	}
}

const inboxes = new Map<int32, Inbox>();
let lastInbox: int32 = 0;

function pruneInboxes(generation: int32): void {
	const stale: int32[] = [];
	for (const [id, box] of inboxes) {
		if (box.generation != generation) {
			stale.push(id);
		}
	}
	for (const id of stale) {
		inboxes.delete(id);
	}
}

export function openInbox(view: string, generation: int32): int32 {
	pruneInboxes(generation);
	lastInbox += 1;
	inboxes.set(lastInbox, new Inbox(view, generation));
	return lastInbox;
}

export function closeInbox(id: int32): void {
	inboxes.delete(id);
}

export function closeInboxes(): void {
	inboxes.clear();
}

export function awaitCommand(
	id: int32,
	settle: (command: string) => void,
): Result<void, string> {
	const box = inboxes.get(id) ?? null;
	if (box === null) {
		return Result.err(
			`nextCommand: inbox ${id} is closed; its view is no longer mounted`,
		);
	}
	if (box.queued.length > 0) {
		settle(box.queued.shift());
	} else {
		box.waiting.push(settle);
	}
	return Result.ok(null);
}

export function deliverCommand(
	view: string,
	command: string,
	generation: int32,
): boolean {
	pruneInboxes(generation);
	let reached = false;
	for (const box of inboxes.values()) {
		if (box.view != view) {
			continue;
		}
		reached = true;
		if (box.waiting.length > 0) {
			box.waiting.shift()(command);
		} else {
			box.queued.push(command);
		}
	}
	return reached;
}

test "a view command waits in each mounted inbox of its view until the view asks, in order" {
	const heard: string[] = [];
	const a = openInbox("sidebar", 1);
	const b = openInbox("sidebar", 1);
	const other = openInbox("statusBar", 1);
	assert deliverCommand("sidebar", "first", 1) &&
		deliverCommand("sidebar", "second", 1);
	assert awaitCommand(a, (c: string): void => {
		heard.push(`a ${c}`);
	}).ok;
	assert awaitCommand(b, (c: string): void => {
		heard.push(`b ${c}`);
	}).ok;
	assert awaitCommand(a, (c: string): void => {
		heard.push(`a ${c}`);
	}).ok;
	assert awaitCommand(other, (c: string): void => {
		heard.push(`other ${c}`);
	}).ok;
	assert heard.join("|") == "a first|b first|a second", heard.join("|");
	assert deliverCommand("statusBar", "toggle", 1);
	assert heard.join("|") == "a first|b first|a second|other toggle", heard.join(
		"|",
	);
	closeInbox(a);
	closeInbox(b);
	closeInbox(other);
}

test "a closed inbox or an older program's inbox gets no command, and a view with none is not reached" {
	const heard: string[] = [];
	const old = openInbox("brand", 1);
	assert awaitCommand(old, (c: string): void => {
		heard.push(`old ${c}`);
	}).ok;
	const shown = openInbox("brand", 2);
	assert awaitCommand(shown, (c: string): void => {
		heard.push(`shown ${c}`);
	}).ok;
	assert deliverCommand("brand", "spin", 2);
	assert heard.join("|") == "shown spin", heard.join("|");
	const gone = awaitCommand(old, (c: string): void => {});
	assert !gone.ok && gone.error.includes("closed"), gone.ok
		? "waits"
		: gone.error;
	closeInbox(shown);
	assert !deliverCommand("brand", "spin", 2);
	assert !deliverCommand("topBar", "spin", 2);
}
