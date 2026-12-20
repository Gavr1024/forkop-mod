#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$ROOT_DIR/forkop/files/usr/lib"
GEO="$LIB/xray/geodata.uc"
CONST="$LIB/xray/constants.uc"
GEN="$LIB/xray/generator.uc"
RT="$LIB/xray/runtime.uc"
UPD="$LIB/components/updates.uc"
NFT_APPLY="$LIB/nft/apply.uc"
LIST_CACHE="$LIB/routing/list_cache.uc"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

pass() {
  printf 'ok  %s\n' "$1"
}

extract_fn() {
  local file="$1"
  local name="$2"
  awk -v name="$name" '
    $0 ~ "^function " name "\\(" { grab = 1 }
    grab { print }
    grab && $0 ~ /^}$/ { exit }
  ' "$file" || true
}

[ -r "$GEO" ] || fail "missing xray/geodata.uc"

grep -Fq 'ukraine_inside: "ukraine-inside"' "$GEO" ||
  fail "ukraine_inside must map to itdoginfo geosite tag ukraine-inside"
grep -Fq 'russia_inside: "russia-inside"' "$GEO" ||
  fail "russia_inside must map to geosite tag russia-inside"
grep -Fq 'russia_outside: "russia-outside"' "$GEO" ||
  fail "russia_outside must map to geosite tag russia-outside"
grep -Fq 'Services/hdrezka.lst' "$GEO" ||
  fail "hdrezka must have an itdoginfo RAW lst fallback"
grep -Fq 'Categories/hodca.lst' "$GEO" ||
  fail "hodca must convert from itdoginfo Categories lst"
grep -Fq 'ITDOG_RAW_BASE' "$GEO" ||
  fail "RAW lst URLs must come from itdoginfo/allow-domains"
pass "itdoginfo country and service lists are mapped"

grep -Fq 'ALLOW_DOMAINS_DAT_URL' "$CONST" ||
  fail "constants must name the itdoginfo geosite.dat URL"
grep -Fq 'geosite.dat' "$CONST" ||
  fail "itdoginfo release asset geosite.dat is missing from constants"
grep -Fq 'XRAY_LOCATION_ASSET' "$CONST" ||
  fail "Xray must search /usr/share/xray for ext:allow-domains.dat"
grep -Fq 'XRAY_LIST_CACHE_DIR' "$CONST" ||
  fail "converted lists must cache under /etc/forkop/list-cache/xray"
pass "asset paths point at itdoginfo geosite.dat"

extract_fn "$GEO" "community_matchers" | grep -F 'resolve_community_ext_tag' >/dev/null ||
  fail "ext:allow-domains.dat must be emitted only when the tag exists in the dat"
extract_fn "$GEO" "parse_dat_matcher" | grep -F 'geosite:' >/dev/null ||
  fail "dat_matcher_usable must validate geosite: codes against geosite.dat"
extract_fn "$GEO" "parse_dat_matcher" | grep -F 'geoip:' >/dev/null ||
  fail "dat_matcher_usable must validate geoip: codes against geoip.dat"
extract_fn "$GEO" "parse_dat_matcher" | grep -F 'ext:' >/dev/null ||
  fail "dat_matcher_usable must validate ext:file:code for every community/custom list"
extract_fn "$GEO" "dat_matcher_usable" | grep -F 'itdog_ext_matcher_ok' >/dev/null ||
  fail "ext:allow-domains.dat must require a real itdog dat, not a v2fly file with substring 'block'"
extract_fn "$GEN" "fake_dns_domain_usable" | grep -F 'dat_matcher_usable' >/dev/null ||
  fail "FakeDNS must use the global dat matcher filter"
extract_fn "$GEN" "usable_xray_matchers" | grep -F 'dat_matcher_usable' >/dev/null ||
  fail "routing domain/ip matchers must use the global dat matcher filter"
extract_fn "$GEN" "generate_config" | grep -F 'sanitize_generated_config' >/dev/null ||
  fail "generated Xray JSON must be sanitized before write/test"
