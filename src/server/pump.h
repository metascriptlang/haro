#ifndef HARO_SERVER_PUMP_H
#define HARO_SERVER_PUMP_H

int haroPumpToSocket(int from);
#ifdef _WIN32
#include <stdint.h>
int haroWriteSome(int to, uint8_t* bytes, int count);
#endif

#endif
