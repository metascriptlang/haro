import {
	BuildNode, addCopyFileToSource, addFileInput, addOutputFileArg, executable, fail, option, resolved, runArtifact, updateSourceFiles,
} from "std/build";
import { optimize } from "./release";
import { repoPath } from "./repo";

const lucideFont = option("lucideFont", "lucide.ttf of lucide-static 1.76.0, for iconFont");
const lobehubIcons = option("lobehubIcons", "the icons directory of @lobehub/icons-static-svg 1.104.0, for iconFont");

export function drawnIconFont(): BuildNode {
	if (lucideFont === null || lobehubIcons === null) {
		return fail("iconFont needs -DlucideFont=<lucide-static 1.76.0>/font/lucide.ttf and -DlobehubIcons=<@lobehub/icons-static-svg 1.104.0>/icons");
	}
	const font = repoPath(lucideFont);
	const icons = repoPath(lobehubIcons);
	const program = executable({ entry: repoPath("tools/iconFont.ms"), optimize });
	const made = runArtifact(program, [font.resolved(), icons.resolved()], { inputs: [font, icons], description: "assets/LucideIcons.ttf" });
	const written = updateSourceFiles();
	written.addCopyFileToSource(made.addOutputFileArg("LucideIcons.ttf"), repoPath("assets/LucideIcons.ttf"));
	return written;
}
