#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include "byteQueue.h"
#include "nativePty.h"
#include "wakeHook.h"

#define PTY_MAX 512
#define PTY_GENERATIONS (1 << 20)
_Static_assert((long long)PTY_GENERATIONS * PTY_MAX - 1 <= INT_MAX, "a pty handle must fit an int");

typedef struct {
	int used;
	HPCON console;
	HANDLE input;
	HANDLE output;
	HANDLE process;
	HANDLE job;
	HANDLE reader;
	HANDLE waiter;
	HANDLE writer;
	HANDLE ready;
	CRITICAL_SECTION lock;
	CONDITION_VARIABLE space;
	CONDITION_VARIABLE pending;
	ByteQueue in;
	ByteQueue out;
	int64_t sending;
	int writeFailed;
	int stopping;
	int closed;
	int outOfMemory;
	int exited;
	int exitCode;
	int consoleClosed;
} Pty;

static Pty ptys[PTY_MAX];
static unsigned generations[PTY_MAX];
static SRWLOCK table = SRWLOCK_INIT;

typedef HRESULT (WINAPI *CreateFn)(COORD, HANDLE, HANDLE, DWORD, HPCON*);
typedef HRESULT (WINAPI *ResizeFn)(HPCON, COORD);
typedef void (WINAPI *CloseFn)(HPCON);

static struct { CreateFn create; ResizeFn resize; CloseFn close; } api;

static INIT_ONCE apiOnce = INIT_ONCE_STATIC_INIT;

