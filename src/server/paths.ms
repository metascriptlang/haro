import { join } from "std/fs/path";
import { homeDir } from "std/os";

export const BIN_SUBDIR = "bin";
export const BIN_ENTRY = "haro-server";
export const SERVER_PATH = `.haro/${BIN_SUBDIR}/${BIN_ENTRY}`;

export function localServerPath(): string {
	return join(homeDir(), SERVER_PATH);
}
