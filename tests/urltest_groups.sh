#!/usr/bin/env bash
set -eo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORKOP_LIB="$ROOT_DIR/forkop/files/usr/lib"
PARSER_UC="$FORKOP_LIB/subscription/parser.uc"
GENERATOR_UC="$FORKOP_LIB/singbox/generator.uc"
CACHE_UC="$FORKOP_LIB/subscription/cache.uc"
WORK_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

normalize_subscription() {
  local input="$1"
  local output="$2"
  ucode -L "$FORKOP_LIB" "$PARSER_UC" normalize-content "$input" "$output"
}

prepare_subscription_cache() {
  local section="$1"
  local index="$2"
  local url="$3"
  local normalized_json="$4"
  local source="$WORK_DIR/subscriptions/${section}-subscription-${index}"

  mkdir -p "$WORK_DIR/subscriptions"
  cp "$normalized_json" "${source}.json"
  printf '%s\n' "$url" >"${source}.url"
  : >"${source}.user_agent"
}

generate_config() {
  local fixture="$1"
  local output="$2"
  mkdir -p "${output}.section-cache"
  TMP_SUBSCRIPTION_FOLDER="$WORK_DIR/subscriptions" \
    ucode -L "$FORKOP_LIB" "$GENERATOR_UC" generate-config-fixture \
      "$fixture" "$output" "127.0.0.1"
}

cat >"$WORK_DIR/xray.json" <<'JSON'
{
  "remarks": "Latvia group",
  "burstObservatory": {
    "pingConfig": {
      "destination": "https://probe.example/204",
      "interval": "45s",
      "timeout": "3s",
      "sampling": 2
    }
  },
  "routing": {
    "balancers": [
      {
        "tag": "latvia-balancer",
        "selector": [ "lv-" ]
      }
    ]
  },
  "outbounds": [
    {
      "protocol": "vless",
      "tag": "lv-🇱🇻 Riga A",
      "settings": {
        "vnext": [
          {
            "address": "riga-a.example",
            "port": 443,
            "users": [
              {
                "id": "00000000-0000-4000-8000-000000000001",
                "encryption": "none"
              }
            ]
          }
        ]
      },
      "streamSettings": {
        "security": "tls",
        "tlsSettings": {
          "serverName": "riga-a.example"
        }
      }
    },
    {
      "protocol": "vless",
      "tag": "lv-🇱🇻 Riga B",
      "settings": {
        "vnext": [
          {
            "address": "riga-b.example",
            "port": 443,
            "users": [
              {
                "id": "00000000-0000-4000-8000-000000000002",
                "encryption": "none"
              }
            ]
          }
        ]
      },
      "streamSettings": {
        "security": "tls",
        "tlsSettings": {
          "serverName": "riga-b.example"
        }
      }
    }
  ]
}
JSON

xray_normalized="$WORK_DIR/xray-normalized.json"
normalize_subscription "$WORK_DIR/xray.json" "$xray_normalized"

ucode -e '
let fs = require("fs");
let value = json(fs.readfile(ARGV[0]));
let group = null;
for (let outbound in value.outbounds || [])
    if (outbound.type == "urltest")
        group = outbound;
if (!group)
    die("missing xray urltest group\n");
if (group.url != "https://probe.example/204")
    die("xray urltest url was not preserved\n");
if (group.interval != "45s")
    die("xray urltest interval was not preserved\n");
if (group.tolerance != null)
    die("xray urltest should not receive hardcoded tolerance\n");
for (let child in group.outbounds || [])
    if (substr(child, 0, 5) == "xray-")
        die("xray urltest child tags should preserve source names when unique\n");
' "$xray_normalized" || fail "xray normalized URLTest fields"

prepare_subscription_cache proxy 1 "https://xray.example/sub" "$xray_normalized"
cat >"$WORK_DIR/xray-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_regex": [ "Riga" ],
      "detect_server_country": "flag_emoji",
      "subscription_urls": [ "https://xray.example/sub" ]
    }
  ]
}
JSON

xray_config="$WORK_DIR/xray-config.json"
generate_config "$WORK_DIR/xray-fixture.json" "$xray_config"

cat >"$WORK_DIR/xray-reveal-urltest-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_regex": [ "Riga" ],
      "detect_server_country": "flag_emoji",
      "subscription_urls": [ "https://xray.example/sub" ],
      "subscription_url_settings": "{\"https://xray.example/sub\":{\"hide_urltest_group_outbounds\":\"0\"}}"
    }
  ]
}
JSON

xray_reveal_urltest_config="$WORK_DIR/xray-reveal-urltest-config.json"
generate_config "$WORK_DIR/xray-reveal-urltest-fixture.json" "$xray_reveal_urltest_config"

cat >"$WORK_DIR/xray-group-name-filter-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_outbounds": [ "Latvia group" ],
      "detect_server_country": "flag_emoji",
      "subscription_urls": [ "https://xray.example/sub" ],
      "subscription_url_settings": "{\"https://xray.example/sub\":{\"hide_urltest_group_outbounds\":\"0\"}}"
    }
  ]
}
JSON

xray_group_name_filter_config="$WORK_DIR/xray-group-name-filter-config.json"
generate_config "$WORK_DIR/xray-group-name-filter-fixture.json" "$xray_group_name_filter_config"

