import { define } from "std/meta";

export const HARO_BUILD: string = @comptime {
	const given = define("haroBuild");
	return given == "" ? "dev" : given;
};