extract_fn "$GEO" "community_matchers" | grep -F 'community_subnet_ips' >/dev/null ||
  fail "itdog IP lists (discord/telegram) must stay RAW CIDRs, not geosite"
extract_fn "$GEO" "community_matchers" | grep -F 'community_lst_readable' >/dev/null ||
  fail "itdog RAW .lst remains a fallback when allow-domains.dat is missing"
extract_fn "$GEO" "community_lst_path" | grep -F 'cache_dir() + "/" + rel' >/dev/null ||
  fail "domain lists must keep Categories/ and Services/ so they do not overwrite subnet files"
extract_fn "$GEO" "subnet_relpaths" | grep -F 'Subnets/IPv6/' >/dev/null ||
  fail "IPv6 subnet lists must stay in their own directory"
extract_fn "$GEO" "community_matchers" | grep -F 'dat_matcher_usable' >/dev/null ||
  fail "community geosite:/ext: fallback must use the global tag check"
extract_fn "$GEO" "stage_geosite_dat_inner" | grep -F 'looks_like_itdog_dat' >/dev/null ||
  fail "itdoginfo geosite.dat must not be staged as v2fly geosite.dat"
extract_fn "$GEO" "salvage_itdog_dat" | grep -F 'allow-domains.dat' >/dev/null ||
  fail "itdoginfo geosite.dat at /etc/xray must become allow-domains.dat"
extract_fn "$GEO" "decompile_srs" | grep -F 'MAX_DECOMPILE_BYTES' >/dev/null ||
  fail "an oversized .srs must not be handed to sing-box"
size_line="$(extract_fn "$GEO" "decompile_srs" | grep -n 'MAX_DECOMPILE_BYTES' | head -1 | cut -d: -f1)"
srs_line="$(extract_fn "$GEO" "decompile_srs" | grep -n 'xray.srs' | head -1 | cut -d: -f1)"
[ -n "$srs_line" ] && [ -n "$size_line" ] && [ "$srs_line" -lt "$size_line" ] ||
  fail "the built-in parser must run before the oversized sing-box guard"
extract_fn "$GEO" "decompile_srs" | grep -F 'rule-set' >/dev/null ||
  fail "decompile_srs must call sing-box rule-set decompile"
extract_fn "$GEO" "decompile_srs" | grep -F 'timeout' >/dev/null ||
  fail "decompile_srs must be bounded by timeout(1)"
cache_line="$(extract_fn "$GEO" "decompile_srs" | grep -n 'decompile_cache_path' | head -1 | cut -d: -f1)"
bin_line="$(extract_fn "$GEO" "decompile_srs" | grep -n 'SING_BOX_BIN' | head -1 | cut -d: -f1)"
[ -n "$cache_line" ] && [ -n "$bin_line" ] && [ "$cache_line" -lt "$bin_line" ] ||
  fail "a fresh .srs decompile cache must be used even when sing-box is missing"
[ -n "$srs_line" ] && [ "$srs_line" -lt "$bin_line" ] ||
  fail "a .srs file must be read by the built-in parser before sing-box"
python3 - <<'PY' >/dev/null
import struct, zlib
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
def touch(bm, i):
    while len(bm) <= i >> 6:
        bm.append(0)
def set_bit(bm, i, value):
    touch(bm, i)
    if value:
        bm[i >> 6] |= 1 << (i & 63)
def new_set(keys):
    leaves, labels, bitmap = [], bytearray(), []
    lidx = 0
    queue = [(0, len(keys), 0)]
    i = 0
    while i < len(queue):
        s, e, col = queue[i]
        if col == len(keys[s]):
            s += 1
            set_bit(leaves, i, 1)
        j = s
        while j < e:
            frm = j
            ch = keys[frm][col]
            while j < e and keys[j][col] == ch:
                j += 1
            queue.append((frm, j, col + 1))
            labels.append(keys[frm][col])
            set_bit(bitmap, lidx, 0)
            lidx += 1
        set_bit(bitmap, lidx, 1)
        lidx += 1
        i += 1
    return leaves, bitmap, bytes(labels)
def u64s(values):
    return uvarint(len(values)) + b"".join(struct.pack(">Q", v & 0xFFFFFFFFFFFFFFFF) for v in values)
