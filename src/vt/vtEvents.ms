export struct DesktopNotification {
	title: string;
	body: string;
}

export struct CommandDone {
	exitCode: int32 | null;
	command: string;
	durationMs: float64 | null;
	prompt: int32 | null;
	output: int32 | null;
	end: int32;
}

export enum ShellStep {
	Prompt,
	CommandDone,
}

export struct ShellMark = match (step: ShellStep) {
	ShellStep.Prompt => { at: int32 },
	ShellStep.CommandDone => { done: CommandDone },
};

export struct VtEvents {
	bells: int32;
	titleChanged: boolean;
	pwdChanged: boolean;
	metadataChanged: boolean;
	notifications: Vec<DesktopNotification>;
	shell: Vec<ShellMark>;
}

export function noEvents(): VtEvents {
	return {
		bells: 0, titleChanged: false, pwdChanged: false,
		metadataChanged: false, notifications: [], shell: [],
	};
}
