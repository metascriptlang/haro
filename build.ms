import { app } from "./tools/build/appBundle";
import { drawnIconFont } from "./tools/build/iconFont";

export { vt, vtWasm } from "./tools/build/ghostty";
export { bench, server, serverCheck, window } from "./tools/build/programs";
export { gate, serverInstallCheck } from "./tools/build/tests";
export { serverInstall } from "./tools/build/serverBundle";
export { app, preview } from "./tools/build/appBundle";
export const iconFont = drawnIconFont();
export default app;