static BOOL CALLBACK loadApiOnce(PINIT_ONCE once, PVOID param, PVOID* context) {
	HMODULE dll = LoadLibraryExW(L"conpty.dll", NULL, LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
	CreateFn create = dll ? (CreateFn)(void*)GetProcAddress(dll, "CreatePseudoConsole") : NULL;
	ResizeFn resize = dll ? (ResizeFn)(void*)GetProcAddress(dll, "ResizePseudoConsole") : NULL;
	CloseFn close = dll ? (CloseFn)(void*)GetProcAddress(dll, "ClosePseudoConsole") : NULL;
	if (create && resize && close) {
		api.resize = resize;
		api.close = close;
		api.create = create;
		return TRUE;
	}
	api.resize = ResizePseudoConsole;
	api.close = ClosePseudoConsole;
	api.create = CreatePseudoConsole;
	return TRUE;
}

static void loadApi(void) {
	InitOnceExecuteOnce(&apiOnce, loadApiOnce, NULL, NULL);
}

void ptySetWake(void (*wake)(void)) {
	wakeInstall(wake);
}

static int append(Pty* p, const uint8_t* bytes, int64_t n) {
	EnterCriticalSection(&p->lock);
	while (!p->stopping && p->in.len - p->in.head + n > READ_LIMIT) {
		SleepConditionVariableCS(&p->space, &p->lock, INFINITE);
	}
	if (p->stopping) {
		LeaveCriticalSection(&p->lock);
		return 1;
	}
	if (!queuePush(&p->in, bytes, n, 65536)) {
		p->outOfMemory = 1;
		SetEvent(p->ready);
		LeaveCriticalSection(&p->lock);
		wake();
		return 0;
	}
	SetEvent(p->ready);
	LeaveCriticalSection(&p->lock);
	wake();
	return 1;
}

static DWORD WINAPI readLoop(LPVOID arg) {
	Pty* p = arg;
	uint8_t chunk[16384];
	DWORD got = 0;
	while (ReadFile(p->output, chunk, sizeof chunk, &got, NULL) && got > 0) {
		if (!append(p, chunk, got)) break;
	}
	EnterCriticalSection(&p->lock);
	p->closed = 1;
	SetEvent(p->ready);
	LeaveCriticalSection(&p->lock);
	wake();
	return 0;
}

static DWORD WINAPI writeLoop(LPVOID arg) {
	Pty* p = arg;
	ByteQueue batch = {0};
	EnterCriticalSection(&p->lock);
	for (;;) {
		while (!p->stopping && p->out.len == 0) {
			SleepConditionVariableCS(&p->pending, &p->lock, INFINITE);
		}
		if (p->stopping) break;
		ByteQueue full = p->out;
		p->out = batch;
		p->out.len = 0;
		batch = full;
		p->sending = batch.len;
		LeaveCriticalSection(&p->lock);
		int64_t n = batch.len;
		int ok = 1;
		for (int64_t done = 0; ok && done < n;) {
			DWORD wrote = 0;
			DWORD want = n - done > (1 << 30) ? (1 << 30) : (DWORD)(n - done);
			ok = WriteFile(p->input, batch.data + done, want, &wrote, NULL);
			done += wrote;
		}
		if (batch.cap > BATCH_KEEP) {
			free(batch.data);
			batch = (ByteQueue){0};
		}
		EnterCriticalSection(&p->lock);
		p->sending = 0;
		if (!ok) p->writeFailed = 1;
	}
	LeaveCriticalSection(&p->lock);
	free(batch.data);
	return 0;
}

static void closeConsole(Pty* p) {
	EnterCriticalSection(&p->lock);
	int already = p->consoleClosed;
	p->consoleClosed = 1;
	LeaveCriticalSection(&p->lock);
	if (!already) api.close(p->console);
}

static DWORD WINAPI waitLoop(LPVOID arg) {
	Pty* p = arg;
	DWORD code = 0;
	int known = WaitForSingleObject(p->process, INFINITE) == WAIT_OBJECT_0
		&& GetExitCodeProcess(p->process, &code);
	EnterCriticalSection(&p->lock);
	p->exitCode = known ? (int)code : -1;
	p->exited = 1;
	LeaveCriticalSection(&p->lock);
	closeConsole(p);
	return 0;
}

static Pty* slot(int id) {
	if (id < 0) return NULL;
	int index = id % PTY_MAX;
	AcquireSRWLockExclusive(&table);
	int live = ptys[index].used && generations[index] == (unsigned)(id / PTY_MAX);
	ReleaseSRWLockExclusive(&table);
	return live ? &ptys[index] : NULL;
}

static int claimSlot(void) {
	int index = -1;
	AcquireSRWLockExclusive(&table);
	for (int i = 0; index < 0 && i < PTY_MAX; i++) {
		if (!ptys[i].used) {
			ptys[i].used = 1;
			index = i;
		}
	}
	ReleaseSRWLockExclusive(&table);
	return index;
}

static int handleOf(int index) {
	AcquireSRWLockExclusive(&table);
	int handle = (int)generations[index] * PTY_MAX + index;
	ReleaseSRWLockExclusive(&table);
	return handle;
}

static void releaseSlot(int index) {
	AcquireSRWLockExclusive(&table);
	memset(&ptys[index], 0, sizeof ptys[index]);
	generations[index] = (generations[index] + 1) % PTY_GENERATIONS;
	ReleaseSRWLockExclusive(&table);
}

static wchar_t* widened(const char* text) {
	int len = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
	wchar_t* wide = len > 0 ? malloc(sizeof(wchar_t) * (size_t)len) : NULL;
	if (wide && !MultiByteToWideChar(CP_UTF8, 0, text, -1, wide, len)) {
		free(wide);
		return NULL;
	}
	return wide;
}

static wchar_t* expanded(wchar_t* text) {
	if (!text) return NULL;
	DWORD len = ExpandEnvironmentStringsW(text, NULL, 0);
	wchar_t* out = len > 0 ? malloc(sizeof(wchar_t) * len) : NULL;
	if (out && ExpandEnvironmentStringsW(text, out, len) != len) {
		free(out);
		out = NULL;
	}
	free(text);
	return out;
}

static wchar_t* widenedBlock(const uint8_t* block, int64_t len) {
	int wideLen = len > 0 ? MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char*)block, (int)len, NULL, 0) : 0;
	if (len > 0 && wideLen <= 0) return NULL;
	wchar_t* wide = malloc(sizeof(wchar_t) * (size_t)(wideLen + 2));
	if (!wide) return NULL;
	if (wideLen > 0 && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char*)block, (int)len, wide, wideLen)) {
		free(wide);
		return NULL;
	}
	wide[wideLen] = L'\0';
	wide[wideLen + 1] = L'\0';
	return wide;
}

static uint8_t** inheritedEntries = NULL;

