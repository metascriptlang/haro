import { realpath } from "std/fs";
import { homeDir } from "std/os";
import { cwd } from "std/process";
import { resourcePath } from "../../../ion/src/index";

function slashed(path: string): string {
	return path.replaceAll("\\", "/");
}

const BUNDLED = resourcePath() != "";
const RESOURCES = slashed(resourcePath());

export const ASSETS = BUNDLED
	? `${RESOURCES}/assets`
	: `${slashed(cwd())}/assets`;
export const API = BUNDLED ? `${RESOURCES}/haro/assets/haro` : `${ASSETS}/haro`;
export const METASCRIPT = BUNDLED
	? `${RESOURCES}/metascript`
	: `${slashed(homeDir())}/.metascript`;
export const NEON = BUNDLED
	? `${RESOURCES}/neon`
	: slashed(realpath(`${cwd()}/../neon`));
