#!/usr/bin/env bash
set -eo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORKOP_LIB="$ROOT_DIR/forkop/files/usr/lib"
CACHE="$FORKOP_LIB/routing/list_cache.uc"
VIEW="$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/forkop.js"
WORK_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

: >"$WORK_DIR/empty.list"
printf '%s\n' 'example.com' >"$WORK_DIR/ok.list"

cat >"$WORK_DIR/state" <<EOF
forkop.settings=settings
forkop.settings.persist_lists_locally=1
forkop.empty=section
forkop.empty.enabled=1
forkop.empty.local_domain_lists=$WORK_DIR/empty.list
forkop.gone=section
forkop.gone.enabled=0
forkop.gone.remote_domain_lists=https://example.com/missing-domains.lst
forkop.ok=section
forkop.ok.enabled=1
forkop.ok.local_domain_lists=$WORK_DIR/ok.list
EOF

OUT="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/cache" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
printf '%s\n' "$OUT" | grep -Fq '"section": "empty"' || fail "empty list file must be reported: $OUT"
printf '%s\n' "$OUT" | grep -Fq "$WORK_DIR/empty.list" || fail "empty file path missing: $OUT"
printf '%s\n' "$OUT" | grep -Fq '"section": "gone"' || fail "a disabled section must still report a missing list: $OUT"
printf '%s\n' "$OUT" | grep -Fq 'missing-domains.lst' || fail "missing download must be named: $OUT"
if printf '%s\n' "$OUT" | grep -Fq '"section": "ok"'; then
  fail "a readable list must stay quiet: $OUT"
fi

cat >"$WORK_DIR/state-off" <<EOF
forkop.settings=settings
forkop.settings.persist_lists_locally=0
forkop.gone=section
forkop.gone.remote_domain_lists=https://example.com/missing-domains.lst
forkop.empty=section
forkop.empty.local_domain_lists=$WORK_DIR/empty.list
EOF
OFF="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state-off" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/cache" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
printf '%s\n' "$OFF" | grep -Fq 'missing-domains.lst' && fail "cache off is not a failed download: $OFF"
printf '%s\n' "$OFF" | grep -Fq '"section": "empty"' || fail "an empty local file is still empty when cache is off: $OFF"

grep -Fq 'data-fkp-list-warn' "$VIEW" || fail "section row must show the list warning"
grep -Fq 'List has not downloaded: %s' "$VIEW" || fail "section row must name a list that did not download"
grep -Fq 'List file is empty: %s' "$VIEW" || fail "section row must name an empty list file"
grep -Fq 'Cannot read the list: %s. The .srs format is newer than this router supports.' "$VIEW" ||
  fail "section row must say when an .srs version is too new"
grep -Fq 'List was cut: %s. Only the first 8000 entries are used' "$VIEW" ||
  fail "section row must say when a list was cut"
grep -Fq 'List was not applied in full: %s. Combined and exception rules were skipped' "$VIEW" ||
  fail "section row must say when part of a list was skipped"
grep -Fq 'section_warnings' "$CACHE" || fail "list status must include per-section warnings"

python3 - <<PY
import zlib
path = "$WORK_DIR/new.srs"
def uvarint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)
open("$WORK_DIR/future.srs", "wb").write(b"SRS" + bytes([9]))
body = bytes([0, 3]) + uvarint(1) + uvarint(2) + b"ok" + bytes([0xFF, 0])
open("$WORK_DIR/known.srs", "wb").write(b"SRS" + bytes([1]) + zlib.compress(uvarint(1) + body))
PY

cat >"$WORK_DIR/state-srs" <<EOF
forkop.settings=settings
forkop.settings.routing_engine=xray
forkop.settings.persist_lists_locally=1
forkop.future=section
forkop.future.enabled=1
forkop.future.rule_set=$WORK_DIR/future.srs
forkop.known=section
forkop.known.enabled=1
forkop.known.rule_set=$WORK_DIR/known.srs
EOF
SRS="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state-srs" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/cache" \
  FORKOP_SRS_ERROR_DIR="$WORK_DIR/notices" \
  FORKOP_SING_BOX_BIN="$WORK_DIR/missing-sing-box" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
printf '%s\n' "$SRS" | grep -Fq '"section": "future"' || fail "an unread .srs must be named on its section: $SRS"
printf '%s\n' "$SRS" | grep -Fq "$WORK_DIR/future.srs" || fail "the unread .srs path must be visible: $SRS"
if printf '%s\n' "$SRS" | grep -Fq '"section": "known"'; then
  fail "a readable .srs must stay quiet: $SRS"