ucode -e '
let fs = require("fs");
function object_or_empty(value) { return type(value) == "object" ? value : {}; }
let config = json(fs.readfile(ARGV[0]));
let cache = json(fs.readfile(ARGV[1]));
let reveal_config = json(fs.readfile(ARGV[2]));
let group_name_filter_config = json(fs.readfile(ARGV[3]));
let imported = null;
let builtin = null;
let reveal_selector = null;
let group_name_builtin = null;
function contains(values, needle) {
    for (let value in values || [])
        if (value == needle)
            return true;
    return false;
}
for (let outbound in config.outbounds || []) {
    if (outbound.type == "urltest" && outbound.tag == "Latvia group")
        imported = outbound;
    if (outbound.type == "urltest" && outbound.tag == "proxy-urltest-out")
        builtin = outbound;
}
for (let outbound in reveal_config.outbounds || [])
    if (outbound.type == "selector" && outbound.tag == "proxy-out")
        reveal_selector = outbound;
for (let outbound in group_name_filter_config.outbounds || [])
    if (outbound.type == "urltest" && outbound.tag == "proxy-urltest-out")
        group_name_builtin = outbound;
if (!imported || imported.url != "https://probe.example/204" || imported.interval != "45s")
    die("generated xray imported URLTest did not preserve subscription params\n");
if (!builtin || length(builtin.outbounds || []) != 2)
    die("built-in URLTest should include two matched xray leaf outbounds\n");
for (let child in builtin.outbounds || [])
    if (child == "Latvia group")
        die("built-in URLTest must not use the xray group tag as a child\n");
if (group_name_builtin)
    die("built-in URLTest must not match subscription URLTest group names as servers\n");
for (let child in builtin.outbounds || [])
    if (substr(child, 0, 5) == "xray-")
        die("built-in URLTest must not use artificial xray child tag prefixes\n");
if (object_or_empty(cache.urltestGroups)["Latvia group"].url != "https://probe.example/204")
    die("section cache is missing imported xray URLTest params\n");
if (length(object_or_empty(cache.urltestGroups)["proxy-urltest-out"].outbounds || []) != 2)
    die("section cache is missing built-in URLTest membership\n");
let candidates = cache.urltestCandidateTags || [];
if (contains(candidates, "Latvia group") || contains(candidates, "proxy-urltest-out"))
    die("section cache URLTest candidates must not include URLTest groups\n");
if (length(candidates) != length(builtin.outbounds || []))
    die("section cache URLTest candidates should include only xray leaf outbounds\n");
for (let child in builtin.outbounds || [])
    if (!contains(candidates, child))
        die("section cache URLTest candidates are missing a matched xray leaf outbound\n");
if (!reveal_selector || length(reveal_selector.outbounds || []) != 4)
    die("xray URLTest children should become visible when subscription hiding is disabled\n");
' "$xray_config" "$xray_config.section-cache/proxy.json" "$xray_reveal_urltest_config" "$xray_group_name_filter_config" || fail "xray generated URLTest behavior"

xray_metadata="$WORK_DIR/xray-ui-outbound-metadata.json"
ucode -L "$FORKOP_LIB" "$CACHE_UC" get-outbound-metadata "$xray_config.section-cache" proxy "$WORK_DIR/missing-outbound-metadata.json" >"$xray_metadata"

ucode -e '
let fs = require("fs");
let metadata = json(fs.readfile(ARGV[0]));
let names = type(metadata.names) == "object" ? metadata.names : {};
if (names["Latvia group"] != null || names["proxy-urltest-out"] != null)
    die("UI outbound metadata must not include URLTest group names\n");
if (length(keys(names)) != 2)
    die("UI outbound metadata should contain only xray leaf outbound names\n");
' "$xray_metadata" || fail "xray UI outbound metadata filtering"

cat >"$WORK_DIR/singbox.json" <<'JSON'
{
  "outbounds": [
    {
      "type": "urltest",
      "tag": "Native Group",
      "outbounds": [ "Native A" ],
      "url": "https://native.example/ping",
      "interval": "1m",
      "tolerance": 80
    },
    {
      "type": "vless",
      "tag": "Native A",
      "server": "native-a.example",
      "server_port": 443,
      "uuid": "00000000-0000-4000-8000-000000000003",
      "tls": {
        "enabled": true,
        "server_name": "native-a.example"
      }
    },
    {
      "type": "vless",
      "tag": "Detour Only",
      "server": "detour.example",
      "server_port": 443,
      "uuid": "00000000-0000-4000-8000-000000000004",
      "tls": {
        "enabled": true,
        "server_name": "detour.example"
      }
    },
    {
      "type": "vless",
      "tag": "Uses Detour",
      "server": "uses-detour.example",
      "server_port": 443,
      "uuid": "00000000-0000-4000-8000-000000000005",
      "detour": "Detour Only",
      "tls": {
        "enabled": true,
        "server_name": "uses-detour.example"
      }
    }
  ]
}
JSON

singbox_normalized="$WORK_DIR/singbox-normalized.json"
normalize_subscription "$WORK_DIR/singbox.json" "$singbox_normalized"

ucode -e '
let fs = require("fs");
let value = json(fs.readfile(ARGV[0]));
let flags = {};
for (let outbound in value.outbounds || [])
    flags[outbound.tag] = {
        allow: outbound.__forkop_allow_group === true,
        hidden: outbound.__forkop_hidden === true
    };
