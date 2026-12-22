const PCG_MULTIPLIER: uint64 = 6364136223846793005;
const PCG_STATE: uint64 = 9600629759793949339;
const PCG_INCREMENT: uint64 = 13005396917011789751;

export interface Random {
	state: uint64;
}

export function seeded(this typeof Random): Random {
	return { state: PCG_STATE };
}

function next(this r: Random): uint32 {
	const old = r.state;
	r.state = old * PCG_MULTIPLIER + PCG_INCREMENT;
	const shifted = (((old >> 18) ^ old) >> 27) as uint32;
	const rot = (old >> 59) as uint32;
	return (shifted >> rot) | (shifted << ((0 - rot) & 31));
}

export function unit(this r: Random): float64 {
	return (r.next() as float64) / 4294967296;
}

test "the generator gives the reference PCG sequence from its fixed seed" {
	const r = Random.seeded();
	assert r.next() == 355248013;
	assert r.next() == 3457946844;
	assert r.next() == 2661944520;
}