def succinct(keys):
    leaves, bitmap, labels = new_set(keys)
    return bytes([0]) + u64s(leaves) + u64s(bitmap) + uvarint(len(labels)) + labels
exact = b"full.example"[::-1]
suffix = (bytes([10]) + b"suffix.example")[::-1]
body = bytes([0, 2]) + succinct(sorted([exact, suffix])) + bytes([0xFF, 0])
body = uvarint(1) + body
open("/tmp/forkop-srs-v5.srs", "wb").write(b"SRS" + bytes([5]) + zlib.compress(body))
open("/tmp/forkop-srs-v6.srs", "wb").write(b"SRS" + bytes([6]) + zlib.compress(uvarint(0)))
PY
ucode -L "$LIB" -e '
let srs = require("xray.srs");
let known = srs.read_path("/tmp/forkop-srs-v5.srs");
if (known.ok != true) exit(1);
if (join(",", known.domains) != "full.example") exit(2);
if (join(",", known.suffixes) != "suffix.example") exit(3);
let future = srs.read_path("/tmp/forkop-srs-v6.srs");
if (future.ok == true) exit(4);
if (index(future.error, "unsupported srs version 6") != 0) exit(5);
' || fail "built-in srs reader must accept versions 1-5 and reject a newer version"
python3 - <<'PY'
import zlib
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
def rule(items):
    return bytes([0]) + items + bytes([0xFF, 0])
def pack(rules, path):
    body = uvarint(len(rules)) + b"".join(rules)
    open(path, "wb").write(b"SRS" + bytes([1]) + zlib.compress(body))
pack([rule(bytes([3]) + strings(["keep.example"]))], "/tmp/forkop-srs-plain.srs")
pack([bytes([0, 3]) + strings(["skip.example"]) + bytes([0xFF, 1])], "/tmp/forkop-srs-invert.srs")
pack([bytes([0, 3]) + strings(["port.example"]) + bytes([9]) + uvarint(1) + bytes([1, 187, 0xFF, 0])], "/tmp/forkop-srs-port.srs")
child = rule(bytes([3]) + strings(["or.example"]))
pack([bytes([1, 1]) + uvarint(1) + child + bytes([0])], "/tmp/forkop-srs-or.srs")
pack([bytes([1, 0]) + uvarint(1) + child + bytes([0])], "/tmp/forkop-srs-and.srs")
words = [("k%d.example" % i) for i in range(8001)]
pack([rule(bytes([3]) + strings(words))], "/tmp/forkop-srs-big.srs")
plain = open("/tmp/forkop-srs-plain.srs", "rb").read()
open("/tmp/forkop-srs-wide.srs", "wb").write(plain + b"\0" * (524289 - len(plain)))
open("/tmp/forkop-srs-wide-bad.srs", "wb").write(b"SRS" + bytes([6]) + b"\0" * 524288)
PY
ucode -L "$LIB" -e '
let srs = require("xray.srs");
let plain = srs.read_path("/tmp/forkop-srs-plain.srs");
if (plain.ok != true || join(",", plain.keywords) != "keep.example" || plain.skipped == true) exit(1);
let invert = srs.read_path("/tmp/forkop-srs-invert.srs");
if (invert.ok != true || length(invert.keywords) != 0 || invert.skipped != true) exit(2);
let ported = srs.read_path("/tmp/forkop-srs-port.srs");
if (ported.ok != true || length(ported.keywords) != 0 || ported.skipped != true) exit(3);
let either = srs.read_path("/tmp/forkop-srs-or.srs");
if (either.ok != true || join(",", either.keywords) != "or.example" || either.skipped == true) exit(4);
let both = srs.read_path("/tmp/forkop-srs-and.srs");
if (both.ok != true || length(both.keywords) != 0 || both.skipped != true) exit(5);
let big = srs.read_path("/tmp/forkop-srs-big.srs");
if (big.ok != true || length(big.keywords) != 8000 || big.keywords[0] != "k0.example" || big.truncated != true || big.skipped == true) exit(6);
' || fail "and/except rules must be skipped and a plain rule must stay"
python3 - <<'PY'
import zlib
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
        body += uvarint(len(value)) + value
    return body
