import { HARO_BUILD, HARO_RELEASE, newerRelease } from "../server/buildVersion";
import { PROTOCOL_VERSION } from "../server/protocol";

export struct ServerVersion {
	build: string;
	protocol: uint32;
	vt: string;
	release: string;
}

export function versionOf(out: string): ServerVersion | null {
	const words = out.trim().split(" ");
	const named = words.length == 8 && words[6] == "release";
	if (
		(words.length != 6 && !named) ||
		words[0] != "haro-server" ||
		words[2] != "protocol" ||
		words[4] != "vt"
	) {
		return null;
	}
	const protocol = parseInt(words[3]);
	if (`${protocol}` != words[3] || protocol < 0 || protocol > 0xffffffff) {
		return null;
	}
	return {
		build: words[1],
		protocol: protocol as uint32,
		vt: words[5],
		release: named ? words[7] : "",
	};
}

export function versionLine(vt: string): string {
	const release = HARO_RELEASE == "" ? "" : ` release ${HARO_RELEASE}`;
	return `haro-server ${HARO_BUILD} protocol ${PROTOCOL_VERSION} vt ${vt}` +
		release;
}

export function answersVersion(out: string): boolean {
	const v = versionOf(out);
	return v !== null && v.build == HARO_BUILD && v.protocol == PROTOCOL_VERSION;
}

// The installed server stays unless this window carries a newer release, so an
// older app never puts an older server in its place.
export function keepsInstalled(
	installed: ServerVersion | null,
	release: string,
): boolean {
	return installed !== null && !newerRelease(release, installed.release);
}

test "the version line names the build and the protocol a window compares" {
	const v = versionOf("haro-server abc123 protocol 1 vt 1.2.0-dev+7a1\n");
	assert v !== null;
	if (v !== null) {
		assert v.build == "abc123" && v.protocol == 1 && v.vt == "1.2.0-dev+7a1";
	}
	assert versionOf("haro-server abc123 protocol one vt x") === null;
	assert versionOf("haro-server abc123 protocol 1") === null;
	assert versionOf("haro-server abc123 protocol 4294967295 vt x") !== null;
	assert versionOf("haro-server abc123 protocol 4294967296 vt x") === null;
	assert !answersVersion(`haro-server ${HARO_BUILD} protocol 4294967303 vt x`);
	assert !answersVersion(
		`haro-server ${HARO_BUILD} protocol ${PROTOCOL_VERSION} other x`,
	);
	assert versionOf(versionLine("x")) !== null;
	const named = versionOf("haro-server abc123 protocol 15 vt x release 0.2.0");
	assert named !== null && named.release == "0.2.0";
	assert versionOf("haro-server abc123 protocol 15 vt x release") === null;
	assert versionOf("haro-server abc123 protocol 15 vt x build 0.2.0") === null;
}

test "an app keeps an installed server unless it carries a newer release" {
	const at = (release: string): ServerVersion => ({
		build: "b1",
		protocol: 15,
		vt: "x",
		release,
	});
	assert keepsInstalled(at("0.3.0"), "0.2.0"), "a newer installed server stays";
	assert keepsInstalled(at("0.2.0"), "0.2.0"), "the same release stays";
	assert !keepsInstalled(
		at("0.1.0"),
		"0.2.0",
	), "an older installed server is replaced";
	assert !keepsInstalled(
		at(""),
		"0.2.0",
	), "a server from before releases is older";
	assert keepsInstalled(
		at("0.1.0"),
		"",
	), "an app without a release replaces nothing";
	assert !keepsInstalled(
		null,
		"0.2.0",
	), "a server that does not answer its version is replaced";
}
