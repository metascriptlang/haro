@include("runtime/io/engine.h");

import { close } from "std/net";

extern function msIoEngineCancelFd_ms(fd: int32): void;

when (macos) {
	@include("sys/socket.h");

	extern const SOL_SOCKET: int32 from "SOL_SOCKET";
	extern const SO_SNDBUF: int32 from "SO_SNDBUF";
	extern const SO_RCVBUF: int32 from "SO_RCVBUF";
	extern function setsockopt(
		fd: int32,
		level: int32,
		name: int32,
		ref value: int32,
		len: uint32,
	): int32;

	const MACOS_LOCAL_SOCKET_BUFFER_BYTES: int32 = 1024 * 1024;
}

export function closeInUse(fd: int32): void {
	msIoEngineCancelFd_ms(fd);
	close(fd);
}

export function widened(fd: int32): int32 {
	when (macos) {
		let size = MACOS_LOCAL_SOCKET_BUFFER_BYTES;
		const bytes = sizeof int32 as uint32;
		const _sending = setsockopt(fd, SOL_SOCKET, SO_SNDBUF, size, bytes);
		const _receiving = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, size, bytes);
	}
	return fd;
}