if (!flags["Native Group"].allow)
    die("native sing-box URLTest group was not allowed\n");
if (!flags["Native A"].hidden)
    die("native sing-box URLTest child was not hidden\n");
if (!flags["Detour Only"].hidden)
    die("native sing-box detour-only outbound was not hidden\n");
if (flags["Uses Detour"].hidden)
    die("visible outbound using detour should stay visible\n");
' "$singbox_normalized" || fail "native sing-box normalized URLTest fields"

rm -rf "$WORK_DIR/subscriptions"
prepare_subscription_cache proxy 1 "https://singbox.example/sub" "$singbox_normalized"
cat >"$WORK_DIR/singbox-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_regex": [ "^Native" ],
      "detect_server_country": "country_is",
      "subscription_urls": [ "https://singbox.example/sub" ]
    }
  ]
}
JSON

singbox_config="$WORK_DIR/singbox-config.json"
generate_config "$WORK_DIR/singbox-fixture.json" "$singbox_config"

cat >"$WORK_DIR/singbox-prefix-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_regex": [ "^Provider " ],
      "detect_server_country": "country_is",
      "subscription_urls": [ "https://singbox.example/sub" ],
      "subscription_url_settings": "{\"https://singbox.example/sub\":{\"prefix_nodes\":\"1\",\"node_prefix\":\"Provider\"}}"
    }
  ]
}
JSON

singbox_prefix_config="$WORK_DIR/singbox-prefix-config.json"
generate_config "$WORK_DIR/singbox-prefix-fixture.json" "$singbox_prefix_config"

ucode -e '
let fs = require("fs");
function object_or_empty(value) { return type(value) == "object" ? value : {}; }
function outbound_by_tag(config, tag) {
    for (let outbound in config.outbounds || [])
        if (outbound && outbound.tag == tag)
            return outbound;
    return null;
}
function contains(values, needle) {
    for (let value in values || [])
        if (value == needle)
            return true;
    return false;
}
let config = json(fs.readfile(ARGV[0]));
let cache = json(fs.readfile(ARGV[1]));
let names = object_or_empty(object_or_empty(cache.outboundMetadata).names);
let groups = object_or_empty(cache.urltestGroups);
let imported = outbound_by_tag(config, "Provider Native Group");
let native = outbound_by_tag(config, "Provider Native A");
let detour = outbound_by_tag(config, "Provider Detour Only");
let uses_detour = outbound_by_tag(config, "Provider Uses Detour");
let builtin = outbound_by_tag(config, "proxy-urltest-out");
if (!imported || !native || !detour || !uses_detour)
    die("subscription prefix was not applied to every imported outbound\n");
if (length(imported.outbounds || []) != 1 || imported.outbounds[0] != "Provider Native A")
    die("subscription prefix did not rewrite imported URLTest group membership\n");
if (uses_detour.detour != "Provider Detour Only")
    die("subscription prefix did not rewrite detour references\n");
if (!builtin || length(builtin.outbounds || []) != 3)
    die("prefixed node names did not match the configured URLTest filter\n");
for (let tag in [ "Provider Native A", "Provider Detour Only", "Provider Uses Detour" ])
    if (!contains(builtin.outbounds, tag))
        die("built-in URLTest is missing a prefixed node\n");
if (contains(cache.urltestCandidateTags || [], "Provider Native Group"))
    die("prefixed imported URLTest group must not become a URLTest candidate\n");
if (object_or_empty(groups["Provider Native Group"]).displayName != "Provider Native Group")
    die("prefixed imported URLTest group display name was not retained\n");
if (names["Provider Native A"] != "Provider Native A" ||
    names["Provider Native Group"] != "Provider Native Group")
    die("prefixed outbound metadata names were not retained\n");
if (names["Native A"] != null || names["Native Group"] != null)
    die("unprefixed outbound metadata names must not remain\n");
' "$singbox_prefix_config" "$singbox_prefix_config.section-cache/proxy.json" || fail "subscription node prefix behavior"

cat >"$WORK_DIR/singbox-reveal-urltest-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_regex": [ "^Native" ],
      "detect_server_country": "country_is",
      "subscription_urls": [ "https://singbox.example/sub" ],
      "subscription_url_settings": "{\"https://singbox.example/sub\":{\"hide_urltest_group_outbounds\":\"0\"}}"
    }
  ]
}
JSON

cat >"$WORK_DIR/singbox-reveal-detour-fixture.json" <<'JSON'
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "log_level": "warn"
  },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "urltest_enabled": "1",
      "urltest_check_interval": "3m",
      "urltest_tolerance": "50",
      "urltest_filter_mode": "include",
      "urltest_include_regex": [ "^Native" ],
      "detect_server_country": "country_is",
      "subscription_urls": [ "https://singbox.example/sub" ],
      "subscription_url_settings": "{\"https://singbox.example/sub\":{\"hide_detour_outbounds\":\"0\"}}"
    }
  ]
}
JSON

singbox_reveal_urltest_config="$WORK_DIR/singbox-reveal-urltest-config.json"
singbox_reveal_detour_config="$WORK_DIR/singbox-reveal-detour-config.json"
generate_config "$WORK_DIR/singbox-reveal-urltest-fixture.json" "$singbox_reveal_urltest_config"
generate_config "$WORK_DIR/singbox-reveal-detour-fixture.json" "$singbox_reveal_detour_config"

