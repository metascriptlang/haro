#include "macDetach.h"

#include <dlfcn.h>
#include <spawn.h>
#include <stdlib.h>
#include <unistd.h>

extern char** environ;

#define MAX_ARGS 64

typedef int (*Disclaim)(posix_spawnattr_t*, int);

static int argvOf(const uint8_t* args, int64_t len, char** argv) {
	if (len <= 0 || args[len - 1] != 0) return 0;
	int count = 0;
	int64_t at = 0;
	while (at < len) {
		if (count == MAX_ARGS) return 0;
		argv[count++] = (char*)(args + at);
		while (args[at] != 0) at++;
		at++;
	}
	argv[count] = NULL;
	return count;
}

static Disclaim disclaimer(void) {
	return (Disclaim)dlsym(RTLD_DEFAULT, "responsibility_spawnattrs_setdisclaim");
}

static void say(const char* line) {
	size_t n = 0;
	while (line[n] != 0) n++;
	ssize_t wrote = write(2, line, n);
	(void)wrote;
}

static int execWith(char** argv, Disclaim disclaim) {
	if (disclaim == NULL) {
		say("haro-server: responsibility disclaimer unavailable; using inherited responsibility\n");
	} else {
		posix_spawnattr_t attrs;
		if (posix_spawnattr_init(&attrs) == 0) {
			if (posix_spawnattr_setflags(&attrs, POSIX_SPAWN_SETEXEC) == 0 && disclaim(&attrs, 1) == 0) {
				posix_spawn(NULL, argv[0], NULL, &attrs, argv, environ);
			}
			posix_spawnattr_destroy(&attrs);
		}
		say("haro-server: responsibility disclaimer failed; using inherited responsibility\n");
	}
	execv(argv[0], argv);
	return HARO_EXEC_FAILED;
}

int haroExecDisclaimed(const uint8_t* args, int64_t len) {
	char* argv[MAX_ARGS + 1];
	if (argvOf(args, len, argv) == 0) return HARO_EXEC_BAD_ARGS;
	return execWith(argv, disclaimer());
}

int haroDetachExec(const uint8_t* args, int64_t len) {
	char* argv[MAX_ARGS + 1];
	if (argvOf(args, len, argv) == 0) return HARO_EXEC_BAD_ARGS;
	Disclaim disclaim = disclaimer();
	pid_t pid = fork();
	if (pid < 0) return HARO_FORK_FAILED;
	if (pid > 0) _exit(0);
	if (setsid() < 0) _exit(1);
	execWith(argv, disclaim);
	_exit(1);
}
