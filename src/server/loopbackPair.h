#ifndef HARO_SERVER_LOOPBACK_PAIR_H
#define HARO_SERVER_LOOPBACK_PAIR_H

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <string.h>

static SOCKET ownSocket(void) {
	return WSASocketW(AF_INET, SOCK_STREAM, IPPROTO_TCP, NULL, 0,
		WSA_FLAG_OVERLAPPED | WSA_FLAG_NO_HANDLE_INHERIT);
}

static int listenOnLoopback(SOCKET at, struct sockaddr_in* where) {
	int size = sizeof *where;
	memset(where, 0, sizeof *where);
	where->sin_family = AF_INET;
	where->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	return bind(at, (struct sockaddr*)where, size) == 0
		&& listen(at, 1) == 0
		&& getsockname(at, (struct sockaddr*)where, &size) == 0;
}

// Windows has no socketpair: a connection to a loopback port nobody else was
// told of, kept only when the one accepted is the one made here.
static int pairOnLoopback(SOCKET* reader, SOCKET* writer) {
	WSADATA started;
	struct sockaddr_in at, from, own;
	int fromSize = sizeof from, ownSize = sizeof own;
	if (WSAStartup(MAKEWORD(2, 2), &started) != 0) return 0;
	SOCKET listener = ownSocket();
	*writer = ownSocket();
	*reader = INVALID_SOCKET;
	if (listener != INVALID_SOCKET && *writer != INVALID_SOCKET
		&& listenOnLoopback(listener, &at)
		&& connect(*writer, (struct sockaddr*)&at, sizeof at) == 0) {
		*reader = accept(listener, (struct sockaddr*)&from, &fromSize);
	}
	if (listener != INVALID_SOCKET) closesocket(listener);
	int ours = *reader != INVALID_SOCKET
		&& getsockname(*writer, (struct sockaddr*)&own, &ownSize) == 0
		&& own.sin_port == from.sin_port;
	if (ours) {
		SetHandleInformation((HANDLE)*reader, HANDLE_FLAG_INHERIT, 0);
		return 1;
	}
	if (*reader != INVALID_SOCKET) closesocket(*reader);
	if (*writer != INVALID_SOCKET) closesocket(*writer);
	return 0;
}

#endif
