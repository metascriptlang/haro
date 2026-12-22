export function percentile(values: Vec<float64>, p: float64): float64 {
	if (values.length == 0) { return 0; }
	let sorted = values.slice();
	sorted.sort((a: float64, b: float64): number => a - b);
	const at = Math.min(
		sorted.length - 1,
		(p * sorted.length as float64) as int32,
	);
	return sorted[at];
}
