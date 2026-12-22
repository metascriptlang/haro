when (macos) {
	import {
		MenuItem,
		MenuRole,
		ModAlt,
		ModCmd,
		ModShift,
		Submenu,
		setAppMenu,
	} from "../../../../ion/src/index";

	function menuBar(): Submenu[] {
		return [
			{
				title: "",
				items: [
					MenuItem.standard(MenuRole.About),
					MenuItem.separator(),
					MenuItem.action("open_config", "Settings…", ",", ModCmd),
					MenuItem.action("reload_config", "Reload Configuration", ",", ModCmd | ModShift),
					MenuItem.separator(),
					MenuItem.standard(MenuRole.Hide),
					MenuItem.standard(MenuRole.HideOthers),
					MenuItem.standard(MenuRole.ShowAll),
					MenuItem.separator(),
					MenuItem.standard(MenuRole.Quit),
				],
			},
			{
				title: "File",
				items: [
					MenuItem.action("new_tab_on_host", "New Tab on Host…", "t", ModCmd | ModAlt),
					MenuItem.action("add_remote_host", "Add Remote Host…", "", 0),
					MenuItem.action("remove_remote_host", "Remove Remote Host…", "", 0),
					MenuItem.separator(),
					MenuItem.action("close_pane", "Close Pane", "w", ModCmd),
					MenuItem.action("close_window", "Close Window", "w", ModCmd | ModShift),
				],
			},
			{
				title: "Edit",
				items: [
					MenuItem.action("copy", "Copy", "c", ModCmd),
					MenuItem.action("paste", "Paste", "v", ModCmd),
					MenuItem.action("select_all", "Select All", "a", ModCmd),
				],
			},
			{
				title: "View",
				items: [
					MenuItem.action("toggle_sidebar", "Toggle Sidebar", "", 0),
					MenuItem.action("find_agent", "Go to Agent…", "p", ModCmd),
					MenuItem.action("clear_scrollback", "Clear Scrollback", "k", ModCmd),
					MenuItem.separator(),
					MenuItem.action("increase_font_size", "Increase Font Size", "=", ModCmd),
					MenuItem.action("decrease_font_size", "Decrease Font Size", "-", ModCmd),
					MenuItem.action("reset_font_size", "Reset Font Size", "0", ModCmd),
				],
			},
			{
				title: "Window",
				items: [MenuItem.standard(MenuRole.Minimize), MenuItem.standard(MenuRole.Zoom)],
			},
		];
	}
}

export function showMenuBar(): Result<void, string> {
	when (macos) {
		const bar = setAppMenu(menuBar());
		if (!bar.ok) { return Result.err(bar.error); }
	}
	return Result.ok(null);
}
