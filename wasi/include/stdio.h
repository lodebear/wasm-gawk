/* stdio.h for WASI: declares popen() and pclose(), which wasi-libc leaves
 * out. wasi/compat.c implements them: a guest cannot start a command. */
#ifndef LODEBEAR_WASI_STDIO_H
#define LODEBEAR_WASI_STDIO_H

#include_next <stdio.h>

FILE *popen(const char *, const char *);
int pclose(FILE *);

#endif