def pack(word, path, level):
    body = uvarint(1) + bytes([0, 3]) + strings([word]) + bytes([0xFF, 0])
    comp = zlib.compressobj(level)
    blob = comp.compress(body) + comp.flush()
    open(path, "wb").write(b"SRS" + bytes([1]) + blob)
pack(b"a" * 30000 + b"-END-", "/tmp/forkop-srs-repeat.srs", 9)
pack(b"abcdefghijklmnopqrstuvwxyz" * 800 + b"-END-", "/tmp/forkop-srs-cycle.srs", 9)
pack(bytes(range(256)) + b"-END-", "/tmp/forkop-srs-bytes.srs", 0)
PY
ucode -L "$LIB" -e '
let srs = require("xray.srs");
let repeat = srs.read_path("/tmp/forkop-srs-repeat.srs");
let word = length(repeat.keywords) == 1 ? repeat.keywords[0] : "";
if (repeat.ok != true || length(word) != 30005 || substr(word, 30000, 5) != "-END-") exit(1);
let i = 0;
while (i < 30000) {
    if (ord(substr(word, i, 1)) != 97) exit(2);
    i++;
}
let cycle = srs.read_path("/tmp/forkop-srs-cycle.srs");
word = length(cycle.keywords) == 1 ? cycle.keywords[0] : "";
if (cycle.ok != true || length(word) != 20805 || substr(word, 20800, 5) != "-END-") exit(3);
if (substr(word, 0, 26) != "abcdefghijklmnopqrstuvwxyz") exit(4);
if (substr(word, 2600, 26) != "abcdefghijklmnopqrstuvwxyz") exit(5);
let raw = srs.read_path("/tmp/forkop-srs-bytes.srs");
word = length(raw.keywords) == 1 ? raw.keywords[0] : "";
if (raw.ok != true || length(word) != 261 || substr(word, 256, 5) != "-END-") exit(6);
i = 0;
while (i < 256) {
    if (ord(substr(word, i, 1)) != i) exit(7);
    i++;
}
' || fail "inflated .srs bytes must match across repeats, stored blocks, and high bytes"
CACHE_DIR="$(mktemp -d)"
FORKOP_LIST_CACHE_DIR="$CACHE_DIR" \
FORKOP_XRAY_LIST_CACHE_DIR="$CACHE_DIR" \
FORKOP_SRS_ERROR_DIR="$CACHE_DIR/notices" \
FORKOP_SING_BOX_BIN="$CACHE_DIR/missing-sing-box" \
ucode -L "$LIB" -e '
let geo = require("xray.geodata");
let converted = geo.decompile_srs("/tmp/forkop-srs-big.srs");
if (converted.ok != true) exit(1);
if (converted.truncated != true) exit(2);
if (length(converted.domains) != 8000) exit(3);
let wide = geo.decompile_srs("/tmp/forkop-srs-wide.srs");
if (wide.ok != true || join(",", wide.domains) != "keyword:keep.example" || wide.truncated == true) exit(4);
let srs = require("xray.srs");
if (srs.problem("/tmp/forkop-srs-big.srs") != "truncated") exit(5);
if (srs.problem("/tmp/forkop-srs-wide.srs") != "") exit(6);
' || fail "an oversized .srs must keep the first 8000 entries"
FORKOP_LIST_CACHE_DIR="$CACHE_DIR" \
FORKOP_XRAY_LIST_CACHE_DIR="$CACHE_DIR" \
FORKOP_SRS_ERROR_DIR="$CACHE_DIR/notices" \
FORKOP_SING_BOX_BIN="/bin/true" \
ucode -L "$LIB" -e '
let srs = require("xray.srs");
if (srs.problem("/tmp/forkop-srs-wide-bad.srs") != "version") exit(1);
' || fail "a large unreadable .srs must stay a warning even when sing-box is installed"
FORKOP_LIST_CACHE_DIR="$CACHE_DIR" \
FORKOP_XRAY_LIST_CACHE_DIR="$CACHE_DIR" \
FORKOP_SRS_ERROR_DIR="$CACHE_DIR/notices" \
FORKOP_SING_BOX_BIN="$CACHE_DIR/missing-sing-box" \
ucode -L "$LIB" -e '
let fs = require("fs");
let geo = require("xray.geodata");
let rules = require("singbox.rulesets");
let first = geo.decompile_srs("/tmp/forkop-srs-plain.srs");
if (first.ok != true || join(",", first.domains) != "keyword:keep.example") exit(1);
let cache = getenv("FORKOP_XRAY_LIST_CACHE_DIR") + "/" + rules.hash12("/tmp/forkop-srs-plain.srs") + ".xray.json";
let saved = json(fs.readfile(cache));
if (int(saved.reader) != 2) exit(2);
fs.writefile(cache, sprintf("%J\n", { ok: true, domains: [ "stale.example" ], ips: [] }));
let again = geo.decompile_srs("/tmp/forkop-srs-plain.srs");
if (join(",", again.domains) != "keyword:keep.example") exit(3);
let rewritten = json(fs.readfile(cache));
if (int(rewritten.reader) != 2) exit(4);
if (index(join(",", rewritten.domains), "stale") >= 0) exit(5);
' || fail "a saved list without a reader number must be read again"
rm -rf "$CACHE_DIR" /tmp/forkop-srs-plain.srs /tmp/forkop-srs-invert.srs /tmp/forkop-srs-port.srs /tmp/forkop-srs-or.srs /tmp/forkop-srs-and.srs /tmp/forkop-srs-big.srs /tmp/forkop-srs-v5.srs /tmp/forkop-srs-v6.srs /tmp/forkop-srs-wide.srs /tmp/forkop-srs-wide-bad.srs /tmp/forkop-srs-repeat.srs /tmp/forkop-srs-cycle.srs /tmp/forkop-srs-bytes.srs
extract_fn "$GEO" "decompile_srs" | grep -F 'MAX_DECOMPILE_BYTES' >/dev/null ||
  fail "an oversized .srs must not be handed to sing-box"