ucode -e '
let fs = require("fs");
function object_or_empty(value) { return type(value) == "object" ? value : {}; }
let config = json(fs.readfile(ARGV[0]));
let cache = json(fs.readfile(ARGV[1]));
let reveal_urltest_config = json(fs.readfile(ARGV[2]));
let reveal_detour_config = json(fs.readfile(ARGV[3]));
let imported = null;
let builtin = null;
let selector = null;
let reveal_urltest_selector = null;
let reveal_detour_selector = null;
for (let outbound in config.outbounds || []) {
    if (outbound.type == "urltest" && outbound.tag == "Native Group")
        imported = outbound;
    if (outbound.type == "urltest" && outbound.tag == "proxy-urltest-out")
        builtin = outbound;
    if (outbound.type == "selector" && outbound.tag == "proxy-out")
        selector = outbound;
}
for (let outbound in reveal_urltest_config.outbounds || [])
    if (outbound.type == "selector" && outbound.tag == "proxy-out")
        reveal_urltest_selector = outbound;
for (let outbound in reveal_detour_config.outbounds || [])
    if (outbound.type == "selector" && outbound.tag == "proxy-out")
        reveal_detour_selector = outbound;
function contains(values, needle) {
    for (let value in values || [])
        if (value == needle)
            return true;
    return false;
}
if (!imported || imported.url != "https://native.example/ping" || imported.interval != "1m" || imported.tolerance != 80)
    die("generated native URLTest did not preserve subscription params\n");
if (!builtin || length(builtin.outbounds || []) != 1 || builtin.outbounds[0] != "Native A")
    die("built-in URLTest regex filter should expand Native Group to Native A only\n");
for (let tag in selector.outbounds || [])
    if (tag == "Native A")
        die("native URLTest child must not be visible in selector by default\n");
for (let tag in selector.outbounds || [])
    if (tag == "Detour Only")
        die("detour-only outbound must not be visible in selector\n");
if (!reveal_urltest_selector || !contains(reveal_urltest_selector.outbounds, "Native A"))
    die("native URLTest child should be visible when URLTest hiding is disabled\n");
if (contains(reveal_urltest_selector ? reveal_urltest_selector.outbounds : [], "Detour Only"))
    die("detour outbound should stay hidden when only URLTest hiding is disabled\n");
if (contains(reveal_detour_selector ? reveal_detour_selector.outbounds : [], "Native A"))
    die("native URLTest child should stay hidden when only detour hiding is disabled\n");
if (!reveal_detour_selector || !contains(reveal_detour_selector.outbounds, "Detour Only"))
    die("detour outbound should be visible when detour hiding is disabled\n");
if (length(object_or_empty(cache.urltestGroups)["Native Group"].outbounds || []) != 1)
    die("section cache is missing native URLTest membership\n");
let candidates = cache.urltestCandidateTags || [];
if (contains(candidates, "Native Group") || contains(candidates, "proxy-urltest-out"))
    die("section cache native URLTest candidates must not include URLTest groups\n");
if (!contains(candidates, "Native A") || !contains(candidates, "Detour Only"))
    die("section cache native URLTest candidates should include all leaf outbounds, including hidden ones\n");
' "$singbox_config" "$singbox_config.section-cache/proxy.json" "$singbox_reveal_urltest_config" "$singbox_reveal_detour_config" || fail "native sing-box generated URLTest behavior"

cat >"$WORK_DIR/singbox-exclude-group-fixture.json" <<'JSON'
{
  "settings": { ".name": "settings", ".type": "settings", "log_level": "warn" },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "subscription_urls": [ "https://singbox.example/sub" ],
      "subscription_excluded": "[{\"key\":\"sub:Native Group\",\"name\":\"Native Group\"}]"
    }
  ]
}
JSON
singbox_exclude_group_config="$WORK_DIR/singbox-exclude-group-config.json"
generate_config "$WORK_DIR/singbox-exclude-group-fixture.json" "$singbox_exclude_group_config"
ucode -e '
let fs = require("fs");
let config = json(fs.readfile(ARGV[0]));
let selector = null;
for (let outbound in config.outbounds || []) {
    if (outbound.type == "urltest" && outbound.tag == "Native Group")
        die("excluded sing-box URLTest group must not stay in the config\n");
    if (outbound.type == "selector" && outbound.tag == "proxy-out")
        selector = outbound;
}
if (!selector)
    die("selector missing after excluding a URLTest group\n");
function contains(values, needle) {
    for (let value in values || [])
        if (value == needle)
            return true;
    return false;
}
if (contains(selector.outbounds, "Native Group") || contains(selector.outbounds, "Native A"))
    die("excluded URLTest group or its hidden member is still selectable\n");
if (!contains(selector.outbounds, "Uses Detour"))
    die("excluding a URLTest group removed an unrelated server\n");
' "$singbox_exclude_group_config" || fail "sing-box excluded URLTest group"

singbox_metadata="$WORK_DIR/singbox-ui-outbound-metadata.json"
ucode -L "$FORKOP_LIB" "$CACHE_UC" get-outbound-metadata "$singbox_config.section-cache" proxy "$WORK_DIR/missing-outbound-metadata.json" >"$singbox_metadata"

