export struct SidebarPane {
	id: int32;
	title: string;
	cwd: string;
	focused: boolean;
	badge: string;
}

export struct SidebarTab {
	id: int32;
	title: string;
	active: boolean;
	attention: boolean;
	panes: SidebarPane[];
}

export struct SidebarHost {
	id: int32;
	label: string;
	state: string;
	latency: string;
	reason: string;
	header: boolean;
	live: boolean;
	tabs: SidebarTab[];
}

export struct ViewTheme {
	foreground: string;
	background: string;
	accent: string;
	dim: string;
}
