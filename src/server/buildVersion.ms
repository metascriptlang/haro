import { define } from "std/meta";

export const HARO_BUILD: string = @comptime {
	const given = define("haroBuild");
	return given == "" ? "dev" : given;
};

// The commit time of HARO_BUILD in Unix seconds, 0 when the build was not given one: a window replaces
// only a server built earlier.
export const HARO_BUILT_AT: int64 = @comptime {
	const given = define("haroBuiltAt");
	return given == "" ? 0 : parseInt(given) as int64;
};