ucode -e '
let fs = require("fs");
let metadata = json(fs.readfile(ARGV[0]));
let names = type(metadata.names) == "object" ? metadata.names : {};
if (names["Native Group"] != null || names["proxy-urltest-out"] != null)
    die("UI outbound metadata must not include native URLTest group names\n");
if (names["Native A"] == null || names["Detour Only"] == null)
    die("UI outbound metadata should include all native leaf outbound names\n");
' "$singbox_metadata" || fail "native UI outbound metadata filtering"

cat >"$WORK_DIR/country-is-fixture.json" <<'JSON'
{
  "settings": { ".name": "settings", ".type": "settings" },
  "section": [
    {
      ".name": "proxy",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "selector_proxy_links": [
        "vless://00000000-0000-4000-8000-000000000001@alpha.example:443?encryption=none&security=tls&sni=alpha.example#Alpha",
        "vless://00000000-0000-4000-8000-000000000002@beta.example:443?encryption=none&security=tls&sni=beta.example#Beta"
      ]
    }
  ],
  "urltest": [
    {
      ".name": "ut_country",
      ".type": "urltest",
      "section": "proxy",
      "name": "Germany",
      "filter_mode": "include",
      "detect_server_country": "country_is",
      "include_countries": [ "DE" ]
    }
  ]
}
JSON
country_is_config="$WORK_DIR/country-is-config.json"
mkdir -p "$country_is_config.section-cache"
cat >"$country_is_config.section-cache/proxy.json" <<'JSON'
{
  "servers": {
    "proxy-1-out": "alpha.example",
    "proxy-2-out": "beta.example"
  },
  "outboundMetadata": {
    "countries": {
      "proxy-1-out": "DE",
      "proxy-2-out": "NL"
    }
  }
}
JSON
generate_config "$WORK_DIR/country-is-fixture.json" "$country_is_config"
ucode -e '
let fs = require("fs");
let config = json(fs.readfile(ARGV[0]));
let urltest = null;
for (let outbound in config.outbounds || [])
    if (outbound && outbound.tag == "proxy-urltest-ut_country-out")
        urltest = outbound;
if (!urltest || length(urltest.outbounds || []) != 1 || urltest.outbounds[0] != "proxy-1-out")
    die("cached country.is metadata was not applied to URLTest filtering\n");
' "$country_is_config" || fail "URLTest country.is cached filtering"

cat >"$WORK_DIR/profiles.json" <<'JSON'
[
  {
    "remarks": "Австрия",
    "burstObservatory": { "pingConfig": { "destination": "https://probe.example/at", "interval": "30s" } },
    "routing": {
      "balancers": [
        { "tag": "EuroDirectPriority", "selector": [ "direct" ] },
        { "tag": "EuroServhostReserve", "selector": [ "serv" ] }
      ]
    },
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "direct-1",
        "settings": { "vnext": [ { "address": "direct.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000011", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "direct.example" } }
      },
      {
        "protocol": "vless",
        "tag": "serv-1",
        "settings": { "vnext": [ { "address": "serv.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000012", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "serv.example" } }
      }
    ]
  },
  {
    "remarks": "Германия",
    "routing": { "balancers": [ { "tag": "de-balancer", "selector": [ "de-node" ] } ] },
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "de-node",
        "settings": { "vnext": [ { "address": "de.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000013", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "de.example" } }
      }
    ]
  },
  {
    "remarks": "Беларусь",
    "routing": { "balancers": [ { "tag": "by-balancer", "selector": [ "direct-1" ] } ] },
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "direct-1",
        "settings": { "vnext": [ { "address": "by.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000014", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "by.example" } }
      }
    ]
  }
]
JSON

profiles_normalized="$WORK_DIR/profiles-normalized.json"
normalize_subscription "$WORK_DIR/profiles.json" "$profiles_normalized"
ucode -e '
let fs = require("fs");
let value = json(fs.readfile(ARGV[0]));
let groups = [];
let hidden = {};
for (let outbound in value.outbounds || []) {
    let tag = outbound.tag || "";
    if (tag == "EuroDirectPriority" || tag == "EuroServhostReserve" || tag == "de-balancer")
        die("internal balancer tag leaked into subscription outbounds: " + tag + "\n");
    if (outbound.type == "urltest")
        push(groups, outbound);
    if (outbound.__forkop_hidden === true)
        hidden[tag] = true;
}
if (length(groups) != 3)
    die("expected one profile group per JSON config\n");
let austria = null;
let germany = null;
let belarus = null;
for (let group in groups) {
    if (group.tag == "Австрия")
        austria = group;
    if (group.tag == "Германия")
        germany = group;
    if (group.tag == "Беларусь")
        belarus = group;
    if (group.__forkop_profile !== true)
        die("profile group was not marked\n");
}
if (!austria || austria.remark != "Австрия" || length(austria.outbounds || []) != 2)
    die("multi-balancer profile was not collapsed to the remarks name\n");
if (!germany || germany.remark != "Германия" || length(germany.outbounds || []) != 1)
    die("single-balancer profile did not keep the remarks name\n");
if (!belarus || length(belarus.outbounds || []) != 1)
    die("duplicate member tag was not kept inside its own profile\n");
if (!hidden["direct-1"] || !hidden["serv-1"] || !hidden["de-node"])
    die("profile members were not hidden\n");
