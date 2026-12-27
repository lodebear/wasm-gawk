#!/usr/bin/env bash
# Build GNU awk as a WASI Preview 2 component for the Lodebear sandbox.
# See WASI-BUILD.md for the toolchain, the settings and the runtime contract.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${WASI_SDK_PATH:?Set WASI_SDK_PATH to wasi-sdk 35}"
SYSROOT="${WASI_SYSROOT:-$ROOT/../wasi-libc/sysroot-wasip2}"
BUILD_DIR="${GAWK_BUILD_DIR:-$ROOT/build-wasip2}"
JOBS="${JOBS:-8}"
# libc functions that wasi/compat.c wraps at link time.
WRAP=(exit fstat)
# setjmp() and longjmp() use WebAssembly exceptions.
SJLJ="-mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=false"
# gawk converts a number to an integer and back to see if it fits. By default
# clang assumes that it always fits and removes the check.
CASTS="-fno-strict-float-cast-overflow"
# The linker reserves only 64 KiB, too little for nested regular expressions
# and sort functions. With 1 MiB the call stack of the runtime is the limit.
STACK="-Wl,-z,stack-size=1048576"

if [[ ! -d "$SYSROOT" ]]; then
  echo "Sysroot not found at $SYSROOT. Build lodebear/wasi-libc first." >&2
  exit 1
fi
mkdir -p "$BUILD_DIR/wasi"
BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"

export CC="$WASI_SDK_PATH/bin/clang --target=wasm32-wasip2 --sysroot=$SYSROOT -ffile-prefix-map=$ROOT=/src/gawk -ffile-prefix-map=$SYSROOT=/sysroot"
export AR="$WASI_SDK_PATH/bin/llvm-ar" RANLIB="$WASI_SDK_PATH/bin/llvm-ranlib"
export CFLAGS="${CFLAGS:--O2} $SJLJ $CASTS"
export CPPFLAGS="${CPPFLAGS:-} -I$ROOT/wasi/include -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_PROCESS_CLOCKS -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_MMAN"
export LDFLAGS="${LDFLAGS:-} -L$BUILD_DIR/wasi ${WRAP[*]/#/-Wl,--wrap=} $STACK"
export LIBS="-lwasicompat -lsetjmp -lwasi-emulated-signal -lwasi-emulated-process-clocks -lwasi-emulated-getpid -lwasi-emulated-mman"
export PKG_CONFIG_LIBDIR=/nonexistent PKG_CONFIG_PATH=
# Answers for the configure tests that a cross build cannot run.
export CONFIG_SITE="$ROOT/wasi/config.site"

# A configured directory keeps its compiler and sysroot. Do not mix two.
if [[ -f "$BUILD_DIR/Makefile" ]] && ! grep -Fqx "CC = $CC" "$BUILD_DIR/Makefile"; then
  echo "The compiler or the sysroot changed. Use a fresh GAWK_BUILD_DIR." >&2
  exit 1
fi

# Build the compat layer first: the configure link tests use it.
cd "$BUILD_DIR"
$CC $CFLAGS $CPPFLAGS -Wall -Wextra -c "$ROOT/wasi/compat.c" -o wasi/compat.o
rm -f wasi/libwasicompat.a
"$AR" rcs wasi/libwasicompat.a wasi/compat.o

if [[ ! -f Makefile ]]; then
  # The generated files are in git, and a checkout gives all files about the
  # same age. Restore the order that upstream's bootstrap.sh gives them, so
  # that make does not run automake, autoconf or bison.
  touch "$ROOT/aclocal.m4"
  touch "$ROOT/configure" "$ROOT/configh.in"
  touch "$ROOT/Makefile.in" "$ROOT/support/Makefile.in" "$ROOT/awkgram.c" "$ROOT/command.c"
  "$ROOT/configure" --host=wasm32-wasip2 --build="$("$ROOT/build-aux/config.guess")" \
    --disable-nls --disable-mpfr --disable-extensions --disable-pma --without-readline
fi

# The Makefile does not know libwasicompat.a: always link again. Skip the
# manual, the example programs, the translations and the tests.
rm -f gawk
make -j"$JOBS" SUBDIRS="support ."
echo "Built $BUILD_DIR/gawk"