extract_fn "$GEO" "ingest_rule_object" | grep -F 'full:' >/dev/null ||
  fail "decompiled domain entries must become Xray full: matchers"
extract_fn "$GEO" "ingest_rule_object" | grep -F 'keyword:' >/dev/null ||
  fail "decompiled domain_keyword must become Xray keyword: matchers"
extract_fn "$GEO" "community_ext_candidates" | grep -F 'replace(name, "_", "-")' >/dev/null ||
  fail "google_ai / google_play must become google-ai / google-play geosite tags"
pass "itdoginfo country and service lists use geosite.dat tags"

extract_fn "$GEO" "ensure_from_uci" | grep -F 'needed_references' >/dev/null ||
  fail "ensure_from_uci must also convert custom rule_set / domain_ip_lists"
extract_fn "$GEO" "needed_references" | grep -F 'rule_sets_with_subnets' >/dev/null ||
  fail "subnet rule-sets must be converted, not only domain rule-sets"
extract_fn "$GEO" "ensure_from_uci" | grep -F 'is_xray_primary' >/dev/null ||
  fail "conversion must run only when Xray owns the plane"
if extract_fn "$GEO" "ensure_from_uci" | grep -F 'fetch_url_quick' >/dev/null ; then
  fail "start must not probe GitHub for geosite.dat; use cache then list-update"
fi
extract_fn "$GEO" "ensure_from_uci" | grep -F 'from cache' >/dev/null ||
  fail "init-config must convert from cache, not download_to_file (45s x 3)"
if extract_fn "$GEO" "ensure_from_uci" | grep -F 'decompile_srs' >/dev/null ; then
  fail "ensure_from_uci must not decompile community .srs during start"
fi
grep -Fq 'ensure_from_uci' "$RT" ||
  fail "runtime init-config must fetch converted lists before generate-config"
extract_fn "$RT" "init_config" | grep -F 'continuing without converted lists' >/dev/null ||
  fail "list conversion errors must not abort Xray start"
