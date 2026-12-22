import {
	Accessor,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import {
	ForKeyedBy,
	Show,
} from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	Pressable,
	ScrollView,
	View,
} from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind,
	CHROME_BORDER,
	CHROME_BUSY,
	CHROME_IDLE,
	CHROME_LIVE,
	CHROME_MUTED,
	CHROME_SELECTED,
	CHROME_SMALL_ICON_SIZE,
	CHROME_STRONG,
	ChromeAvatarLetter,
	ChromeCaption,
	ChromeSmallIcon,
	ChromeText,
	HaroSurface,
	HostId,
	ICON_MONITOR,
	ICON_PLUS,
	ICON_SERVER,
	ICON_SYNC,
	SessionId,
	SidebarSession,
	StatusDot,
} from "../../../../surface/surface";
import { avatarColor, avatarInitial } from "../../ui/avatar";
import {
	RowKind,
	RowOf,
	RowRole,
	SidebarRow,
	pressCommand,
	sessionOf,
	sessionRows,
} from "./rows";
import {
	AGENT_ROW_HEIGHT,
	CAPTION_SIZE,
	INSET,
	IconColumn,
	ROW_HEIGHT,
	SectionLabel,
	TEXT_SIZE,
} from "./sectionParts";

export const AVATAR_SIZE: float64 = 13;
export const AVATAR_FONT_SIZE: float32 = (AVATAR_SIZE * 11 / 18) as float32;
const AVATAR_RADIUS: float64 = 2.5;
const COMMITS_AHEAD = "\u{2191}";
const COMMITS_BEHIND = "\u{2193}";

export function MachineIcon(props: { row: RowOf }): NeonNode {
	return <IconColumn>
		<ChromeSmallIcon
			icon={props.row().host == 0 ? ICON_MONITOR : ICON_SERVER}
			color={CHROME_MUTED} />
	</IconColumn>;
}

export function MachineName(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
		<ChromeCaption size={props.size ?? CAPTION_SIZE} color={CHROME_MUTED}
			text={props.row().detail == ""
				? props.row().text
				: `${props.row().text} · ${props.row().detail}`} />
	</View>;
}

export function NewSessionButton(props: {
	haro: HaroSurface;
	row: RowOf;
}): NeonNode {
	const pressed = (e: NeonEvent): void => {
		if (e.button != 1) { return; }
		props.haro.run({
			kind: AppCommandKind.NewSession,
			host: props.row().host as HostId,
			name: null,
		});
	};
	return <Show when={props.row().live}>
		<View style={{ width: CHROME_SMALL_ICON_SIZE, height: 20,
			alignItems: "center", justifyContent: "center", flexShrink: 0 }}
			onPointerDown={pressed}>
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

export function MachineRow(props: {
	haro: HaroSurface;
	row: RowOf;
}): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: ROW_HEIGHT, marginTop: 2, paddingLeft: INSET, paddingRight: 6,
		flexShrink: 0 }}>
		<MachineIcon row={props.row} />
		<MachineName row={props.row} />
		<NewSessionButton haro={props.haro} row={props.row} />
		<MachineStatus row={props.row} />
	</View>;
}

export function SessionAvatar(props: { row: RowOf }): NeonNode {
	return <View style={{ width: CHROME_SMALL_ICON_SIZE,
		height: CHROME_SMALL_ICON_SIZE, flexShrink: 0,
		justifyContent: "center" }}>
		<View style={{ width: AVATAR_SIZE, height: AVATAR_SIZE,
			borderRadius: AVATAR_RADIUS, alignItems: "center",
			justifyContent: "center",
			backgroundColor: props.row().role == RowRole.Dim
				? CHROME_BORDER
				: avatarColor(props.row().host, props.row().id) }}>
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
	const h = props.haro;
	const pressed = (e: NeonEvent): void => {
		const command = props.row().pressCommand();
		if (e.button == 1 && command !== null) { h.run(command); }
	};
	return <Pressable style={{ flexShrink: 0 }}
		onHoverIn={(e: NeonEvent): void => { props.hover?.(true); }}
		onHoverOut={(e: NeonEvent): void => { props.hover?.(false); }}>
		<View style={{
			flexDirection: "row", height: AGENT_ROW_HEIGHT, marginBottom: 1,
			alignItems: "center", flexShrink: 0,
			paddingLeft: INSET, paddingRight: 8, borderRadius: 6,
			backgroundColor: props.row().role == RowRole.Selected
				? CHROME_SELECTED : h.theme().background,
		}} onPointerDown={pressed}>
			{props.children}
		</View>
	</Pressable>;
}