uint8_t** ptyEnviron(void) {
	if (inheritedEntries) {
		free(inheritedEntries[0]);
		free(inheritedEntries);
		inheritedEntries = NULL;
	}
	wchar_t* strings = GetEnvironmentStringsW();
	if (!strings) return NULL;
	size_t count = 0;
	for (const wchar_t* e = strings; *e; e += wcslen(e) + 1) count++;
	size_t bytes = 0;
	for (const wchar_t* e = strings; *e; e += wcslen(e) + 1) {
		int n = WideCharToMultiByte(CP_UTF8, 0, e, -1, NULL, 0, NULL, NULL);
		if (n <= 0) {
			FreeEnvironmentStringsW(strings);
			return NULL;
		}
		bytes += (size_t)n;
	}
	uint8_t** entries = malloc(sizeof(uint8_t*) * (count + 1));
	uint8_t* text = malloc(bytes + 1);
	if (!entries || !text) {
		free(entries);
		free(text);
		FreeEnvironmentStringsW(strings);
		return NULL;
	}
	size_t used = 0;
	size_t index = 0;
	for (const wchar_t* e = strings; *e; e += wcslen(e) + 1) {
		int n = WideCharToMultiByte(CP_UTF8, 0, e, -1, (char*)text + used, (int)(bytes - used), NULL, NULL);
		entries[index++] = text + used;
		used += (size_t)n;
	}
	entries[index] = NULL;
	FreeEnvironmentStringsW(strings);
	inheritedEntries = entries;
	return entries;
}

static void teardown(Pty* p);

// Everything the program starts goes with it: the job ends its processes when
// its last handle closes, this process dying included. Breakaway lets a server
// or holder started from inside a pane outlive the pane.
static HANDLE paneJob(void) {
	HANDLE job = CreateJobObjectW(NULL, NULL);
	JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits;
	memset(&limits, 0, sizeof limits);
	limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
	if (job && !SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof limits)) {
		CloseHandle(job);
		return NULL;
	}
	return job;
}

static int openIn(
	Pty* p, const char* commandLine, const char* cwd, const uint8_t* envBlock, int64_t envLen,
	int cols, int rows, int widthPx, int heightPx
) {
	if (commandLine[strspn(commandLine, " \t\n")] == '\0') return PTY_OPEN_BLANK_COMMAND;
	if (envLen > 0 && envBlock[envLen - 1] != '\0') return PTY_OPEN_BAD_ENV;
	wchar_t* wideEnv = widenedBlock(envBlock, envLen);
	if (!wideEnv) return PTY_OPEN_BAD_ENV;
	HANDLE inRead = NULL, inWrite = NULL, outRead = NULL, outWrite = NULL;
	if (!CreatePipe(&inRead, &inWrite, NULL, 0)) {
		free(wideEnv);
		return PTY_OPEN_RESOURCES;
	}
	if (!CreatePipe(&outRead, &outWrite, NULL, 0)) {
		CloseHandle(inRead);
		CloseHandle(inWrite);
		free(wideEnv);
		return PTY_OPEN_RESOURCES;
	}

	COORD size = { (SHORT)cols, (SHORT)rows };
	HPCON console = NULL;
	loadApi();
	if (FAILED(api.create(size, inRead, outWrite, 0, &console))) {
		CloseHandle(inRead);
		CloseHandle(inWrite);
		CloseHandle(outRead);
		CloseHandle(outWrite);
		free(wideEnv);
		return PTY_OPEN_RESOURCES;
	}
	CloseHandle(inRead);
	CloseHandle(outWrite);

	SIZE_T attrSize = 0;
	InitializeProcThreadAttributeList(NULL, 1, 0, &attrSize);
	LPPROC_THREAD_ATTRIBUTE_LIST attrs = malloc(attrSize);
	STARTUPINFOEXW si;
	memset(&si, 0, sizeof si);
	si.StartupInfo.cb = sizeof si;
	si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
	si.StartupInfo.hStdInput = INVALID_HANDLE_VALUE;
	si.StartupInfo.hStdOutput = INVALID_HANDLE_VALUE;
	si.StartupInfo.hStdError = INVALID_HANDLE_VALUE;
	si.lpAttributeList = attrs;
	wchar_t* wide = expanded(widened(commandLine));
	wchar_t* wideCwd = cwd[0] != '\0' ? widened(cwd) : NULL;
	PROCESS_INFORMATION pi;
	memset(&pi, 0, sizeof pi);
	HANDLE job = paneJob();
	int ok = job && attrs && wide && (cwd[0] == '\0' || wideCwd)
		&& InitializeProcThreadAttributeList(attrs, 1, 0, &attrSize)
		&& UpdateProcThreadAttribute(
			attrs, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, console, sizeof console, NULL, NULL)
		&& CreateProcessW(
			NULL, wide, NULL, NULL, FALSE,
			EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT | CREATE_SUSPENDED,
			wideEnv, wideCwd,
			&si.StartupInfo, &pi);
	if (attrs) {
		DeleteProcThreadAttributeList(attrs);
		free(attrs);
	}
	free(wide);
	free(wideCwd);
	free(wideEnv);
	if (ok && !AssignProcessToJobObject(job, pi.hProcess)) {
		TerminateProcess(pi.hProcess, 1);
		CloseHandle(pi.hThread);
		CloseHandle(pi.hProcess);
		ok = 0;
	}
	if (!ok) {
		if (job) CloseHandle(job);
		api.close(console);
		CloseHandle(inWrite);
		CloseHandle(outRead);
		return PTY_OPEN_EXEC_FAILED;
	}
	ResumeThread(pi.hThread);
	CloseHandle(pi.hThread);

	p->console = console;
	p->input = inWrite;
	p->output = outRead;
	p->process = pi.hProcess;
	p->job = job;
	p->exitCode = -1;
	InitializeCriticalSection(&p->lock);
	InitializeConditionVariable(&p->space);
	InitializeConditionVariable(&p->pending);
	p->ready = CreateEventW(NULL, TRUE, FALSE, NULL);
	if (p->ready) p->reader = CreateThread(NULL, 0, readLoop, p, 0, NULL);
	if (p->reader) p->waiter = CreateThread(NULL, 0, waitLoop, p, 0, NULL);
	if (p->waiter) p->writer = CreateThread(NULL, 0, writeLoop, p, 0, NULL);
	if (!p->writer) {
		teardown(p);
		return PTY_OPEN_THREAD_FAILED;
	}
	return 0;
}

