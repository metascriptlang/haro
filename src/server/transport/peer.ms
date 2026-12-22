when (!windows) {
	@include("sys/socket.h");
	@include("netinet/in.h");
	@include("arpa/inet.h");

	extern struct PeerStorage from "struct sockaddr_storage" {
		ss_family: uint16;
	}
	extern struct PeerSockaddr from "struct sockaddr" { sa_family: uint16; }
	extern struct PeerIn4Addr from "struct in_addr" { s_addr: uint32; }
	extern struct PeerIn4 from "struct sockaddr_in" {
		sin_port: uint16;
		sin_addr: PeerIn4Addr;
	}
	extern const AF_INET: int32 from "AF_INET";
	extern function peerName(
		fd: int32,
		addr: Ptr<PeerSockaddr>,
		ref len: uint32,
	): int32 from "getpeername";
	extern function ntohs(v: uint16): uint16;
	extern function ntop(
		family: int32,
		src: Ptr<void>,
		dst: Ptr<uint8>,
		size: uint32,
	): Ptr<void> | null from "inet_ntop";
}

export struct PeerProgram {
	pid: int32;
	path: string;
}

when (macos) {
	@include("sys/un.h");
	@include("libproc.h");

	extern const SOL_LOCAL: int32 from "SOL_LOCAL";
	extern const LOCAL_PEERPID: int32 from "LOCAL_PEERPID";
	extern const PROC_PIDPATHINFO_MAXSIZE: int32 from "PROC_PIDPATHINFO_MAXSIZE";
	extern function getsockopt(
		fd: int32,
		level: int32,
		name: int32,
		value: Ptr<int32>,
		ref len: uint32,
	): int32;
	extern function proc_pidpath(
		pid: int32,
		buf: Ptr<uint8>,
		size: uint32,
	): int32;

	function peerPid(fd: int32): int32 {
		let pid: Vec<int32> = [0];
		let len: uint32 = sizeof int32 as uint32;
		const at = pid as Span<int32> as Ptr<int32>;
		const asked = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, at, len);
		return asked == 0 ? pid[0] : 0;
	}

	function programOf(pid: int32): string {
		let path: Vec<uint8> = new Array(PROC_PIDPATHINFO_MAXSIZE);
		const got = proc_pidpath(
			pid,
			path as Span<uint8> as Ptr<uint8>,
			PROC_PIDPATHINFO_MAXSIZE as uint32,
		);
		return got <= 0 ? "" : path.slice(0, got).asString();
	}
} else when (!windows) {
	@include("unistd.h");

	extern const SOL_SOCKET: int32 from "SOL_SOCKET";
	extern const SO_PEERCRED: int32 from "SO_PEERCRED";
	extern function getsockopt(
		fd: int32,
		level: int32,
		name: int32,
		value: Ptr<int32>,
		ref len: uint32,
	): int32;
	extern function readlink(
		path: cstring,
		buf: Ptr<uint8>,
		size: uint64,
	): int64;

	const PROGRAM_PATH_BYTES: int32 = 4096;

	function peerPid(fd: int32): int32 {
		let cred: Vec<int32> = [0, 0, 0];
		let len: uint32 = (3 * sizeof int32) as uint32;
		const at = cred as Span<int32> as Ptr<int32>;
		const asked = getsockopt(fd, SOL_SOCKET, SO_PEERCRED, at, len);
		return asked == 0 ? cred[0] : 0;
	}

	function programOf(pid: int32): string {
		let path: Vec<uint8> = new Array(PROGRAM_PATH_BYTES);
		const got = readlink(
			`/proc/${pid}/exe`,
			path as Span<uint8> as Ptr<uint8>,
			PROGRAM_PATH_BYTES as uint64,
		);
		return got <= 0 ? "" : path.slice(0, got as int32).asString();
	}
}

when (windows) {
	export function peerAddress(fd: int32): string | null {
		return null;
	}

	export function peerProgram(fd: int32): PeerProgram | null {
		return null;
	}
} else {
	const ADDRESS_TEXT_BYTES: int32 = 64;

	export function peerProgram(fd: int32): PeerProgram | null {
		const pid = peerPid(fd);
		return pid <= 0 ? null : { pid: pid, path: programOf(pid) };
	}

	export function peerAddress(fd: int32): string | null {
		let peer: PeerStorage = {};
		let len: uint32 = sizeof PeerStorage as uint32;
		if (peerName(fd, peer as Ptr<PeerSockaddr>, len) != 0) { return null; }
		if ((peer.ss_family as int32) != AF_INET) { return null; }
		const v4 = peer as Ptr<PeerIn4>;
		let text: Vec<uint8> = new Array(ADDRESS_TEXT_BYTES);
		const at = text as Span<uint8> as Ptr<uint8>;
		const address = v4[0].sin_addr as Ptr<void>;
		const size = ADDRESS_TEXT_BYTES as uint32;
		if (ntop(AF_INET, address, at, size) === null) { return null; }
		const end = text.indexOf(0);
		const host = text.slice(0, end < 0 ? text.length : end).asString();
		return `${host}:${ntohs(v4[0].sin_port)}`;
	}
}
