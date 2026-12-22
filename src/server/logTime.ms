function two(n: float64): string { return n < 10 ? `0${n}` : `${n}`; }

export function isoUtc(ms: float64): string {
	const seconds = Math.floor(ms / 1000);
	const days = Math.floor(seconds / 86400);
	const inDay = seconds - days * 86400;
	const z = days + 719468;
	const era = Math.floor(z / 146097);
	const doe = z - era * 146097;
	const yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365);
	const doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100));
	const mp = Math.floor((5 * doy + 2) / 153);
	const day = doy - Math.floor((153 * mp + 2) / 5) + 1;
	const month = mp < 10 ? mp + 3 : mp - 9;
	const year = yoe + era * 400 + (month <= 2 ? 1 : 0);
	return `${year}-${two(month)}-${two(day)}T${two(Math.floor(inDay / 3600))}:${two(Math.floor(inDay / 60) % 60)}:${two(inDay % 60)}Z`;
}

export function stamped(line: string): string { return `${isoUtc(Date.now())} ${line}`; }

test "a log time is the UTC calendar time of its milliseconds" {
	assert isoUtc(0) == "1970-01-01T00:00:00Z", isoUtc(0);
	assert isoUtc(951782400000) == "2000-02-29T00:00:00Z", isoUtc(951782400000);
	assert isoUtc(1797207053999) == "2026-12-14T00:10:53Z", isoUtc(1797207053999);
	assert isoUtc(4107542399000) == "2100-02-28T23:59:59Z", isoUtc(4107542399000);
}