int ptyOpen(
	const char* commandLine, const char* cwd, const uint8_t* envBlock, int64_t envLen,
	int cols, int rows, int widthPx, int heightPx
) {
	int index = claimSlot();
	if (index < 0) return PTY_OPEN_TABLE_FULL;
	int failure = openIn(&ptys[index], commandLine, cwd, envBlock, envLen, cols, rows, widthPx, heightPx);
	if (failure != 0) {
		releaseSlot(index);
		return failure;
	}
	return handleOf(index);
}

int64_t ptyRead(int id, uint8_t* buf, int64_t cap) {
	Pty* p = slot(id);
	if (!p) return -1;
	EnterCriticalSection(&p->lock);
	if (p->outOfMemory) {
		LeaveCriticalSection(&p->lock);
		return -2;
	}
	int64_t n = queueTake(&p->in, buf, cap);
	if (n > 0) WakeConditionVariable(&p->space);
	int ended = p->closed && p->in.len == 0;
	if (p->in.len == 0 && !p->closed) ResetEvent(p->ready);
	LeaveCriticalSection(&p->lock);
	if (n == 0 && ended) return -1;
	return n;
}

int ptyWait(int id, int timeoutMs) {
	Pty* p = slot(id);
	if (!p) return -1;
	DWORD r = WaitForSingleObject(p->ready, (DWORD)timeoutMs);
	if (r == WAIT_OBJECT_0) return 1;
	if (r == WAIT_TIMEOUT) return 0;
	return -2;
}

int64_t ptyWrite(int id, const uint8_t* data, int64_t len) {
	Pty* p = slot(id);
	if (!p) return -1;
	EnterCriticalSection(&p->lock);
	if (p->writeFailed) {
		LeaveCriticalSection(&p->lock);
		return -1;
	}
	if (p->sending + p->out.len - p->out.head + len > WRITE_LIMIT) {
		LeaveCriticalSection(&p->lock);
		return -3;
	}
	if (!queuePush(&p->out, data, len, 4096)) {
		LeaveCriticalSection(&p->lock);
		return -2;
	}
	WakeConditionVariable(&p->pending);
	LeaveCriticalSection(&p->lock);
	return len;
}

int ptyResize(int id, int cols, int rows, int widthPx, int heightPx) {
	Pty* p = slot(id);
	if (!p) return -1;
	COORD size = { (SHORT)cols, (SHORT)rows };
	EnterCriticalSection(&p->lock);
	int resized = !p->consoleClosed && SUCCEEDED(api.resize(p->console, size));
	LeaveCriticalSection(&p->lock);
	return resized ? 0 : -1;
}

int ptyExited(int id) {
	Pty* p = slot(id);
	if (!p) return 0;
	EnterCriticalSection(&p->lock);
	int exited = p->exited;
	LeaveCriticalSection(&p->lock);
	return exited;
}

int ptyExitCode(int id) {
	Pty* p = slot(id);
	if (!p) return -1;
	EnterCriticalSection(&p->lock);
	int code = p->exitCode;
	LeaveCriticalSection(&p->lock);
	return code;
}

