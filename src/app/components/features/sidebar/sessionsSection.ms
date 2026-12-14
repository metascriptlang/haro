import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Pressable, View, ScrollView } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, CHROME_SMALL_ICON_SIZE, ChromeAvatarLetter, ChromeCaption, ChromeSmallIcon, ChromeText,
	CHROME_BORDER, CHROME_BUSY, CHROME_IDLE, CHROME_LIVE, CHROME_SELECTED, CHROME_MUTED, CHROME_STRONG,
	HaroSurface, HostId, ICON_MONITOR, ICON_PLUS, ICON_SERVER, ICON_SYNC, ProgramState, SidebarHost, SidebarSession, SessionId,
	StatusDot, machineName,
} from "../../../../surface/surface";
import { AGENT_ROW_HEIGHT, CAPTION_SIZE, INSET, IconColumn, RowKind, RowOf, RowRole, SectionLabel, SidebarRow, TEXT_SIZE } from "./agentsSection";

const AVATAR_COLORS: string[] = [
	"#3b82f6", "#f97316", "#22a06b", "#8b5cf6", "#ec4899", "#eab308",
];
export const AVATAR_SIZE: float64 = 13;
export const AVATAR_RADIUS: float64 = 2.5;
export const AVATAR_FONT_SIZE: float32 = (AVATAR_SIZE * 11 / 18) as float32;
export const ROW_HEIGHT: float64 = 24;

export function avatarColor(host: int32, session: int32): string {
	return AVATAR_COLORS[(((host as int64) + (session as int64)) % 6) as int32];
}

export function avatarInitial(text: string): string {
	if (text == "") { return "?"; }
	const first = text.charCodeAt(0);
	const second = text.length > 1 ? text.charCodeAt(1) : 0;
	const pair = first >= 0xd800 && first <= 0xdbff &&
		second >= 0xdc00 && second <= 0xdfff;
	return text.slice(0, pair ? 2 : 1).toUpperCase();
}

export function sessionOf(hosts: SidebarHost[], row: SidebarRow): SidebarSession | null {
	if (row.kind != RowKind.Session) { return null; }
	const host = hosts.find((h: SidebarHost): boolean => h.id == row.host);
	return host?.sessions.find((s: SidebarSession): boolean => s.id == row.id) ?? null;
}

export function aheadText(commits: int32): string { return `\u{2191}${commits}`; }

export function behindText(commits: int32): string { return `\u{2193}${commits}`; }

export function sidebarRows(hosts: SidebarHost[]): SidebarRow[] {
	const rows: SidebarRow[] = [];
	for (const h of hosts) {
		rows.push({
			key: `${h.id}:machine`, kind: RowKind.Machine, host: h.id, id: 0,
			text: machineName(h), detail: h.live ? "" : h.state,
			role: h.live ? RowRole.Normal : RowRole.Dim,
			state: ProgramState.Idle, live: h.live, app: "", since: 0,
		});
		for (const session of h.sessions) {
			rows.push({
				key: `${h.id}:session:${session.id}`, kind: RowKind.Session,
				host: h.id, id: session.id, text: session.name,
				detail: h.live ? session.detail : "",
				role: !h.live ? RowRole.Dim : h.shown && session.active
					? RowRole.Selected : RowRole.Normal,
				state: ProgramState.Idle, live: h.live, app: "", since: 0,
			});
		}
	}
	return rows;
}

export function MachineIcon(props: { row: RowOf }): NeonNode {
	return <IconColumn><ChromeSmallIcon icon={props.row().host == 0 ? ICON_MONITOR : ICON_SERVER}
		color={CHROME_MUTED} /></IconColumn>;
}

export function MachineName(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
		<ChromeCaption size={props.size ?? CAPTION_SIZE} color={CHROME_MUTED}
			text={props.row().detail == "" ? props.row().text : `${props.row().text} · ${props.row().detail}`} />
	</View>;
}

export function NewSessionButton(props: { haro: HaroSurface; row: RowOf }): NeonNode {
	return <Show when={props.row().live}>
		<View style={{ width: CHROME_SMALL_ICON_SIZE, height: 20, alignItems: "center",
			justifyContent: "center", flexShrink: 0 }}
			onPointerDown={(e: NeonEvent): void => {
				if (e.button == 1) {
					props.haro.run({ kind: AppCommandKind.NewSession, host: props.row().host as HostId, name: null });
				}
			}}>
			<ChromeSmallIcon icon={ICON_PLUS} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function MachineStatus(props: { row: RowOf }): NeonNode {
	return <View style={{ marginLeft: 6 }}>
		<StatusDot fill={props.row().live ? CHROME_LIVE : null}
			ring={props.row().live ? null : CHROME_IDLE} spinning={false} />
	</View>;
}

export function MachineRow(props: { haro: HaroSurface; row: RowOf }): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: ROW_HEIGHT, marginTop: 2, paddingLeft: INSET, paddingRight: 6, flexShrink: 0 }}>
		<MachineIcon row={props.row} />
		<MachineName row={props.row} />
		<NewSessionButton haro={props.haro} row={props.row} />
		<MachineStatus row={props.row} />
	</View>;
}

export function SessionAvatar(props: { row: RowOf }): NeonNode {
	return <View style={{ width: CHROME_SMALL_ICON_SIZE, height: CHROME_SMALL_ICON_SIZE,
		flexShrink: 0, justifyContent: "center" }}>
		<View style={{ width: AVATAR_SIZE, height: AVATAR_SIZE,
			borderRadius: AVATAR_RADIUS, alignItems: "center", justifyContent: "center",
			backgroundColor: props.row().role == RowRole.Dim
				? CHROME_BORDER : avatarColor(props.row().host, props.row().id) }}>
			<ChromeAvatarLetter text={avatarInitial(props.row().text)}
				size={AVATAR_FONT_SIZE} box={AVATAR_SIZE} />
		</View>
	</View>;
}

