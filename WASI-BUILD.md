# WASI build

This branch builds GNU awk 5.4.2 as a WebAssembly component for WASI Preview 2
(`wasm32-wasip2`), for the Lodebear sandbox. It is upstream gawk plus a small
support layer in `wasi/` and three guarded changes in `io.c` and `builtin.c`.

## Toolchain

Set `WASI_SDK_PATH` to wasi-sdk 35. Check out `lodebear/wasi-libc` alongside
this repository and build its Preview 2 sysroot:

```sh
../wasi-libc/build-wasi-libc.sh
```

The sysroot defaults to `../wasi-libc/sysroot-wasip2`. Export an absolute
`WASI_SYSROOT` to use a different one.

Upstream keeps `configure`, the makefile templates and the parsers in git, so
the build needs neither the autotools nor bison.

## Build

```sh
WASI_SDK_PATH=/path/to/wasi-sdk ./build-gawk-wasi.sh
```

The result is `build-wasip2/gawk`. It serves as `awk` too: messages start with
the name that started it. Other settings:

| Variable | Default | Meaning |
| --- | --- | --- |
| `WASI_SYSROOT` | `../wasi-libc/sysroot-wasip2` | Preview 2 sysroot |
| `GAWK_BUILD_DIR` | `build-wasip2` | Out-of-tree build directory |
| `JOBS` | `8` | Parallel make jobs |
| `CFLAGS` | `-O2` | Compiler flags |

The configure step runs once per build directory. Delete the directory after
changing the toolchain, the compiler flags or the configure options.

## What is changed

- `builtin.c` and `io.c`: `system()`, pipes and co-processes stop with an error
  that names the command, because a guest cannot start a child process from C.
- `io.c`: `/dev/fd/N` for N above 2 is opened as a file. The host has the
  descriptors that the shell passes, for example for `<(command)`.
- `wasi/include/`: headers that include the wasi-libc header of the same name
  and declare the POSIX functions that it leaves out.
- `wasi/compat.c`: those functions, plus wrappers for libc functions that give
  gawk a wrong answer. The build script lists the wrapped functions in `WRAP`
  and gives them to the linker with `--wrap`. `fstat()` reports the standard
  streams as pipes: libc gives them no type, and gawk does not read a file of
  unknown type. `exit()` keeps the low 8 bits of the status, as POSIX says.
- `wasi/config.site`: answers for configure tests that a cross build cannot
  run, the choice of gawk's own `strftime()`, and no `/inet` special files. To
  measure a value, configure once with a `CC` script that replaces each linked
  program by a script that starts wasmtime, and pass the same triplet to
  `--build` and `--host`.
- `build-gawk-wasi.sh`: `-fno-strict-float-cast-overflow` keeps the checks for
  numbers that do not fit into an integer, and the C stack has 1 MiB.

## Runtime contract

The component imports only standard WASI 0.2 interfaces: `wasi:cli`,
`wasi:io`, `wasi:clocks` and `wasi:filesystem`. It needs:

- write access to the directories in which a program creates files;
- `/dev/null` and `/dev/fd/N` from the host for programs that name them. gawk
  handles `-`, `/dev/stdin`, `/dev/stdout` and `/dev/stderr` itself;
- a host that supports `wasi:cli/exit.exit-with-code` for `exit N` and for the
  status 2 of a fatal error.

Text is UTF-8 when the environment has no locale variables. `LC_ALL=C` or the
option `-b` selects single bytes. No other character sets exist.

Not available in this build:

- commands: `system("command")`, `"command" | getline`, `print | "command"` and
  `|&`. gawk stops with "cannot start a child process in this sandbox" and
  status 2. `system("")` still flushes the output. Use a pipe of the shell or
  `asort()` to sort, and `print > "/dev/stderr"` to print an error;
- in-place editing with `-i inplace`, which is a loadable extension. Write to a
  new file and rename it. The other extensions for `-l` and `@load` and the awk
  library files of the gawk distribution are not included either;
- the network: `/inet/tcp` and `/inet/udp`;
- arbitrary precision: `-M` prints a warning and calculates with doubles;
- names of time zones such as `Europe/Berlin`, because there is no zone
  database: the times stay in UTC. A POSIX rule works, for example
  `ENVIRON["TZ"] = "CET-1CEST,M3.5.0,M10.5.0/3"`;
- real process and user numbers: `"pid"`, `"ppid"`, `"uid"` and `"gid"` in
  `PROCINFO` are fixed values;
- thousands separators from `printf "%'d"`, and translated messages;
- program text on the command line that is not valid UTF-8, because WASI passes
  arguments as Unicode strings. Write `\xHH` or use `-f`;
- regular expressions with more than about 500 nested groups: the runtime
  limits the call depth and stops the program;
- restarting a running program in the debugger (`-D`).

A program can use 4 GiB of memory. An endless recursion ends at this limit with
the error "cannot allocate ... bytes of memory" and status 2.

`toupper()` and `IGNORECASE` use the case tables of the libc, which map `ß` to
`ẞ`. glibc leaves `ß` unchanged.

## Test

`wasi/test-gawk-wasi.sh` runs the component under the wasmtime CLI in a
temporary directory. It checks fields, joins, arrays, records, CSV, numbers,
UTF-8, dates, program files, files that a program writes, a 5 MB pipe, a closed
pipe, messages, exit statuses and the errors for commands.

```sh
WASMTIME=/path/to/wasmtime ./wasi/test-gawk-wasi.sh
```

The upstream test suite can check the component as well. Configure and build
gawk natively in another directory with the same options, replace its `gawk`
with a script that starts the component under wasmtime, and run `make check`.
Only tests that need a command, the network, inherited descriptors, a real
process number or a restart of the debugger fail, and `case-check` because of
`ß`.
