import { LazyPath, globFrom, path, pathFrom, resolved } from "std/build";

export const root = path("../..").resolved();

export function repoPath(sub: string): LazyPath {
	return pathFrom(root, sub);
}

export function repoGlob(pattern: string): LazyPath[] {
	return globFrom(root, pattern);
}