export function SessionRowFrame(props: {
	haro: HaroSurface;
	row: RowOf;
	hover?: ((inside: boolean) => void) | null;
	children: NeonNode;
}): NeonNode {
	const hover = props.hover ?? null;
	const pressed = (e: NeonEvent): void => {
		const r = props.row();
		if (e.button != 1 || r.kind != RowKind.Session) { return; }
		props.haro.run({ kind: AppCommandKind.SelectSession,
			session: { host: r.host as HostId, session: r.id as SessionId } });
	};
	return <Pressable style={{ flexShrink: 0 }}
		onHoverIn={(e: NeonEvent): void => { if (hover !== null) { hover(true); } }}
		onHoverOut={(e: NeonEvent): void => { if (hover !== null) { hover(false); } }}><View style={{
		flexDirection: "row", height: AGENT_ROW_HEIGHT, marginBottom: 1,
		alignItems: "center", flexShrink: 0,
		paddingLeft: INSET, paddingRight: 8, borderRadius: 6,
		backgroundColor: props.row().role == RowRole.Selected ? CHROME_SELECTED : props.haro.theme().background,
	}} onPointerDown={pressed}>
		{props.children}
	</View></Pressable>;
}

export function SessionName(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
		<ChromeText size={props.size ?? TEXT_SIZE} text={props.row().text}
			color={props.row().role == RowRole.Dim ? CHROME_MUTED : CHROME_STRONG} />
	</View>;
}

export function SessionDetail(props: { haro: HaroSurface; row: RowOf; size?: float64 }): NeonNode {
	const m = props.haro.metrics;
	return <Show when={props.row().detail != ""}>
		<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6,
			maxWidth: props.haro.sidebarCols() * m.cellWidth() * 0.45 }}>
			<ChromeCaption size={props.size ?? CAPTION_SIZE} text={props.row().detail} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function SessionSync(props: {
	haro: HaroSurface;
	row: RowOf;
	size?: float64;
	hovered?: Accessor<boolean> | null;
}): NeonNode {
	const h = props.haro;
	const hovered = props.hovered ?? null;
	const session = (): SidebarSession | null => sessionOf(h.hosts(), props.row());
	const ahead = (): int32 => session()?.ahead ?? 0;
	const behind = (): int32 => session()?.behind ?? 0;
	const tracked = (): boolean => (session()?.upstream ?? "") != "";
	const syncing = (): boolean => session()?.syncing ?? false;
	const offered = (): boolean => tracked() && (hovered === null || hovered());
	const size = props.size ?? CAPTION_SIZE;
	return <View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0, height: ROW_HEIGHT }}>
		<Show when={ahead() > 0}>
			<View style={{ marginLeft: 4 }}>
				<ChromeCaption size={size} text={aheadText(ahead())} color={CHROME_LIVE} />
			</View>
		</Show>
		<Show when={behind() > 0}>
			<View style={{ marginLeft: 4 }}>
				<ChromeCaption size={size} text={behindText(behind())} color={CHROME_BUSY} />
			</View>
		</Show>
		<Show when={syncing()} fallback={
			<Show when={offered()}>
				<View style={{ width: CHROME_SMALL_ICON_SIZE, height: ROW_HEIGHT, marginLeft: 4,
					alignItems: "center", justifyContent: "center" }}
					onPointerDown={(e: NeonEvent): void => {
						if (e.button != 1) { return; }
						e.stopPropagation();
						h.run({ kind: AppCommandKind.SyncSession,
							session: { host: props.row().host as HostId, session: props.row().id as SessionId } });
					}}>
					<ChromeSmallIcon icon={ICON_SYNC} color={CHROME_MUTED} />
				</View>
			</Show>}>
			<View style={{ marginLeft: 4 }}>
				<StatusDot fill={null} ring={CHROME_MUTED} spinning={true} />
			</View>
		</Show>
	</View>;
}

export function SessionRow(props: { haro: HaroSurface; row: RowOf }): NeonNode {
	const [hovered, setHovered] = createSignal<boolean>(false);
	return <SessionRowFrame haro={props.haro} row={props.row} hover={(inside: boolean): void => { setHovered(inside); }}>
		<IconColumn><SessionAvatar row={props.row} /></IconColumn>
		<SessionName row={props.row} />
		<SessionDetail haro={props.haro} row={props.row} />
		<SessionSync haro={props.haro} row={props.row} hovered={hovered} />
	</SessionRowFrame>;
}

export function SessionList(props: { haro: HaroSurface; children: (row: RowOf) => NeonNode }): NeonNode {
	const entry = (item: RowOf, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Machine} fallback={props.children(item)}>
			<MachineRow haro={props.haro} row={item} />
		</Show>;
	return <ScrollView style={{ flexShrink: 1 }}>
		<ForKeyedBy each={sidebarRows(props.haro.hosts())}
			keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
			{entry}
		</ForKeyedBy>
	</ScrollView>;
}

export function SessionsSection(props: { haro: HaroSurface; maxHeight?: string }): NeonNode {
	return <View style={{ flexDirection: "column", flexShrink: 1, maxHeight: props.maxHeight ?? "100%" }}>
		<SectionLabel text="Sessions" />
		<SessionList haro={props.haro}>
			{(row: RowOf): NeonNode => <SessionRow haro={props.haro} row={row} />}
		</SessionList>
	</View>;
}
