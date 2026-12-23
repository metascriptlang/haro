// msc searches a library's own header folders before the system's, so a plain
// "io.h" opens libghostty-vt's (compiler card 2026-12-23, a library's nested
// header shadows a system header of the same name).
#include <io.h>
