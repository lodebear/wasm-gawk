#!/usr/bin/env bash
# Smoke test for the WASI gawk component under the wasmtime CLI.
#
# Runs typical command lines on files in a temporary directory and compares
# the output, the messages, the exit status and the files.
#
# Environment:
#   GAWK_WASM  component to test (default: build-wasip2/gawk)
#   WASMTIME   wasmtime CLI (default: wasmtime on PATH)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GAWK_WASM="$(realpath "${GAWK_WASM:-$ROOT/build-wasip2/gawk}")"
WASMTIME="${WASMTIME:-wasmtime}"

command -v "$WASMTIME" >/dev/null || { echo "Missing $WASMTIME"; exit 1; }
[[ -f "$GAWK_WASM" ]] || { echo "Missing $GAWK_WASM; run ./build-gawk-wasi.sh"; exit 1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir "$T/work"
cd "$T/work"

failures=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; failures=$((failures + 1)); }

# The time limit turns a hang into a failed check.
gawk_wasm() { timeout 60 "$WASMTIME" run --dir . "$GAWK_WASM" "$@"; }

# same NAME ACTUAL EXPECTED
same() {
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi
}

# check NAME STATUS OUTPUT ARGUMENT... : run gawk and compare status and
# stdout. The error output stays in $T/err.
check() {
  local name="$1" want="status $2: $3" status=0 out
  shift 3
  out="$(gawk_wasm "$@" 2>"$T/err")" || status=$?
  same "$name" "status $status: $out" "$want"
}

# message NAME TEXT : compare the error output of the last check.
message() { same "$1" "$(cat "$T/err")" "$2"; }

printf 'one 1 red\ntwo 2 blue\nthree 3 red\n' >list.txt
printf 'red warm\nblue cold\n' >colors.txt
printf 'id,name\n1,"Smith, John"\n' >people.csv
printf 'name: A\nage: 3\n\n\nname: B\nage: 5\n' >records.txt
printf 'a1-+b22+c' >signs.txt
printf 'Grüße 日本語 😀\n' >utf8.txt

# Fields, patterns, variables and arrays.
check "print a field" 0 $'1\n2\n3' '{print $2}' list.txt
check "separators" 0 $'one;1\ntwo;2\nthree;3' -F'[ ]' -v OFS=';' '{print $1, $2}' list.txt
check "sum per key" 0 $'blue 2\nred 4' \
  '{s[$3]+=$2} END{PROCINFO["sorted_in"]="@ind_str_asc"; for (k in s) print k, s[k]}' list.txt
check "join of two files" 0 $'one warm\ntwo cold\nthree warm' \
  'NR==FNR{c[$1]=$2; next} {print $1, c[$3]}' colors.txt list.txt
check "file names and line numbers" 0 $'list.txt 1 1\ncolors.txt 1 4' 'FNR==1{print FILENAME, FNR, NR}' list.txt colors.txt
check "sort an array" 0 "3 one two" '{a[NR]=$1} END{n=asort(a); print n, a[1], a[3]}' list.txt
check "string functions" 0 "b-a 3 2024 5 ABC" \
  'BEGIN{print gensub(/(a)(b)/, "\\2-\\1", 1, "ab"), split("a:b:c", p, ":"), substr("in 2024", 4), index("abcde", "e"), toupper("abc")}'
check "match with groups" 0 "8080 6" 'BEGIN{match("port=8080", /=([0-9]+)/, m); print m[1], m[1, "start"]}'
check "uninitialized variables" 0 "[] 0 0" 'BEGIN{print "[" x "]", x + 0, length(x)}'
check "arguments" 0 $'2 list.txt\n4 one' 'BEGIN{print ARGC, ARGV[1]; ARGV[ARGC++]="n=4"} END{print ARGC + n - 3, first} NR==1{first=$1}' list.txt

# Records.
check "CSV" 0 "Smith, John" --csv 'NR==2{print $2}' people.csv
check "paragraphs" 0 $'name: A|age: 3\nname: B|age: 5' 'BEGIN{RS=""; FS="\n"; OFS="|"} {$1=$1; print}' records.txt
check "record separator as a pattern" 0 "a1b22c" 'BEGIN{RS="[-+]+"; ORS=""} {print}' signs.txt
check "fields by content" 0 '"x, y"' 'BEGIN{FPAT="([^,]+)|(\"[^\"]+\")"; $0="1,\"x, y\",z"; print $2}'
check "fields by width" 0 "2024 01 05" 'BEGIN{FIELDWIDTHS="4 2 2"; $0="20240105"; print $1, $2, $3}'

