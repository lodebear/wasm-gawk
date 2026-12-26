/* signal.h for WASI: declares kill(), which wasi-libc leaves out because a
 * guest cannot signal another process. wasi/compat.c implements it. */
#ifndef LODEBEAR_WASI_SIGNAL_H
#define LODEBEAR_WASI_SIGNAL_H

#include_next <signal.h>
#include <sys/types.h>

int kill(pid_t, int);

#endif