' "$profiles_normalized" || fail "xray profile remarks grouping"

prepare_subscription_cache countries 1 "https://profiles.example/sub" "$profiles_normalized"
cat >"$WORK_DIR/profiles-fixture.json" <<'JSON'
{
  "settings": { ".name": "settings", ".type": "settings", "log_level": "warn" },
  "section": [
    {
      ".name": "countries",
      ".type": "section",
      "enabled": "1",
      "action": "proxy",
      "subscription_urls": [ "https://profiles.example/sub" ]
    }
  ]
}
JSON
profiles_config="$WORK_DIR/profiles-config.json"
generate_config "$WORK_DIR/profiles-fixture.json" "$profiles_config"
ucode -e '
let fs = require("fs");
let config = json(fs.readfile(ARGV[0]));
let cache = json(fs.readfile(ARGV[1]));
let selector = null;
let groups = {};
for (let outbound in config.outbounds || []) {
    if (outbound.__forkop_profile != null)
        die("profile flag leaked into sing-box config\n");
    if (outbound.type == "selector")
        selector = outbound;
    if (outbound.type == "urltest")
        groups[outbound.tag] = outbound;
}
if (!groups["Австрия"] || !groups["Германия"] || !groups["Беларусь"])
    die("sing-box config is missing profile URLTest groups\n");
if (groups["EuroDirectPriority"] || groups["EuroServhostReserve"])
    die("sing-box config kept internal balancer names\n");
if (!selector)
    die("sing-box selector is missing\n");
let seen = {};
for (let child in selector.outbounds || [])
    seen[child] = true;
if (!seen["Австрия"] || !seen["Германия"] || !seen["Беларусь"])
    die("profile groups are not selectable\n");
if (seen["direct-1"] || seen["serv-1"] || seen["de-node"])
    die("hidden profile members are selectable\n");
let cached = cache.urltestGroups || {};
if (cached["Австрия"].profile !== true || cached["Германия"].profile !== true || cached["Беларусь"].profile !== true)
    die("section cache did not mark profile groups\n");
' "$profiles_config" "$profiles_config.section-cache/countries.json" || fail "sing-box profile group generation"

cat >"$WORK_DIR/profiles-section.json" <<'JSON'
{
  ".name": "countries",
  "subscription_urls": [ "https://profiles.example/sub" ]
}
JSON
xray_profiles="$WORK_DIR/xray-profiles.json"
TMP_SUBSCRIPTION_FOLDER="$WORK_DIR/subscriptions" \
  ucode -L "$FORKOP_LIB" "$FORKOP_LIB/xray/generator.uc" render-subscription \
    "$WORK_DIR/profiles-section.json" >"$xray_profiles"
ucode -e '
let fs = require("fs");
let rendered = json(fs.readfile(ARGV[0]));
let names = {};
for (let node in rendered.nodes || []) {
    names[node.name] = node.protocol;
    if (node.name == "direct-1" || node.name == "serv-1" || node.name == "EuroDirectPriority" || node.name == "EuroServhostReserve")
        die("xray dashboard kept an internal subscription name: " + node.name + "\n");
}
if (names["Австрия"] != "URLTest" || names["Германия"] != "URLTest" || names["Беларусь"] != "URLTest")
    die("xray dashboard is missing profile cards\n");
let profiles = {};
for (let node in rendered.nodes || [])
    profiles[node.name] = node;
if (profiles["Австрия"].groupProtocol != "vless" || profiles["Австрия"].groupNetwork != "tcp" || profiles["Австрия"].groupSecurity != "tls")
    die("uniform profile did not keep the shared connection badges\n");
if (profiles["Германия"].groupProtocol != "vless" || profiles["Беларусь"].groupProtocol != "vless")
    die("single-node profile did not keep its connection badges\n");
let outbound_tags = [];
for (let tag in rendered.hidden || [])
    push(outbound_tags, tag);
for (let node in rendered.nodes || [])
    push(outbound_tags, node.tag);
if (length(rendered.hidden || []) != 4)
    die("xray did not keep profile members for the balancer\n");
for (let tag in rendered.hidden || [])
    if (substr(tag, 0, 4) != "_fp.")
        die("xray profile member tag is not selector-safe: " + tag + "\n");
if (length(rendered.balancers || []) != 3)
    die("xray did not build one balancer per profile\n");
for (let balancer in rendered.balancers || []) {
    if (!balancer.strategy || balancer.strategy.type != "leastPing" || length(balancer.selector || []) == 0)
        die("xray profile balancer is incomplete\n");
    for (let selector in balancer.selector || []) {
        let hits = 0;
        for (let tag in outbound_tags)
            if (tag == selector || substr(tag, 0, length(selector)) == selector)
                hits++;
        if (hits != 1)
            die("xray balancer selector " + selector + " matches " + hits + " outbounds\n");
    }
}
' "$xray_profiles" || fail "xray profile group generation"

cat >"$WORK_DIR/profiles-download-section.json" <<'JSON'
{
  ".name": "countries",
  "profile_groups": "0",
  "subscription_urls": [ "https://profiles.example/sub" ]
}
JSON
xray_download="$WORK_DIR/xray-download-profiles.json"
TMP_SUBSCRIPTION_FOLDER="$WORK_DIR/subscriptions" \
  ucode -L "$FORKOP_LIB" "$FORKOP_LIB/xray/generator.uc" render-subscription \
    "$WORK_DIR/profiles-download-section.json" >"$xray_download"
