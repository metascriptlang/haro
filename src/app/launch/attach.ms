import { dialUnix } from "../../client/connect";
import { DialError, Linked, attachFrom } from "../../client/link";
import { Connection, connectToUnix } from "../../server/transport";
import { vtBuild } from "../../vt/snapshot";

export const ATTACH_TIMEOUT_MS: int32 = 5000;
export const HELLO_COLS: int32 = 80;
export const HELLO_ROWS: int32 = 24;

export async function attachAt(
	connection: Connection,
	path: string,
): Promise<Result<Linked, DialError>> {
	return await attachFrom(
		connection,
		dialUnix(path),
		(): void => {},
		vtBuild(),
		HELLO_COLS,
		HELLO_ROWS,
		ATTACH_TIMEOUT_MS,
	);
}

export async function connectAndAttach(
	path: string,
): Promise<Result<Linked, string>> {
	const connected = await connectToUnix(path, ATTACH_TIMEOUT_MS);
	if (!connected.ok) {
		return Result.err(
			`no server answered at ${path}: ${connected.error.toString()}`,
		);
	}
	const got = await attachAt(connected.value, path);
	if (!got.ok) {
		return Result.err(got.error.why);
	}
	return Result.ok(got.value);
}