grep -Fq 'timeout' "$RT" ||
  fail "xray -test must be bounded so a bad config cannot hang forkop start"
grep -Fq 'Refreshing Xray configuration after list conversion' "$UPD" ||
  fail "list-update must reload Xray after geosite.dat is fetched"
grep -Fq 'download_proxy_address' "$UPD" ||
  fail "list-update must fetch GitHub lists through the selected Xray section SOCKS"
grep -Fq 'socks5h://' "$ROOT_DIR/forkop/files/usr/lib/routing/list_cache.uc" ||
  fail "Xray list downloads must use socks5h so DNS also goes through the section"
grep -Fq 'XRAY_LOCATION_ASSET' "$RT" ||
  fail "managed xray init must export XRAY_LOCATION_ASSET so ext: dat resolves"
extract_fn "$RT" "check_config" | grep -F 'XRAY_LOCATION_ASSET' >/dev/null ||
  fail "xray -test must set XRAY_LOCATION_ASSET or it looks for /usr/bin/geosite.dat"
extract_fn "$GEO" "stage_geosite_dat_inner" | grep -F 'geosite.dat' >/dev/null ||
  fail "geosite.dat from v2ray/etc must be staged into /usr/share/xray"
extract_fn "$GEN" "fake_dns_domain_usable" | grep -F 'dat_matcher_usable' >/dev/null ||
  fail "FakeDNS must not emit geosite:/ext: matchers when the code is missing from dat"
pass "init and list-update pull converted lists"

extract_fn "$GEO" "restore_flash_dat" | grep -F 'allow-domains.dat' >/dev/null ||
  fail "Xray DAT must restore allow-domains.dat from flash cache on start"
extract_fn "$GEO" "persist_dat_to_flash" | grep -F 'persist_enabled' >/dev/null ||
  fail "DAT must not be copied to flash when persist_lists_locally is off"
extract_fn "$GEO" "persist_dat_to_flash" | grep -F 'gzip_file' >/dev/null ||
  fail "DAT flash cache must be gzip, not a second full copy"
grep -Fq 'const GEODATA_RAM_DIR = "/tmp/forkop-geodata"' "$GEO" ||
  fail "v2fly geosite download must land in /tmp, not on the flash cache"
extract_fn "$GEO" "fetch_v2fly_geosite" | grep -F 'download_scratch' >/dev/null ||
  fail "v2fly geosite must be fetched through the tmp scratch path"
extract_fn "$GEO" "forget_v2fly_scratch" | grep -F 'v2fly-geosite.dat' >/dev/null ||
  fail "leftover v2fly-geosite.dat must be removed from flash after the gzip cache exists"
extract_fn "$GEO" "restore_flash_dat" | grep -F 'persist_enabled' >/dev/null ||
  fail "flash DAT restore must honour persist_lists_locally"
extract_fn "$UPD" "list_update_if_missing" | grep -F 'persist_enabled' >/dev/null ||
  fail "start must download lists every boot when persist_lists_locally is off"
extract_fn "$GEO" "assets_present_for_uci" | grep -F 'allow_domains_dat_present' >/dev/null ||
  fail "start must force list-update when required DAT is missing"
extract_fn "$GEO" "assets_present_for_uci" | grep -F 'community_subnets_ready' >/dev/null ||
  fail "start must treat a community list without its subnet file as missing"
extract_fn "$GEO" "community_subnet_ips" | grep -F 'readable_cache_file' >/dev/null ||
  fail "subnet lists must be unpacked from the saved gzip after reboot"
extract_fn "$GEO" "community_lst_readable" | grep -F 'readable_cache_file' >/dev/null ||
  fail "domain lists must be unpacked from the saved gzip after reboot"
extract_fn "$LIST_CACHE" "module_exports" | grep -F 'ensure_cached_alias' >/dev/null ||
  fail "list cache must export the reboot restore helper"
extract_fn "$GEO" "ensure_from_uci" | grep -F 'subnet file was not downloaded' >/dev/null ||
  fail "list conversion must not accept a community list that has domains but no subnets"
