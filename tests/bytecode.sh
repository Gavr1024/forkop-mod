#!/bin/sh
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
LIB="$ROOT_DIR/forkop/files/usr/lib"
BYTECODE="$LIB/core/bytecode.uc"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ucode -c -o "$WORK/syntax.uc" "$BYTECODE"

mkdir -p "$WORK/src/core" "$WORK/src/config" "$WORK/cache"
printf '%s\n' 'return { ok: true };' > "$WORK/src/config/domain.uc"
printf '%s\n' 'not ucode' > "$WORK/src/core/note.txt"
printf '%s\n' 'this is not valid ucode {' > "$WORK/src/core/broken.uc"

refresh() {
  FORKOP_SOURCE_LIB="$WORK/src" FORKOP_BYTECODE_CACHE_DIR="$WORK/cache" \
    FORKOP_BYTECODE_VALIDATION_TTL="${1:-3}" \
    BYTECODE="$BYTECODE" \
    ucode -e 'print(loadfile(getenv("BYTECODE"))().refresh(), "\n");'
}

first="$(refresh 3)"
[ -d "$first" ]
[ -f "$first/config/domain.uc" ]
[ -f "$first/core/note.txt" ]
[ -f "$first/core/broken.uc" ]
grep -q 'not ucode' "$first/core/note.txt"
grep -q 'not valid ucode' "$first/core/broken.uc"
if head -c 2 "$first/config/domain.uc" | grep -q 're'; then
  echo "domain module was copied instead of compiled" >&2
  exit 1
fi
ok="$(FORKOP_LIB="$first" ucode -L "$first" -e 'let domain = require("config.domain"); if (domain.ok != true) exit(1);')"
second="$(refresh 3)"
[ "$second" = "$first" ]

printf '%s\n' 'return { ok: false };' > "$WORK/src/config/domain.uc"
sleep 1
third="$(refresh 0)"
[ "$third" != "$first" ]
[ -d "$third" ]
changed="$(FORKOP_LIB="$third" ucode -L "$third" -e 'let domain = require("config.domain"); print(domain.ok ? "yes" : "no", "\n");')"
[ "$changed" = "no" ]

disabled="$(FORKOP_SOURCE_LIB="$WORK/src" FORKOP_BYTECODE_CACHE_DIR="$WORK/cache" FORKOP_BYTECODE_CACHE=0 \
  BYTECODE="$BYTECODE" \
  ucode -e 'print(loadfile(getenv("BYTECODE"))().refresh(), "\n");')"
[ "$disabled" = "$WORK/src" ]

real_cache="$WORK/real"
mkdir -p "$real_cache"
real="$(FORKOP_SOURCE_LIB="$LIB" FORKOP_BYTECODE_CACHE_DIR="$real_cache" FORKOP_BYTECODE_VALIDATION_TTL=0 \
  BYTECODE="$BYTECODE" \
  ucode -e 'print(loadfile(getenv("BYTECODE"))().refresh(), "\n");')"
case "$real" in
  "$real_cache"/lib.*) ;;
  *) echo "real library was not compiled: $real" >&2; exit 1 ;;
esac
ucode -L "$real" -e 'let domain = require("config.domain"); if (domain.valid_suffix("example.com") != true) exit(1);'

BIN="$ROOT_DIR/forkop/files/usr/bin/forkop"
INIT="$ROOT_DIR/forkop/files/etc/init.d/forkop"
ucode -c -o "$WORK/bin.uc" "$BIN"
# shellcheck disable=SC1090
. /dev/stdin <<EOF
$(sed -n '/^resolve_forkop_lib()/,/^}/p' "$INIT")
EOF
mkdir -p "$WORK/live/service"
printf 'x\n' > "$WORK/live/service/initd.uc"
kept="$(FORKOP_SOURCE_LIB="/usr/lib/forkop" FORKOP_LIB="$WORK/live" FORKOP_BYTECODE_CACHE=1 resolve_forkop_lib)"
[ "$kept" = "$WORK/live" ]
gone="$(FORKOP_SOURCE_LIB="/usr/lib/forkop" FORKOP_LIB="$WORK/missing-cache" FORKOP_BYTECODE_CACHE=1 resolve_forkop_lib)"
[ "$gone" != "$WORK/missing-cache" ]
off="$(FORKOP_SOURCE_LIB="/usr/lib/forkop" FORKOP_LIB="$WORK/live" FORKOP_BYTECODE_CACHE=0 resolve_forkop_lib)"
[ "$off" = "/usr/lib/forkop" ]

mkdir -p "$WORK/reuse"
live_version="$(FORKOP_SOURCE_LIB="$LIB" FORKOP_LIB="$real" FORKOP_BYTECODE_CACHE_DIR="$WORK/reuse" ucode "$BIN" show_version)"
[ -n "$live_version" ]
[ -z "$(find "$WORK/reuse" -mindepth 1 -print -quit)" ]
rm -rf "$real"
rebuilt="$(FORKOP_SOURCE_LIB="$LIB" FORKOP_LIB="$real" FORKOP_BYTECODE_CACHE_DIR="$WORK/reuse" ucode "$BIN" show_version)"
[ "$rebuilt" = "$live_version" ]
find "$WORK/reuse" -mindepth 1 -type d | grep -q .

echo "bytecode checks passed"