ucode -e '
let fs = require("fs");
let rendered = json(fs.readfile(ARGV[0]));
if (length(rendered.balancers || []) != 0)
    die("download import built a profile balancer\n");
let names = {};
for (let node in rendered.nodes || []) {
    names[node.name] = node.protocol;
    if (node.protocol == "URLTest")
        die("download import kept a profile card\n");
}
if (!names["direct-1"] || !names["serv-1"] || !names["de-node"])
    die("download import dropped real subscription servers\n");
' "$xray_download" || fail "xray download import keeps leaf servers"

cat >"$WORK_DIR/order.json" <<'JSON'
[
  {
    "remarks": "Россия",
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "ru-node",
        "settings": { "vnext": [ { "address": "ru.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000021", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "ru.example" } }
      }
    ]
  },
  {
    "remarks": "Австрия",
    "routing": { "balancers": [ { "tag": "at-balancer", "selector": [ "at-node" ] } ] },
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "at-node",
        "settings": { "vnext": [ { "address": "at.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000022", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "at.example" } }
      }
    ]
  },
  {
    "remarks": "Спутник-1",
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "sat-node",
        "settings": { "vnext": [ { "address": "sat.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000023", "encryption": "none" } ] } ] },
        "streamSettings": { "security": "tls", "tlsSettings": { "serverName": "sat.example" } }
      }
    ]
  }
]
JSON
order_normalized="$WORK_DIR/order-normalized.json"
normalize_subscription "$WORK_DIR/order.json" "$order_normalized"
prepare_subscription_cache order 1 "https://order.example/sub" "$order_normalized"
cat >"$WORK_DIR/order-section.json" <<'JSON'
{
  ".name": "order",
  "subscription_urls": [ "https://order.example/sub" ]
}
JSON
xray_order="$WORK_DIR/xray-order.json"
TMP_SUBSCRIPTION_FOLDER="$WORK_DIR/subscriptions" \
  ucode -L "$FORKOP_LIB" "$FORKOP_LIB/xray/generator.uc" render-subscription \
    "$WORK_DIR/order-section.json" >"$xray_order"
ucode -e '
let fs = require("fs");
let rendered = json(fs.readfile(ARGV[0]));
let names = [];
for (let node in rendered.nodes || [])
    push(names, node.name);
if (join(" ", names) != "Россия Австрия Спутник-1")
    die("xray dashboard order is not the subscription order: " + join(" ", names) + "\n");
' "$xray_order" || fail "xray subscription order matches sing-box"

cat >"$WORK_DIR/mixed.json" <<'JSON'
[
  {
    "remarks": "Смешанная",
    "routing": { "balancers": [ { "tag": "mix", "selector": [ "mix-" ] } ] },
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "mix-a",
        "settings": { "vnext": [ { "address": "a.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000031", "encryption": "none" } ] } ] },
        "streamSettings": { "network": "xhttp", "security": "tls", "tlsSettings": { "serverName": "a.example" } }
      },
      {
        "protocol": "vless",
        "tag": "mix-b",
        "settings": { "vnext": [ { "address": "b.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000032", "encryption": "none" } ] } ] },
        "streamSettings": { "network": "tcp", "security": "reality", "realitySettings": { "serverName": "b.example" } }
      }
    ]
  },
  {
    "remarks": "Одинаковая",
    "routing": { "balancers": [ { "tag": "same", "selector": [ "same-" ] } ] },
    "outbounds": [
      {
        "protocol": "vless",
        "tag": "same-a",
        "settings": { "vnext": [ { "address": "c.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000033", "encryption": "none" } ] } ] },
        "streamSettings": { "network": "xhttp", "security": "tls", "tlsSettings": { "serverName": "c.example" } }
      },
      {
        "protocol": "vless",
        "tag": "same-b",
        "settings": { "vnext": [ { "address": "d.example", "port": 443, "users": [ { "id": "00000000-0000-4000-8000-000000000034", "encryption": "none" } ] } ] },
        "streamSettings": { "network": "xhttp", "security": "tls", "tlsSettings": { "serverName": "d.example" } }
      }
    ]
  }
]
JSON
mixed_normalized="$WORK_DIR/mixed-normalized.json"
normalize_subscription "$WORK_DIR/mixed.json" "$mixed_normalized"
prepare_subscription_cache mixed 1 "https://mixed.example/sub" "$mixed_normalized"
cat >"$WORK_DIR/mixed-section.json" <<'JSON'
{
  ".name": "mixed",
  "subscription_urls": [ "https://mixed.example/sub" ]
}
JSON
xray_mixed="$WORK_DIR/xray-mixed.json"
TMP_SUBSCRIPTION_FOLDER="$WORK_DIR/subscriptions" \
  ucode -L "$FORKOP_LIB" "$FORKOP_LIB/xray/generator.uc" render-subscription \
    "$WORK_DIR/mixed-section.json" >"$xray_mixed"
ucode -e '
let fs = require("fs");
let rendered = json(fs.readfile(ARGV[0]));
let profiles = {};
for (let node in rendered.nodes || [])
    profiles[node.name] = node;
