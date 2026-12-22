import { chmod, ensureDir, exists } from "std/fs";
import { join } from "std/fs/path";
import { Connection } from "../server/transport";
import { Dial, DialError, Failure, offline, refused } from "./link";
import { platformOf, serverIn, serversDir } from "./localServer";
import { Ran } from "./serverProcess";
import { answersVersion, versionOf } from "./serverVersion";
import { linger, run, spawnOnSocket } from "./socketChild";
import {
	controlDir,
	paneCommand,
	proxyCommand,
	sshArgs,
	uploadCommand,
	versionCommand,
} from "./sshCommand";

const OWNER_ONLY_DIR: int32 = 0o700;
const SSH_FAILED: int32 = 255;
export const NEEDS_KEY = "ssh needs a key or Tailscale SSH";

export function sshFailure(err: string): DialError {
	if (err.includes("Permission denied")) { return refused(NEEDS_KEY); }
	if (err.includes("Host key verification failed")) { return refused(err); }
	return offline(err == "" ? "ssh could not reach the host" : err);
}

function unkept(destination: string, why: string): DialError {
	return {
		failure: Failure.Unkept,
		why: why,
		command: paneCommand(destination),
	};
}

async function ssh(args: string[]): Promise<Result<Ran, DialError>> {
	const ran = await run(args);
	if (!ran.ok) { return Result.err(refused(ran.error)); }
	if (ran.value.code == SSH_FAILED) {
		return Result.err(sshFailure(ran.value.err));
	}
	return Result.ok(ran.value);
}

enum Installed {
	Current,
	Stale,
	Missing,
}

async function installed(
	destination: string,
): Promise<Result<Installed, DialError>> {
	const ran = try await ssh(sshArgs(destination, versionCommand()));
	if (ran.code != 0) { return Result.ok(Installed.Missing); }
	if (answersVersion(ran.out)) { return Result.ok(Installed.Current); }
	return Result.ok(
		versionOf(ran.out) === null ? Installed.Missing : Installed.Stale,
	);
}

async function uploadRefusal(
	destination: string,
	uploading: () => void,
): Promise<Result<string | null, DialError>> {
	const uname = try await ssh(sshArgs(destination, "uname -sm"));
	const platform = uname.code == 0 ? platformOf(uname.out) : null;
	if (platform === null) {
		return Result.ok(`no Haro server is built for ${uname.out.trim()}`);
	}
	const bundle = join(serversDir(), platform);
	if (!exists(serverIn(bundle))) {
		return Result.ok(`no Haro server for ${platform} beside this app`);
	}
	uploading();
	const put = try await ssh(uploadCommand(destination, bundle));
	if (put.code != 0) {
		const said = put.out.trim();
		const why = said == "" ? put.err : said;
		return Result.ok(
			why == ""
				? `the upload failed (exit ${put.code})`
				: `the upload failed: ${why}`,
		);
	}
	return Result.ok(null);
}

function proxied(
	destination: string,
	socket: string | null,
): Result<Connection, DialError> {
	const s = spawnOnSocket(sshArgs(destination, proxyCommand(socket)));
	if (!s.ok) { return Result.err(refused(s.error)); }
	const _reaped = linger(s.value);
	return Result.ok(new Connection(s.value.fd));
}

export function sshDial(
	destination: string,
	socket: string | null = null,
): Dial {
	return async (uploading: () => void): Promise<
		Result<Connection, DialError>
	> => {
		const dir = controlDir();
		if (!ensureDir(dir).ok || !chmod(dir, OWNER_ONLY_DIR).ok) {
			return Result.err(refused(`${dir} cannot hold ssh's control sockets`));
		}
		const found = try await installed(destination);
		if (found != Installed.Current) {
			const refusal = try await uploadRefusal(destination, uploading);
			if (refusal !== null) {
				return Result.err(
					found == Installed.Stale
						? refused(refusal)
						: unkept(destination, refusal),
				);
			}
			if ((try await installed(destination)) != Installed.Current) {
				return Result.err(
					refused("the uploaded Haro server does not answer version"),
				);
			}
		}
		return proxied(destination, socket);
	};
}

test "ssh that asks for a password is refused, an unreachable host is offline" {
	const password = sshFailure(
		"me@box: Permission denied (publickey,password).",
	);
	assert password.failure == Failure.Refused && password.why == NEEDS_KEY;
	assert sshFailure("Host key verification failed.").failure == Failure.Refused;
	const gone = sshFailure(
		"ssh: connect to host box port 22: Connection refused",
	);
	assert gone.failure == Failure.Offline;
	assert gone.why == "ssh: connect to host box port 22: Connection refused";
}
