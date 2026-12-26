/* sys/wait.h for WASI: wasi-libc does not install it. A guest has no child
 * processes, so the functions in wasi/compat.c always fail with ECHILD. */
#ifndef LODEBEAR_WASI_SYS_WAIT_H
#define LODEBEAR_WASI_SYS_WAIT_H

#include <sys/types.h>

#define WNOHANG 1

#define WEXITSTATUS(s) (((s) >> 8) & 0xff)
#define WTERMSIG(s) ((s) & 0x7f)
#define WIFEXITED(s) (WTERMSIG(s) == 0)
#define WIFSIGNALED(s) (!WIFEXITED(s))

pid_t wait(int *);
pid_t waitpid(pid_t, int *, int);

#endif