if (profiles["Смешанная"].protocol != "URLTest" || profiles["Смешанная"].groupProtocol != "")
    die("mixed profile should stay URLTest only\n");
if (profiles["Одинаковая"].groupProtocol != "vless" || profiles["Одинаковая"].groupNetwork != "xhttp" || profiles["Одинаковая"].groupSecurity != "tls")
    die("uniform xhttp profile lost its connection badges: " + sprintf("%J", profiles["Одинаковая"]) + "\n");
let same_members = profiles["Одинаковая"].urlTestMembers;
let mixed_members = profiles["Смешанная"].urlTestMembers;
if (type(same_members) != "array" || length(same_members) != 2 || type(mixed_members) != "array" || length(mixed_members) != 2)
    die("xray profile is missing its member list\n");
for (let member in same_members) {
    let link = "" + (member.link || "");
    let name = "" + (member.name || "");
    if (member.type != "vless" || match(link, /^vless:\/\//) == null || name == "")
        die("xray profile member is not copyable: " + sprintf("%J", member) + "\n");
}
if (profiles["Россия"] && type(profiles["Россия"].urlTestMembers) == "array")
    die("plain server must not look like a URLTest group\n");
if (substr("" + (profiles["Одинаковая"].urlTestBalancer || ""), 0, 4) != "_bg_")
    die("xray profile group has no balancer for observatory selection\n");
' "$xray_mixed" || fail "xray profile connection badges"

observatory_body="$WORK_DIR/observatory.grpc"
balancer_text="$WORK_DIR/balancer.txt"
ucode -e '
let fs = require("fs");
function put(bytes, value) { push(bytes, value); }
function varint(bytes, value) {
    value = int(value);
    while (value > 127) {
        put(bytes, (value % 128) + 128);
        value = int(value / 128);
    }
    put(bytes, value);
}
function add_varint_field(bytes, field, value) {
    varint(bytes, field * 8);
    varint(bytes, value);
}
function add_string_field(bytes, field, text) {
    varint(bytes, field * 8 + 2);
    varint(bytes, length(text));
    for (let i = 0; i < length(text); i++)
        put(bytes, ord(substr(text, i, 1)));
}
function add_status(body, status) {
    varint(body, 10);
    varint(body, length(status));
    for (let byte in status)
        put(body, byte);
}
let alive = [];
add_varint_field(alive, 1, 1);
add_varint_field(alive, 2, 120);
add_string_field(alive, 3, "timeout");
add_string_field(alive, 4, "node a");
add_varint_field(alive, 5, 1700000000);
let dead = [];
add_varint_field(dead, 1, 0);
add_varint_field(dead, 2, 50);
add_string_field(dead, 4, "node b");
let message = [];
add_status(message, alive);
add_status(message, dead);
let body = [0, int(length(message) / 16777216) % 256, int(length(message) / 65536) % 256, int(length(message) / 256) % 256, length(message) % 256];
for (let byte in message)
    put(body, byte);
let raw = "";
for (let byte in body)
    raw += chr(byte);
fs.writefile(ARGV[0], raw);
' "$observatory_body"
printf '%s\n' '  - Selecting Override:' '    1   pinned node' '  - Selects:' '    1   other node' >"$balancer_text"
ucode -L "$FORKOP_LIB" "$FORKOP_LIB/xray/runtime.uc" parse-observatory "$observatory_body" >"$WORK_DIR/observatory.json"
ucode -L "$FORKOP_LIB" "$FORKOP_LIB/xray/runtime.uc" parse-balancer "$balancer_text" >"$WORK_DIR/balancer.json"
ucode -e '
let fs = require("fs");
let status = json(fs.readfile(ARGV[0]));
let alive = status["node a"];
let dead = status["node b"];
if (!alive || alive.alive != true || alive.delay != 120)
    die("observatory status was not decoded: " + fs.readfile(ARGV[0]));
if (!dead || dead.alive == true || dead.delay != 50)
    die("dead observatory status was not decoded: " + fs.readfile(ARGV[0]));
let selected = json(fs.readfile(ARGV[1]));
if (selected.selected != "pinned node")
    die("balancer selection was not decoded: " + fs.readfile(ARGV[1]));
' "$WORK_DIR/observatory.json" "$WORK_DIR/balancer.json" || fail "xray observatory status decoding"

printf 'URLTest group checks passed\n'

ucode -L "$FORKOP_LIB" -e '
let subscription = require("singbox.subscription");
let state = subscription.new_section_state("transport");
subscription.remember_outbound_metadata(state, "hy", "Hysteria", { type: "hysteria2", server: "a.example" });
subscription.remember_outbound_metadata(state, "tuic", "TUIC", { type: "tuic", server: "b.example" });
subscription.remember_outbound_metadata(state, "vless", "VLESS", { type: "vless", server: "c.example" });
subscription.remember_outbound_metadata(state, "ws", "WS", { type: "vless", transport: { type: "ws" }, server: "d.example" });
let transports = state.outboundMetadata.transports;
if (transports.hy != "quic" || transports.tuic != "quic")
    die("quic protocols were stored as " + transports.hy + " / " + transports.tuic + "\n");
if (transports.vless != "tcp" || transports.ws != "ws")
    die("ordinary transports changed: " + transports.vless + " / " + transports.ws + "\n");
' || fail "default transport for hysteria2 and tuic"
