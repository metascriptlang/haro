import { define } from "std/meta";

export const HARO_BUILD: string = @comptime {
	const given = define("haroBuild");
	return given == "" ? "dev" : given;
};

// The release tools/build/release.ms declares, raised by hand for each release: a window replaces only a server of an
// older release, so a development build, which carries its last release, replaces none.
export const HARO_RELEASE: string = @comptime { return define("haroRelease"); };

struct Release {
	numbers: int64[];
	pre: string | null;
}

function releaseOf(v: string): Release {
	const dash = v.indexOf("-");
	const numbers = (dash < 0 ? v : v.slice(0, dash)).split(".").map((n: string): int64 =>
		n != "" && [...n].every((c: string): boolean => c >= "0" && c <= "9") ? parseInt(n) as int64 : 0);
	return { numbers, pre: dash < 0 ? null : v.slice(dash + 1) };
}

export function newerRelease(a: string, b: string): boolean {
	const x = releaseOf(a);
	const y = releaseOf(b);
	for (let i = 0; i < Math.min(x.numbers.length, y.numbers.length); i++) {
		if (x.numbers[i] != y.numbers[i]) { return x.numbers[i] > y.numbers[i]; }
	}
	if (x.numbers.length != y.numbers.length) { return x.numbers.length > y.numbers.length; }
	const xp = x.pre;
	const yp = y.pre;
	if (xp === null) { return yp !== null; }
	return yp !== null && xp > yp;
}

test "a release is newer by its first larger number, a release beats its prerelease, and an unnamed one is the oldest" {
	assert newerRelease("0.2.0", "0.1.9") && newerRelease("1.0.0", "0.9.9") && newerRelease("0.1.10", "0.1.9");
	assert !newerRelease("0.1.0", "0.1.0") && !newerRelease("0.1.0", "0.2.0");
	assert newerRelease("0.2.0", "0.2.0-rc1") && !newerRelease("0.2.0-rc1", "0.2.0");
	assert newerRelease("0.2.0-rc2", "0.2.0-rc1");
	assert newerRelease("0.1.0", "") && !newerRelease("", "0.1.0") && !newerRelease("", "");
	assert !newerRelease("0.1a.0", "0.0.9") && newerRelease("0.1.0", "0.1a.0");
}