int ptyChildPid(int id) {
	Pty* p = slot(id);
	return p ? (int)GetProcessId(p->process) : -1;
}

void ptyTerminate(int id) {
	Pty* p = slot(id);
	if (p) TerminateJobObject(p->job, 1);
}

int64_t ptyJobPids(int id, uint32_t* pids, int64_t room) {
	Pty* p = slot(id);
	if (!p) return -1;
	struct {
		JOBOBJECT_BASIC_PROCESS_ID_LIST list;
		ULONG_PTR more[255];
	} held;
	memset(&held, 0, sizeof held);
	QueryInformationJobObject(p->job, JobObjectBasicProcessIdList, &held, sizeof held, NULL);
	int64_t count = held.list.NumberOfProcessIdsInList;
	if (count > room) count = room;
	for (int64_t i = 0; i < count; i++) pids[i] = (uint32_t)held.list.ProcessIdList[i];
	return count;
}

int64_t ptyTreeNames(int id, uint8_t* buf, int64_t cap) {
	Pty* p = slot(id);
	if (!p) return PTY_TREE_FAILED;
	DWORD rootPid = GetProcessId(p->process);
	HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
	if (snapshot == INVALID_HANDLE_VALUE) return PTY_TREE_FAILED;
	size_t count = 0, room = 256;
	PROCESSENTRY32W* all = malloc(sizeof(PROCESSENTRY32W) * room);
	PROCESSENTRY32W entry;
	entry.dwSize = sizeof entry;
	int more = all && Process32FirstW(snapshot, &entry);
	while (more) {
		if (count == room) {
			PROCESSENTRY32W* grown = realloc(all, sizeof(PROCESSENTRY32W) * room * 2);
			if (!grown) break;
			all = grown;
			room *= 2;
		}
		all[count++] = entry;
		more = Process32NextW(snapshot, &entry);
	}
	CloseHandle(snapshot);
	if (!all || GetLastError() != ERROR_NO_MORE_FILES) {
		free(all);
		return PTY_TREE_FAILED;
	}
	size_t* order = malloc(sizeof(size_t) * (count + 1));
	char* taken = calloc(count + 1, 1);
	if (!order || !taken) {
		free(all);
		free(order);
		free(taken);
		return PTY_TREE_FAILED;
	}
	size_t queued = 0;
	for (size_t i = 0; i < count && queued == 0; i++) {
		if (all[i].th32ProcessID == rootPid) {
			order[queued++] = i;
			taken[i] = 1;
		}
	}
	int64_t used = 0;
	for (size_t head = 0; head < queued; head++) {
		for (size_t i = 0; i < count; i++) {
			if (!taken[i] && all[i].th32ParentProcessID == all[order[head]].th32ProcessID) {
				taken[i] = 1;
				order[queued++] = i;
			}
		}
		int n = used < cap
			? WideCharToMultiByte(CP_UTF8, 0, all[order[head]].szExeFile, -1, (char*)buf + used, (int)(cap - used), NULL, NULL)
			: 0;
		if (n <= 0) {
			used = PTY_TREE_TRUNCATED;
			break;
		}
		used += n;
		buf[used - 1] = '\n';
	}
	free(all);
	free(order);
	free(taken);
	return used;
}

static void teardown(Pty* p) {
	EnterCriticalSection(&p->lock);
	p->stopping = 1;
	WakeAllConditionVariable(&p->space);
	WakeAllConditionVariable(&p->pending);
	LeaveCriticalSection(&p->lock);
	TerminateJobObject(p->job, 1);
	TerminateProcess(p->process, 1);
	if (p->waiter) {
		WaitForSingleObject(p->waiter, INFINITE);
	} else {
		closeConsole(p);
	}
	if (p->writer) WaitForSingleObject(p->writer, INFINITE);
	CloseHandle(p->input);
	if (p->reader) WaitForSingleObject(p->reader, INFINITE);
	CloseHandle(p->output);
	if (p->reader) CloseHandle(p->reader);
	if (p->waiter) CloseHandle(p->waiter);
	if (p->writer) CloseHandle(p->writer);
	CloseHandle(p->process);
	CloseHandle(p->job);
	if (p->ready) CloseHandle(p->ready);
	DeleteCriticalSection(&p->lock);
	free(p->in.data);
	free(p->out.data);
}

void ptyClose(int id) {
	Pty* p = slot(id);
	if (!p) return;
	teardown(p);
	releaseSlot((int)(p - ptys));
}
