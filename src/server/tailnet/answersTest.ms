import { readFile } from "std/fs";
import { peerFromWhois, peersFromStatus, selfFromStatus } from "./answers";
import {
	PeerInfo,
	TailnetAllow,
	TailnetError,
	TailnetFault,
	TailnetPeer,
	TailnetSelf,
	admit,
	identityOf,
} from "./identity";
import { parsed } from "./jsonFields";
import { listenAddress } from "./listen";
import { ME, TESTDATA, faultOf } from "./rig";

function fixture(name: string): string {
	const read = readFile(TESTDATA + name);
	return read.ok ? read.value : "";
}

function selfOf(status: string): Result<TailnetSelf, TailnetError> {
	return selfFromStatus(try parsed(status, "status"));
}

function peersOf(status: string): Result<Vec<TailnetPeer>, TailnetError> {
	return peersFromStatus(try parsed(status, "status"), ME);
}

function admittedAs(
	whois: string,
	self: TailnetSelf,
	allow: TailnetAllow,
): Result<PeerInfo, TailnetError> {
	return admit(try peerFromWhois(try parsed(whois, "whois")), self, allow);
}

function admitted(whois: string): Result<PeerInfo, TailnetError> {
	return admittedAs(whois, ME, TailnetAllow.Owner);
}

test "status names our tailnet addresses, user and host" {
	const self = selfOf(fixture("status.json"));
	assert self.ok;
	if (self.ok) {
		assert self.value.ipv4 == "100.100.1.1";
		assert self.value.ipv6 == "fd7a:115c:a1e0::1:1";
		assert self.value.userId == 7000000000000001;
		assert self.value.loginName == "person@example.com";
		assert self.value.hostName == "studio";
		assert listenAddress(self.value) == "100.100.1.1";
	}
}

test "a status that is not Running is NotRunning naming the state" {
	const r = selfOf(`{"BackendState":"NeedsLogin","Self":null}`);
	assert faultOf(r) == TailnetFault.NotRunning;
	assert !r.ok && r.error.detail.contains("NeedsLogin");
}

test "a status of the wrong shape is BadOutput naming the field" {
	const cases = [
		[`{"BackendState":"Running"}`, "status.Self is missing"],
		[
			`{"BackendState":"Running","Self":{"TailscaleIPs":["100.64.0.1"],"UserID":"7"}}`,
			"Self.UserID is not an integer",
		],
		[
			`{"BackendState":"Running","Self":{"TailscaleIPs":["fd7a:115c:a1e0::1"]}}`,
			"Self.TailscaleIPs holds no IPv4",
		],
		[
			`{"BackendState":"Running","Self":{"TailscaleIPs":["100.64.0.1"],"UserID":7},"User":{}}`,
			"User.7 is missing",
		],
		[`[]`, "status is not an object"],
		[`{"BackendState":`, ""],
	];
	for (const c of cases) {
		const r = selfOf(c[0]);
		assert faultOf(r) == TailnetFault.BadOutput;
		assert !r.ok && (c[1] == "" || r.error.detail == c[1]);
	}
}

test "peers are our own online devices with host name, address and OS" {
	const found = peersOf(fixture("status.json"));
	assert found.ok;
	if (found.ok) {
		assert found.value.length == 2;
		assert found.value[0].hostName == "build-1";
		assert found.value[0].address == "100.100.1.2";
		assert found.value[0].os == "linux";
		assert found.value[1].hostName == "pc";
		assert found.value[1].address == "100.100.1.4";
		assert found.value[1].os == "windows";
	}
}

test "a status with no peers lists none" {
	const found = peersOf(`{"Peer":null}`);
	assert found.ok && found.value.length == 0;
}

test "a device of our own user is allowed" {
	const allowed = admitted(fixture("whoisOwn.json"));
	assert allowed.ok;
	if (allowed.ok) {
		assert allowed.value.hostName == "build-1";
		assert allowed.value.os == "linux";
		assert allowed.value.loginName == "person@example.com";
		assert allowed.value.userId == ME.userId;
	}
}

test "a device of another user is refused naming both users" {
	const refused = admitted(fixture("whoisOther.json"));
	assert faultOf(refused) == TailnetFault.OtherUser;
	assert !refused.ok &&
		refused.error.detail ==
			"friend-box belongs to friend@example.com, not person@example.com";
}

test "a tagged device has no owner, so only allow-identified lets it in" {
	const refused = admitted(fixture("whoisTagged.json"));
	assert faultOf(refused) == TailnetFault.NoOwner;
	assert !refused.ok &&
		refused.error.detail ==
			"ci-runner is a tagged device (tag:ci) with no owner, not person@example.com";
	const letIn = admittedAs(
		fixture("whoisTagged.json"),
		ME,
		TailnetAllow.Identified,
	);
	assert letIn.ok;
	if (letIn.ok) { assert identityOf(letIn.value) == "tag:ci on ci-runner"; }
}

test "allow-identified lets in another user, named by its login" {
	const other = admittedAs(
		fixture("whoisOther.json"),
		ME,
		TailnetAllow.Identified,
	);
	assert other.ok;
	if (other.ok) {
		assert identityOf(other.value) == "friend@example.com on friend-box";
	}
}

test "a tagged machine admits nobody as its owner, not even a device of the same user id" {
	const status = fixture("status.json").replace(
		`"UserID": 7000000000000001,`,
		`"UserID": 7000000000000001, "Tags": ["tag:server"],`,
	);
	const self = selfOf(status);
	assert self.ok;
	if (!self.ok) { return; }
	assert self.value.tagged;
	const refused = admittedAs(
		fixture("whoisOwn.json"),
		self.value,
		TailnetAllow.Owner,
	);
	assert faultOf(refused) == TailnetFault.NoOwner;
	assert !refused.ok &&
		refused.error.detail.includes("--tailnet-allow-identified");
	assert admittedAs(
		fixture("whoisOwn.json"),
		self.value,
		TailnetAllow.Identified,
	).ok;
	const untagged = selfOf(fixture("status.json"));
	assert untagged.ok && !untagged.value.tagged;
}

test "a whois whose node and profile disagree on the user is BadOutput" {
	const r = admitted(
		`{"Node":{"User":1,"ComputedName":"x"},"UserProfile":{"ID":2,"LoginName":"a"}}`,
	);
	assert faultOf(r) == TailnetFault.BadOutput;
	assert !r.ok && r.error.detail == "Node.User 1 is not UserProfile.ID 2";
}
