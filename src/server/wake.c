#include "wake.h"

#include <stdatomic.h>

static atomic_int wakeFd = -1;

#ifdef _WIN32
#include "loopbackPair.h"

int serverWakeOpen(void) {
	SOCKET reader, writer;
	if (!pairOnLoopback(&reader, &writer)) return -1;
	u_long nonBlocking = 1;
	BOOL now = TRUE;
	ioctlsocket(writer, FIONBIO, &nonBlocking);
	setsockopt(writer, IPPROTO_TCP, TCP_NODELAY, (const char*)&now, sizeof now);
	int old = atomic_exchange(&wakeFd, (int)writer);
	if (old >= 0) closesocket((SOCKET)old);
	return (int)reader;
}

void serverWakeClose(void) {
	int fd = atomic_exchange(&wakeFd, -1);
	if (fd >= 0) closesocket((SOCKET)fd);
}

void serverWake(void) {
	int fd = atomic_load(&wakeFd);
	if (fd < 0) return;
	char b = 1;
	(void)send((SOCKET)fd, &b, 1, 0);
}
#else
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

#ifdef MSG_NOSIGNAL
#define WAKE_SEND_FLAGS (MSG_NOSIGNAL | MSG_DONTWAIT)
#else
#define WAKE_SEND_FLAGS MSG_DONTWAIT
#endif

int serverWakeOpen(void) {
	int fds[2];
	if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) return -1;
#ifdef SO_NOSIGPIPE
	int on = 1;
	setsockopt(fds[1], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
	fcntl(fds[1], F_SETFL, fcntl(fds[1], F_GETFL) | O_NONBLOCK);
	int old = atomic_exchange(&wakeFd, fds[1]);
	if (old >= 0) close(old);
	return fds[0];
}

void serverWakeClose(void) {
	int fd = atomic_exchange(&wakeFd, -1);
	if (fd >= 0) close(fd);
}

void serverWake(void) {
	int fd = atomic_load(&wakeFd);
	if (fd < 0) return;
	char b = 1;
	(void)send(fd, &b, 1, WAKE_SEND_FLAGS);
}
#endif