fi

cat >"$WORK_DIR/state-sing" <<EOF
forkop.settings=settings
forkop.settings.routing_engine=sing-box
forkop.settings.persist_lists_locally=1
forkop.route=section
forkop.route.enabled=1
forkop.route.rule_set=$WORK_DIR/future.srs
forkop.packets=section
forkop.packets.enabled=1
forkop.packets.rule_set_with_subnets=$WORK_DIR/future.srs
EOF
SING="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state-sing" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/cache" \
  FORKOP_SRS_ERROR_DIR="$WORK_DIR/notices-sing" \
  FORKOP_SING_BOX_BIN="$WORK_DIR/missing-sing-box" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
if printf '%s\n' "$SING" | grep -Fq '"section": "route"'; then
  fail "sing-box reads its own .srs and must not warn: $SING"
fi
printf '%s\n' "$SING" | grep -Fq '"section": "packets"' ||
  fail "a subnet .srs the packet filter cannot read must be named: $SING"

python3 - "$WORK_DIR/partial.srs" <<'PY'
import sys, zlib
def uvarint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)
def strings(values):
    body = uvarint(len(values))
    for value in values:
        raw = value.encode()
        body += uvarint(len(raw)) + raw
    return body
body = bytes([0, 3]) + strings(["skip.example"]) + bytes([0xFF, 1])
open(sys.argv[1], "wb").write(b"SRS" + bytes([1]) + zlib.compress(uvarint(1) + body))
PY
cat >"$WORK_DIR/state-partial" <<EOF
forkop.settings=settings
forkop.settings.routing_engine=xray
forkop.settings.persist_lists_locally=1
forkop.part=section
forkop.part.enabled=1
forkop.part.rule_set=$WORK_DIR/partial.srs
EOF
PART="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state-partial" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/cache" \
  FORKOP_SRS_ERROR_DIR="$WORK_DIR/notices-partial" \
  FORKOP_SING_BOX_BIN="$WORK_DIR/missing-sing-box" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
printf '%s\n' "$PART" | grep -Fq '"partial"' || fail "a skipped and/except rule must be named: $PART"
printf '%s\n' "$PART" | grep -Fq "$WORK_DIR/partial.srs" || fail "the partial list path must be visible: $PART"

FALSE_BOX="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state-srs" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/cache" \
  FORKOP_SRS_ERROR_DIR="$WORK_DIR/notices-false" \
  FORKOP_SING_BOX_BIN="/bin/false" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
printf '%s\n' "$FALSE_BOX" | grep -Fq '"section": "future"' ||
  fail "a failed sing-box fallback must still show the unread list: $FALSE_BOX"

COMMUNITY_PATH="$(
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/community-cache" \
    ucode -L "$FORKOP_LIB" -e 'let c = require("routing.list_cache"); let r = require("singbox.rulesets"); print(c.cache_path_for_url(r.community_url("youtube")), "\n");'
)"
mkdir -p "$(dirname "$COMMUNITY_PATH")"
printf 'SRS\011' >"$COMMUNITY_PATH"
cat >"$WORK_DIR/state-community" <<EOF
forkop.settings=settings
forkop.settings.routing_engine=xray
forkop.settings.persist_lists_locally=1
forkop.yt=section
forkop.yt.enabled=1
forkop.yt.community_lists=youtube
EOF
COMMUNITY="$(
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state-community" \
  FORKOP_LIST_CACHE_DIR="$WORK_DIR/community-cache" \
  FORKOP_SRS_ERROR_DIR="$WORK_DIR/notices-community" \
  FORKOP_SING_BOX_BIN="$WORK_DIR/missing-sing-box" \
  ALLOW_DOMAINS_DAT="$WORK_DIR/missing.dat" \
  ALLOW_DOMAINS_DAT_ETC="$WORK_DIR/missing2.dat" \
  XRAY_LOCATION_ASSET="$WORK_DIR/assets" \
    ucode -L "$FORKOP_LIB" "$CACHE" section-warnings
)"
printf '%s\n' "$COMMUNITY" | grep -Fq 'youtube' ||
  fail "a built-in list that falls through to an unread .srs must be named: $COMMUNITY"

printf 'section list warnings passed\n'
