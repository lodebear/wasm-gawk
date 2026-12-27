/*
 * POSIX functions that GNU awk needs and wasi-libc does not provide.
 *
 * A Lodebear WASI guest is one process without users, signals from other
 * processes or child processes. Each function here reports that plainly. gawk
 * stops with its own message before it needs a child process, so fork() and
 * its relatives only have to exist for the linker.
 */

#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

/* Identity, shown in PROCINFO. WASI has no users: report one fixed
 * unprivileged identity. */

#define COMPAT_UID 1000
#define COMPAT_GID 1000

uid_t getuid(void) { return COMPAT_UID; }
uid_t geteuid(void) { return COMPAT_UID; }
gid_t getgid(void) { return COMPAT_GID; }
gid_t getegid(void) { return COMPAT_GID; }

pid_t getppid(void) { return 1; }
pid_t getpgrp(void) { return getpid(); }

/* Child processes. A guest cannot start another program from C. */

pid_t fork(void) {
	errno = ENOSYS;
	return -1;
}

int execl(const char *path, const char *arg, ...) {
	(void)path;
	(void)arg;
	errno = ENOSYS;
	return -1;
}

int execvp(const char *file, char *const argv[]) {
	(void)file;
	(void)argv;
	errno = ENOSYS;
	return -1;
}

pid_t wait(int *status) { return waitpid(-1, status, 0); }

pid_t waitpid(pid_t pid, int *status, int options) {
	(void)pid;
	(void)status;
	(void)options;
	errno = ECHILD;
	return -1;
}

FILE *popen(const char *command, const char *mode) {
	(void)command;
	(void)mode;
	errno = ENOSYS;
	return NULL;
}

int pclose(FILE *stream) {
	(void)stream;
	errno = ECHILD;
	return -1;
}

/* A guest can only signal itself. gawk does that with SIGPIPE when the reader
 * of its output is gone. The default action of the emulated signals prints a
 * message and aborts, so end with the status that a shell reports instead. */
int kill(pid_t pid, int sig) {
	if (pid == getpid())
		_exit(128 + sig);
	errno = ESRCH;
	return -1;
}

/* Corrections for libc functions. The build script passes --wrap=exit and
 * --wrap=fstat to the linker: calls to exit() go to __wrap_exit(), and
 * __real_exit() is the function in libc. */

/* POSIX gives the low 8 bits of the status to the parent, so "exit -1" means
 * 255. libc reports every value outside 0 to 255 as 1. */
_Noreturn void __real_exit(int status);

_Noreturn void __wrap_exit(int status) {
	__real_exit(status & 0377);
}

/* WASI does not tell the type of a standard stream, and gawk refuses to read
 * a file of unknown type. Report the stream as a pipe, because it can be read
 * or written but not positioned. */
int __real_fstat(int fd, struct stat *st);

int __wrap_fstat(int fd, struct stat *st) {
	int result = __real_fstat(fd, st);

	if (result == 0 && (st->st_mode & S_IFMT) == 0)
		st->st_mode |= S_IFIFO;
	return result;
}
