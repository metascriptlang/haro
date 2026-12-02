import { define } from "std/meta";
import { argv } from "std/process";
import { HARO_BUILD } from "../../src/server/buildVersion";
import { PROTOCOL_VERSION } from "../../src/server/protocol";

@include("unistd.h");
@include("stdio.h");
extern function processId(): int32 from "getpid";
extern function readByte(fd: int32, at: Ptr<uint8>, count: uint64): int64 from "read";
extern function flushAll(stream: Ptr<void> | null): int32 from "fflush";

const VARIANT: string = @comptime { return define("installVariant"); };

function candidate(variant: string): void {
	match (argv[1] ?? "") {
		"version" => {
			console.log(`haro-server ${HARO_BUILD} protocol ${PROTOCOL_VERSION} vt fixture`);
		},
		"marker" => { console.log(variant); },
		"linger" => {
			console.log(`READY ${processId()} ${variant}`);
			const _flushed = flushAll(null);
			let byte: uint8[1] = [];
			const count = readByte(0, (byte as Span<uint8>) as Ptr<uint8>, 1);
			if (count != 1) { throw new Error("fixture did not receive its release byte"); }
			console.log(`STILL ${processId()} ${variant}`);
		},
		_ => { throw new Error("fixture needs version, marker or linger"); },
	}
}

candidate(VARIANT);
