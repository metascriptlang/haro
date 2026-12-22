#ifndef HARO_SERVER_MAC_DETACH_H
#define HARO_SERVER_MAC_DETACH_H

#include <stdint.h>

#define HARO_EXEC_BAD_ARGS (-1)
#define HARO_EXEC_FAILED (-2)
#define HARO_FORK_FAILED (-3)
#define HARO_SETSID_FAILED (-4)

int haroExecDisclaimed(const uint8_t* args, int64_t len);
int haroDetachExec(const uint8_t* args, int64_t len);

#endif