extract_fn "$GEO" "ensure_from_uci" | grep -F 'return ok' >/dev/null ||
  fail "list conversion must report a failed subnet download"
grep -Fq 'remember_subnet_file' "$UPD" ||
  fail "list-update must store built-in subnet files for Xray routing"
extract_fn "$GEO" "restore_flash_dat" | grep -F 'persist_dat_to_flash' >/dev/null ||
  fail "existing DAT in /usr/share/xray must be copied onto flash cache"
grep -Fq 'list-update-if-missing' "$ROOT_DIR/forkop/files/usr/lib/service/lifecycle.uc" ||
  fail "start must not download lists every boot; use list-update-if-missing"
grep -Fq '/etc/forkop/list-update.timestamp' "$UPD" ||
  fail "list-update timestamp must live on flash so reboot does not re-download"
extract_fn "$UPD" "list_update_if_missing" | grep -F 'list_update_if_due' >/dev/null ||
  fail "start must download lists only when the configured interval has elapsed"
extract_fn "$UPD" "list_update_if_missing" | grep -F 'selected_lists_ready' >/dev/null ||
  fail "start must download selected lists and subnets when the cache is empty"
extract_fn "$UPD" "list_update" | grep -F 'skip reload' >/dev/null ||
  fail "list-update must not reload Xray when config.json did not change"

extract_fn "$GEN" "section_converted_lists" | grep -F 'community_matchers' >/dev/null ||
  fail "generator must consume converted community lists"
extract_fn "$GEN" "section_domain_matchers" | grep -F 'section_converted_lists' >/dev/null ||
  fail "TPROXY domain rules must include converted lists"
extract_fn "$GEN" "section_ip_matchers" | grep -F 'section_converted_lists' >/dev/null ||
  fail "TPROXY IP rules must include converted CIDRs from lists"
extract_fn "$GEN" "section_has_unmapped_domain_list" | grep -F 'unmapped' >/dev/null ||
  fail "FakeDNS stays broad only when a list failed to convert"
extract_fn "$GEO" "community_matchers" | grep -F 'native_xray_list_name' >/dev/null ||
  fail "ads/supercell/github must not decompile .srs on the Xray plane"
extract_fn "$GEO" "community_matchers" | grep -F 'ext:adlist.dat:' >/dev/null ||
  fail "hagezi must use adlist.dat on the Xray plane"
extract_fn "$GEO" "community_matchers" | grep -F 'supercell_json_path' >/dev/null ||
  fail "supercell must use supercell.json on the Xray plane"
extract_fn "$GEO" "lst_to_matchers" | grep -F 'domain:' >/dev/null ||
  fail "RAW lst domains must be emitted as Xray domain: suffix matchers"
extract_fn "$NFT_APPLY" "write_xray_dnsmasq_nftset_conf" | grep -F 'sets.resolved' >/dev/null ||
  fail "dnsmasq nftset must fill a plain address set; interval sets reject host inserts"
extract_fn "$NFT_APPLY" "nft_create_ipv4_host_set" | grep -F 'type ipv4_addr' >/dev/null ||
  fail "resolved domain addresses need a non-interval nft set"
extract_fn "$NFT_APPLY" "section_has_unresolved_domain_lists" | grep -F 'community_lists' >/dev/null ||
  fail "built-in lists such as Youtube must pull LAN traffic into Xray"
extract_fn "$NFT_APPLY" "xray_list_catch_all_needed" | grep -F 'is_xray_primary' >/dev/null ||
  fail "list catch-all is only for the Xray plane"
extract_fn "$NFT_APPLY" "nft_create_runtime_base" | grep -F 'xray_list_catch_all_needed' >/dev/null ||
  fail "runtime nft must install the list catch-all"
extract_fn "$NFT_APPLY" "xray_disable_quic_needed" | grep -F 'disable_quic' >/dev/null ||
  fail "Disable QUIC checkbox must reject LAN UDP/443"
extract_fn "$NFT_APPLY" "xray_disable_quic_needed" | grep -F 'is_xray_primary' >/dev/null &&
  fail "Disable QUIC must reject LAN UDP/443 on sing-box too, not only on Xray"
