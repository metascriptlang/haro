const AVATAR_COLORS: string[] = [
	"#3b82f6",
	"#f97316",
	"#22a06b",
	"#8b5cf6",
	"#ec4899",
	"#eab308",
];

export function avatarColor(host: int32, session: int32): string {
	const at = (host as int64) + (session as int64);
	return AVATAR_COLORS[(at % AVATAR_COLORS.length) as int32];
}

export function avatarInitial(text: string): string {
	if (text == "") { return "?"; }
	const first = text.charCodeAt(0);
	const second = text.length > 1 ? text.charCodeAt(1) : 0;
	const pair = first >= 0xd800 && first <= 0xdbff &&
		second >= 0xdc00 && second <= 0xdfff;
	return text.slice(0, pair ? 2 : 1).toUpperCase();
}

test "avatars keep the first character whole across UTF16 pairs" {
	assert avatarInitial("alpha") == "A";
	assert avatarInitial("đồ án") == "Đ";
	assert avatarInitial("😀 task") == "😀";
	assert avatarInitial("") == "?";
}