# Numbers, text and dates.
check "large integers" 0 $'9007199254740992 4294967296\n-9007199254740992' 'BEGIN{print 2^53, 2^32; printf "%d\n", -2^53}'
check "integer formats out of range" 0 "ffffffffff 1e+20" 'BEGIN{printf "%x %x\n", 2^40 - 1, 10^20}'
check "UTF-8 characters" 0 "11 日本語 GRÜ € ü" \
  '{print length($0), $2, toupper(substr($1, 1, 3)), sprintf("%c", 8364), substr("Grüße", 3, 1)}' utf8.txt
check "dates" 0 "2024-07-03  9:46 am 3 1720000000" \
  'BEGIN{print strftime("%Y-%m-%d %k:%M %P %-d", 1720000000), mktime("2024 07 03 09 46 40")}'

# Program files and files that the program reads and writes.
printf 'function twice(x) { return 2 * x }\n' >lib.awk
printf '@include "lib.awk"\n{ print twice($2) }\n' >prog.awk
check "program file" 0 $'2\n4\n6' -f prog.awk list.txt
check "write and append" 0 "" '{print $1 > "out.txt"; print $2 >> "out2.txt"; close("out2.txt")}' list.txt
same "written files" "$(cat out.txt out2.txt)" $'one\ntwo\nthree\n1\n2\n3'
check "getline from a file" 0 "3 -1" \
  'BEGIN{while ((getline line < "list.txt") > 0) n++; print n, (getline line < "missing.txt")}'

# Standard streams, with a 5 MB stream that must arrive complete.
same "standard input" "$(printf 'a b\n' | gawk_wasm '{print $2}')" b
same "standard input as -" "$(printf 'a b\n' | gawk_wasm '{print $2}' -)" b
same "standard input by name" "$(printf 'a b\n' | gawk_wasm 'BEGIN{getline x < "/dev/stdin"; print x}')" "a b"
check "standard error" 0 "" 'BEGIN{print "note" > "/dev/stderr"}'
message "standard error text" note
same "5 MB sum" "$(seq 700000 | gawk_wasm '{s += $1} END{print NR, s}')" "700000 245000350000"
same "5 MB through a pipe" "$(seq 700000 | gawk_wasm '{gsub(/7/, "_"); print}' | cksum)" "$(seq 700000 | tr 7 _ | cksum)"
same "closed pipe" "$( (gawk_wasm 'BEGIN{while (1) print "y"}' || echo "status $?" >"$T/status") 2>"$T/err" | head -1)" y
message "no message for a closed pipe" ""
same "status for a closed pipe" "$(cat "$T/status")" "status 141"

# Depth: recursive functions and nested groups.
check "deep recursion" 0 100000 'function f(n) {return n ? 1 + f(n - 1) : 0} BEGIN{print f(100000)}'
check "nested groups" 0 1 'BEGIN{for (r = "a"; i < 200; i++) r = "(" r ")"; print "a" ~ r}'

# Exit statuses and errors: a message starts with the program name.
check "exit status" 3 "" 'BEGIN{exit 3}'
check "exit status -1" 255 "" 'BEGIN{exit -1}'
check "missing file" 2 "" '{print}' missing.txt
message "missing file message" "gawk: fatal: cannot open file \`missing.txt' for reading: No such file or directory"
check "syntax error" 1 "" 'BEGIN{print 1 +}'
same "syntax error message" "$(tail -1 "$T/err" | tr -s ' ')" "gawk: cmd. line:1: ^ syntax error"

# Child processes and the network are not available.
no_child="gawk: cmd. line:1: fatal: cannot start a child process in this sandbox:"
check "system" 2 before 'BEGIN{print "before"; system("ls"); print "after"}'
message "system message" "$no_child ls"
check "pipe to a command" 2 "" 'BEGIN{print "x" | "cat 1>&2"}'
message "pipe to a command message" "$no_child cat 1>&2"
check "pipe from a command" 2 "" 'BEGIN{"date" | getline d; print d}'
message "pipe from a command message" "$no_child date"
check "co-process" 2 "" 'BEGIN{"sort" |& getline x; print x}'
message "co-process message" "$no_child sort"
check "empty command" 0 "0" 'BEGIN{print system("")}'
check "network" 2 "" 'BEGIN{print "x" |& "/inet/tcp/0/localhost/80"}'
message "network message" "gawk: cmd. line:1: fatal: TCP/IP communications are not supported"

if [[ $failures -ne 0 ]]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "All checks passed"
