const LABEL_PREFIX = "dev.haro.server.";
const STALE_MS: float64 = 60000;
export const SENTINEL = "--haro-launchd";
export const DETACH_ENV = "HARO_LAUNCHD_DETACH";

export function jobLabel(pid: int32, nowMs: float64): string {
	return `${LABEL_PREFIX}${pid}.${nowMs}`;
}

export function isStale(stampMs: float64, nowMs: float64): boolean {
	return nowMs - stampMs >= STALE_MS;
}

function xml(value: string): Result<string, string> {
	if (value.includes("\uFFFE") || value.includes("\uFFFF")) {
		return Result.err("a launchd value holds an XML noncharacter");
	}
	for (const c of value) {
		if (c.charCodeAt(0) < 0x20 && c != "\t" && c != "\n") {
			return Result.err("a launchd value holds an XML control character");
		}
	}
	return Result.ok(
		value
			.replaceAll("&", "&amp;")
			.replaceAll("<", "&lt;")
			.replaceAll(">", "&gt;")
			.replaceAll('"', "&quot;"),
	);
}

export struct JobSpec {
	label: string;
	exe: string;
	dir: string;
	log: string;
	socket: string;
	umask: int32;
}

function entry(key: string, value: string): Result<string, string> {
	return Result.ok(`<key>${key}</key><string>${try xml(value)}</string>`);
}

export function plist(job: JobSpec): Result<string, string> {
	let out = '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>';
	out += try entry("Label", job.label);
	out += "<key>ProgramArguments</key><array>";
	out += `<string>${try xml(job.exe)}</string>`;
	out += `<string>${SENTINEL}</string></array>`;
	out += "<key>EnvironmentVariables</key>";
	out += `<dict>${try entry(DETACH_ENV, job.socket)}</dict>`;
	out += try entry("WorkingDirectory", job.dir);
	out += try entry("StandardInPath", "/dev/null");
	out += try entry("StandardOutPath", "/dev/null");
	out += try entry("StandardErrorPath", job.log);
	out += try entry("ProcessType", "Interactive");
	out += "<key>RunAtLoad</key><false/><key>KeepAlive</key><false/>";
	out += "<key>AbandonProcessGroup</key><true/>";
	out += `<key>Umask</key><integer>${job.umask}</integer></dict></plist>`;
	return Result.ok(out);
}

// `launchctl list` rows are `<pid|-> <status> <label>`; a job of ours with no
// pid that is a minute old has finished its one run and was left behind by a
// launcher that died before removing it.
export function staleLabels(list: string, nowMs: float64): string[] {
	const out: string[] = [];
	for (const line of list.split("\n")) {
		const fields = line
			.replaceAll("\t", " ")
			.split(" ")
			.filter((f: string): boolean => f != "");
		if (fields.length < 3 || fields[0] != "-") { continue; }
		const label = fields[2];
		if (!label.startsWith(LABEL_PREFIX)) { continue; }
		const dot = label.lastIndexOf(".");
		const stamp = Number(label.slice(dot + 1));
		if (dot < LABEL_PREFIX.length || Number.isNaN(stamp)) { continue; }
		if (isStale(stamp, nowMs)) { out.push(label); }
	}
	return out;
}

export function jobState(output: string): string {
	const keys = [
		"state =",
		"pid =",
		"runs =",
		"last exit code =",
		"last terminating signal =",
	];
	const fields: string[] = [];
	for (const line of output.split("\n")) {
		if (!line.startsWith("\t") || line.startsWith("\t\t")) { continue; }
		const trimmed = line.trim();
		if (keys.some((k: string): boolean => trimmed.startsWith(k))) {
			fields.push(trimmed);
		}
	}
	return fields.length == 0 ? "no spawn state reported" : fields.join("; ");
}

test "a launchd value escapes XML and refuses control characters" {
	const ok = xml('a&b<c>"d"\te');
	assert ok.ok && ok.value == "a&amp;b&lt;c&gt;&quot;d&quot;\te";
	assert !xml("bell\u0007").ok;
}

test "the job runs the sentinel, never the verb, and carries the handshake socket" {
	const p = plist({
		label: "dev.haro.server.1.2",
		exe: "/x/Haro Server.app/Contents/MacOS/haro-server",
		dir: "/home",
		log: "/l/server.log",
		socket: "/tmp/d/ready",
		umask: 18,
	});
	assert p.ok;
	assert p.value.includes(
		`<array><string>/x/Haro Server.app/Contents/MacOS/haro-server</string>` +
			`<string>${SENTINEL}</string></array>`,
	);
	assert p.value.includes(
		`<key>${DETACH_ENV}</key><string>/tmp/d/ready</string>`,
	);
	assert p.value.includes("<key>RunAtLoad</key><false/>") &&
		p.value.includes("<key>AbandonProcessGroup</key><true/>");
	assert p.value.includes("<key>Umask</key><integer>18</integer>");
}

test "the job's plist is exactly this text" {
	const p = plist({
		label: "l.1",
		exe: "/x/haro-server",
		dir: "/home",
		log: "/l/s.log",
		socket: "/tmp/d/r",
		umask: 18,
	});
	const text = p.ok ? p.value : p.error;
	const wanted =
		`<?xml version="1.0" encoding="UTF-8"?>` +
		`<plist version="1.0"><dict>` +
		`<key>Label</key><string>l.1</string>` +
		`<key>ProgramArguments</key><array><string>/x/haro-server</string>` +
		`<string>--haro-launchd</string></array>` +
		`<key>EnvironmentVariables</key><dict>` +
		`<key>HARO_LAUNCHD_DETACH</key><string>/tmp/d/r</string></dict>` +
		`<key>WorkingDirectory</key><string>/home</string>` +
		`<key>StandardInPath</key><string>/dev/null</string>` +
		`<key>StandardOutPath</key><string>/dev/null</string>` +
		`<key>StandardErrorPath</key><string>/l/s.log</string>` +
		`<key>ProcessType</key><string>Interactive</string>` +
		`<key>RunAtLoad</key><false/><key>KeepAlive</key><false/>` +
		`<key>AbandonProcessGroup</key><true/>` +
		`<key>Umask</key><integer>18</integer></dict></plist>`;
	assert text == wanted, text;
}

test "only our finished jobs a minute old are stale" {
	const list =
		"PID\tStatus\tLabel\n-\t0\tdev.haro.server.10.1000\n" +
		"-\t0\tdev.haro.server.11.100000\n42\t0\tdev.haro.server.12.1000\n" +
		"-\t0\tcom.other.1000\n";
	const stale = staleLabels(list, 100000);
	assert stale.join(",") == "dev.haro.server.10.1000", stale.join(",");
}

test "job diagnostics report spawn state without the environment" {
	const state =
		"job = {\n\tstate = spawn scheduled\n\truns = 0\n\tpid = 42\n" +
		"\tenvironment = {\n\t\tSECRET = private\n\t}\n\tlast exit code = 1\n}";
	assert jobState(state) ==
		"state = spawn scheduled; runs = 0; pid = 42; last exit code = 1";
	assert jobState("job = {\n}") == "no spawn state reported";
}