extract_fn "$NFT_APPLY" "nft_create_runtime_base" | grep -F 'xray_disable_quic_needed' >/dev/null ||
  fail "runtime nft must reject UDP/443 when Disable QUIC is on"
extract_fn "$NFT_APPLY" "section_has_xray_domain_nft" | grep -F 'community_lists' >/dev/null ||
  fail "community list nftset lines must have matching forkop_rule_*_subnets sets"
extract_fn "$NFT_APPLY" "section_list_nftset_domains" | grep -F 'catch' >/dev/null ||
  fail "missing xray.geodata must not abort nft rebuild"
extract_fn "$NFT_APPLY" "section_list_nftset_domains" | grep -F 'section_domain_ip_list_parsed' >/dev/null ||
  fail "custom domain/IP lists must be written to dnsmasq nftset"
extract_fn "$NFT_APPLY" "section_domain_ip_list_parsed" | grep -F 'domain_ip_lists' >/dev/null ||
  fail "custom domain/IP lists must be read from the section field"
extract_fn "$GEO" "plain_list_parsed" | grep -F 'list_file_matchers' >/dev/null ||
  fail "custom lists must use the same parser as Xray routing rules"
extract_fn "$NFT_APPLY" "nft_populate_runtime_set_for_section" | grep -F 'section_domain_ip_list_parsed' >/dev/null ||
  fail "custom list subnets must be loaded into nft on start, not only during list-update"
extract_fn "$NFT_APPLY" "nft_populate_runtime_set_for_section" | grep -F 'nft_restore_cached_community_subnets' >/dev/null ||
  fail "nft rebuild must restore cached community subnets so a reload cannot drop them"
extract_fn "$NFT_APPLY" "nft_add_elements_resilient" | grep -F 'overlap' >/dev/null ||
  fail "overlapping nft set elements must be inserted one by one instead of failing the batch"
extract_fn "$GEO" "subnet_cache_path" | grep -F '/etc/forkop/list-cache/' >/dev/null ||
  fail "shared subnet lists must live in /etc/forkop/list-cache/Subnets"
extract_fn "$GEO" "ensure_shared_subnets" | grep -F 'subnet_cache_path' >/dev/null ||
  fail "both engines must download shared subnet lists"
grep -Fq 'ensure_shared_subnets' "$UPD" ||
  fail "the dashboard download must fetch shared subnet lists"
grep -Fq 'nft-write-xray-nftset-conf' "$UPD" ||
  fail "list-update must rewrite Xray nftset after fetching RAW lst"
pass "Xray routing/FakeDNS consume converted matchers"

python3 - "$GEO" "$GEN" "$RT" "$ROOT_DIR/forkop/files/usr/lib/xray/outbound.uc" <<'PY' || fail "ucode binds callee names at definition time; no function may call a later function in the same file"
import re, sys
from pathlib import Path
for path in sys.argv[1:]:
    text = Path(path).read_text()
    funcs = []
    for m in re.finditer(r'^function ([A-Za-z_][A-Za-z0-9_]*)\(', text, re.M):
        funcs.append((m.group(1), text[:m.start()].count('\n') + 1))
    by = {n: ln for n, ln in funcs}
    lines = text.splitlines()
    bad = []
    for i, (name, start) in enumerate(funcs):
        end = funcs[i + 1][1] - 1 if i + 1 < len(funcs) else len(lines)
        body = '\n'.join(lines[start:end])
        for c in sorted(set(re.findall(r'\b([A-Za-z_][A-Za-z0-9_]*)\s*\(', body))):
            if c in by and by[c] > start:
                bad.append(f"{path}:{name} -> {c}")
    if bad:
        print('\n'.join(bad), file=sys.stderr)
        raise SystemExit(1)
PY
pass "no ucode forward function calls in xray geodata/generator/runtime/outbound"

grep -R -n 'fs\.mkdir' "$ROOT_DIR/forkop/files/usr/lib/xray" &&
  fail "xray ucode must not call fs.mkdir (not a function on OpenWrt ucode)"
pass "xray libs do not call fs.mkdir"

printf 'xray geodata conversion checks passed\n'