export function SessionName(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
		<ChromeText size={props.size ?? TEXT_SIZE} text={props.row().text}
			color={props.row().role == RowRole.Dim
				? CHROME_MUTED : CHROME_STRONG} />
	</View>;
}

export function SessionDetail(props: {
	haro: HaroSurface;
	row: RowOf;
	size?: float64;
}): NeonNode {
	const h = props.haro;
	return <Show when={props.row().detail != ""}>
		<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6,
			maxWidth: h.sidebarCols() * h.metrics.cellWidth() * 0.45 }}>
			<ChromeCaption size={props.size ?? CAPTION_SIZE}
				text={props.row().detail} color={CHROME_MUTED} />
		</View>
	</Show>;
}

function CommitCount(props: {
	arrow: string;
	commits: Accessor<int32>;
	color: string;
	size: float64;
}): NeonNode {
	return <Show when={props.commits() > 0}>
		<View style={{ marginLeft: 4 }}>
			<ChromeCaption size={props.size} color={props.color}
				text={`${props.arrow}${props.commits()}`} />
		</View>
	</Show>;
}

function SyncButton(props: { onPress: () => void }): NeonNode {
	const pressed = (e: NeonEvent): void => {
		if (e.button != 1) { return; }
		e.stopPropagation();
		props.onPress();
	};
	return <View style={{ width: CHROME_SMALL_ICON_SIZE, height: ROW_HEIGHT,
		marginLeft: 4, alignItems: "center", justifyContent: "center" }}
		onPointerDown={pressed}>
		<ChromeSmallIcon icon={ICON_SYNC} color={CHROME_MUTED} />
	</View>;
}

export function SessionSync(props: {
	haro: HaroSurface;
	row: RowOf;
	size?: float64;
	hovered?: Accessor<boolean> | null;
}): NeonNode {
	const h = props.haro;
	const size = props.size ?? CAPTION_SIZE;
	const hovered = props.hovered ?? null;
	const session = (): SidebarSession | null =>
		sessionOf(h.hosts(), props.row());
	const offered = (): boolean => (session()?.upstream ?? "") != "" &&
		(hovered === null || hovered());
	const sync = (): void => {
		h.run({ kind: AppCommandKind.SyncSession, session: {
			host: props.row().host as HostId,
			session: props.row().id as SessionId,
		} });
	};
	return <View style={{ flexDirection: "row", alignItems: "center",
		flexShrink: 0, height: ROW_HEIGHT }}>
		<CommitCount arrow={COMMITS_AHEAD} commits={session()?.ahead ?? 0}
			color={CHROME_LIVE} size={size} />
		<CommitCount arrow={COMMITS_BEHIND} commits={session()?.behind ?? 0}
			color={CHROME_BUSY} size={size} />
		<Show when={session()?.syncing ?? false} fallback={
			<Show when={offered()}><SyncButton onPress={sync} /></Show>}>
			<View style={{ marginLeft: 4 }}>
				<StatusDot fill={null} ring={CHROME_MUTED} spinning={true} />
			</View>
		</Show>
	</View>;
}

export function SessionRow(props: {
	haro: HaroSurface;
	row: RowOf;
}): NeonNode {
	const [hovered, setHovered] = createSignal<boolean>(false);
	return <SessionRowFrame haro={props.haro} row={props.row}
		hover={(inside: boolean): void => { setHovered(inside); }}>
		<IconColumn><SessionAvatar row={props.row} /></IconColumn>
		<SessionName row={props.row} />
		<SessionDetail haro={props.haro} row={props.row} />
		<SessionSync haro={props.haro} row={props.row} hovered={hovered} />
	</SessionRowFrame>;
}

export function SessionList(props: {
	haro: HaroSurface;
	children: (row: RowOf) => NeonNode;
}): NeonNode {
	return <ScrollView style={{ flexShrink: 1 }}>
		<ForKeyedBy each={sessionRows(props.haro.hosts())}
			keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
			{(item: RowOf, index: Accessor<number>): NeonNode =>
				<Show when={item().kind == RowKind.Machine}
					fallback={props.children(item)}>
					<MachineRow haro={props.haro} row={item} />
				</Show>}
		</ForKeyedBy>
	</ScrollView>;
}

export function SessionsSection(props: {
	haro: HaroSurface;
	maxHeight?: string;
}): NeonNode {
	return <View style={{ flexDirection: "column", flexShrink: 1,
		maxHeight: props.maxHeight ?? "100%" }}>
		<SectionLabel text="Sessions" />
		<SessionList haro={props.haro}>
			{(row: RowOf): NeonNode =>
				<SessionRow haro={props.haro} row={row} />}
		</SessionList>
	</View>;
}
