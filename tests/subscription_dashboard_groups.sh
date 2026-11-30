#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORKOP_LIB="$ROOT_DIR/forkop/files/usr/lib"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

mkdir -p "$WORK/subs" "$WORK/cache"
cat >"$WORK/subs/home-subscription-1.json" <<'JSON'
{
  "outbounds": [
    { "remark": "Alpha Node", "share_link": "vless://alpha", "tag": "raw-a", "type": "vless" },
    { "remark": "Alpha Auto", "tag": "raw-auto", "type": "urltest" },
    { "remark": "Shared", "share_link": "vless://same", "tag": "raw-same-a", "type": "vless" }
  ]
}
JSON
cat >"$WORK/subs/home-subscription-2.json" <<'JSON'
{
  "outbounds": [
    { "remark": "Beta Node", "share_link": "vless://beta", "tag": "raw-b", "type": "vless" },
    { "remark": "Shared", "share_link": "vless://same", "tag": "raw-same-b", "type": "vless" }
  ]
}
JSON
cat >"$WORK/cache/home.json" <<'JSON'
{
  "section": "home",
  "marker": "keep",
  "links": {
    "a-node": "vless://alpha",
    "b-node": "vless://beta",
    "shared": "vless://same"
  },
  "subscriptionTags": [ "a-node", "b-node", "shared", "alpha-auto" ],
  "outboundMetadata": {
    "names": {
      "a-node": "Alpha Node",
      "b-node": "Beta Node",
      "shared": "Shared",
      "alpha-auto": "Alpha Auto"
    }
  },
  "subscriptionMetadata": [
    { "title": "Alpha", "traffic": { "used": 1 }, "sourceIndex": 1, "sourceSection": "home-subscription-1" },
    { "title": "Beta", "traffic": { "used": 2 }, "sourceIndex": 2, "sourceSection": "home-subscription-2" }
  ]
}
JSON
cat >"$WORK/singbox-section.json" <<'JSON'
{
  ".name": "home",
  "action": "connection",
  "proxy_core": "sing-box",
  "subscription_urls": [ "https://example.com/a", "https://example.com/b" ],
  "subscription_url_settings": "{\"https://example.com/b\":{\"show_dashboard_metadata\":\"0\"}}"
}
JSON
TMP_SUBSCRIPTION_FOLDER="$WORK/subs" \
FORKOP_SECTION_CACHE_DIR="$WORK/cache" \
  ucode -L "$FORKOP_LIB" "$FORKOP_LIB/subscription/dashboard_groups.uc" group-section \
    "$WORK/singbox-section.json" \
  || fail "sing-box subscription grouping failed"
cache="$WORK/cache/home.json"
grep -Fq '"marker": "keep"' "$cache" || fail "grouping wiped the rest of the dashboard cache"
grep -Fq '"a-node": 1' "$cache" || fail "sing-box server was not matched by its link"
grep -Fq '"alpha-auto": 1' "$cache" || fail "sing-box group was not matched by its name"
grep -Fq '"b-node": 2' "$cache" || fail "second subscription server was not matched"
ucode -e '
let fs = require("fs");
let cache = json(fs.readfile(ARGV[0]));
if (cache.subscriptionSources.shared != null)
    die("a link present in two subscriptions was assigned\n");
' "$cache" || fail "a link present in two subscriptions was assigned"
grep -Fq '"title": "Alpha"' "$cache" || fail "visible subscription card was dropped"
grep -Fq '"title": "Beta"' "$cache" && fail "hidden subscription card was stored"

cat >"$WORK/xray-nodes.json" <<'JSON'
{
  "home": [
    { "tag": "xa", "name": "Alpha Node", "link": "vless://alpha", "source": "subscription" },
    { "tag": "xb", "name": "Beta Node", "link": "vless://beta", "source": "subscription" },
    { "tag": "manual", "name": "Mine", "link": "vless://mine", "source": "" }
  ]
}
JSON
cat >"$WORK/xray-section.json" <<'JSON'
{
  ".name": "home",
  "action": "connection",
  "proxy_core": "xray",
  "subscription_urls": [ "https://example.com/a", "https://example.com/b" ],
  "subscription_url_settings": "{\"https://example.com/b\":{\"show_dashboard_metadata\":\"0\"}}"
}
JSON
TMP_SUBSCRIPTION_FOLDER="$WORK/subs" \
FORKOP_SECTION_CACHE_DIR="$WORK/cache" \
XRAY_NODES_FILE="$WORK/xray-nodes.json" \
  ucode -L "$FORKOP_LIB" "$FORKOP_LIB/subscription/dashboard_groups.uc" group-section \
    "$WORK/xray-section.json" \
  || fail "xray subscription grouping failed"
grep -Fq '"marker": "keep"' "$cache" || fail "xray grouping wiped the rest of the dashboard cache"
grep -Fq '"xa": 1' "$cache" || fail "xray server was not matched by its link"
grep -Fq '"xb": 2' "$cache" || fail "second xray server was not matched"
grep -Fq '"manual"' "$cache" && fail "a server outside the subscription was assigned"
grep -Fq '"title": "Alpha"' "$cache" || fail "xray grouping dropped the visible card"
grep -Fq '"title": "Beta"' "$cache" && fail "xray grouping stored a hidden card"

printf 'subscription dashboard grouping checks passed\n'
