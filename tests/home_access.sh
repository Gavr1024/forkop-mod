#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$ROOT_DIR/forkop/files/usr/lib"
GEN="$LIB/xray/generator.uc"
SING="$LIB/singbox/generator.uc"
RUNTIME="$LIB/xray/runtime.uc"
VALIDATOR="$LIB/config/validator.uc"
STATE_UC="$LIB/service/state.uc"
WORK_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

LINK='vless://00000000-0000-4000-8000-000000000001@203.0.113.8:443?encryption=none&security=tls&sni=alpha.example&type=tcp#take'
WEB='vless://00000000-0000-4000-8000-000000000004@203.0.113.9:443?encryption=none&security=tls&sni=beta.example&type=tcp#web'
VISION='vless://00000000-0000-4000-8000-000000000002@203.0.113.8:443?encryption=none&security=tls&flow=xtls-rprx-vision&sni=alpha.example&type=tcp#vision'
PLAIN='vless://00000000-0000-4000-8000-000000000003@203.0.113.8:443?encryption=none&type=tcp#plain'

awk '
  /^function nft_install_home_sniff_tproxy\(/ { home = NR }
  /^function nft_install_xray_fakeip_tproxy\(/ { fake = NR }
  END { if (home == 0 || fake == 0 || home > fake) exit 1 }
' "$LIB/nft/apply.uc" ||
  fail "home TPROXY install must be defined before the FakeIP installer calls it"

write_state() {
  local engine="$1"
  local extra="$2"
  cat >"$WORK_DIR/state" <<EOF
forkop.settings=settings
forkop.settings.routing_engine=$engine
forkop.settings.dns_server=77.88.8.8
forkop.settings.bootstrap_dns_server=77.88.8.8
$extra
forkop.take=section
forkop.take.enabled=1
forkop.take.action=connection
forkop.take.proxy_core=xray
forkop.take.selector_proxy_links=$LINK
forkop.home=section
forkop.home.enabled=1
forkop.home.action=home_access
forkop.home.home_access_link=$LINK
forkop.home.home_access_domain=home.lan
forkop.home.home_access_exit=lan
forkop.web=section
forkop.web.enabled=1
forkop.web.action=home_access
forkop.web.home_access_link=$WEB
forkop.web.home_access_domain=web.lan
forkop.web.home_access_exit=all
forkop.vision=section
forkop.vision.enabled=1
forkop.vision.action=home_access
forkop.vision.home_access_link=$VISION
forkop.vision.home_access_domain=vision.lan
forkop.vision.home_access_exit=lan
forkop.again=section
forkop.again.enabled=1
forkop.again.action=home_access
forkop.again.home_access_link=$LINK
forkop.again.home_access_domain=home.lan
forkop.plain=section
forkop.plain.enabled=1
forkop.plain.action=home_access
forkop.plain.home_access_link=$PLAIN
forkop.plain.home_access_domain=plain.lan
forkop.clash=section
forkop.clash.enabled=1
forkop.clash.action=home_access
forkop.clash.home_access_link=$LINK
forkop.clash.home_access_domain=home-clash
EOF
}

generate() {
  local name="$1"
  mkdir -p "$WORK_DIR/run-$name"
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state" \
  XRAY_CONFIG="$WORK_DIR/run-$name/xray.json" \
  XRAY_PORTS_FILE="$WORK_DIR/run-$name/ports.json" \
  XRAY_CASCADE_FILE="$WORK_DIR/run-$name/cascade.json" \
  XRAY_NODES_FILE="$WORK_DIR/run-$name/nodes.json" \
  XRAY_STATE_DIR="$WORK_DIR/run-$name/xray" \
  FORKOP_RUNTIME_STATE_DIR="$WORK_DIR/run-$name" \
    ucode -L "$LIB" "$GEN" generate-config \
      "$WORK_DIR/run-$name/xray.json" "$WORK_DIR/run-$name/ports.json" \
      >"$WORK_DIR/run-$name/stdout" 2>"$WORK_DIR/run-$name/stderr" || {
        cat "$WORK_DIR/run-$name/stderr" >&2
        fail "xray generate-config failed ($name)"
      }
}

generate_sing() {
  local name="$1"
  mkdir -p "$WORK_DIR/run-$name/xray"
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state" \
  XRAY_CONFIG="$WORK_DIR/run-$name/xray.json" \
  XRAY_PORTS_FILE="$WORK_DIR/run-$name/ports.json" \
  XRAY_CASCADE_FILE="$WORK_DIR/run-$name/cascade.json" \
  XRAY_NODES_FILE="$WORK_DIR/run-$name/nodes.json" \
  XRAY_STATE_DIR="$WORK_DIR/run-$name/xray" \
  FORKOP_RUNTIME_STATE_DIR="$WORK_DIR/run-$name" \
    ucode -L "$LIB" "$GEN" generate-config \
      "$WORK_DIR/run-$name/xray.json" "$WORK_DIR/run-$name/ports.json" \
      >"$WORK_DIR/run-$name/xray-stdout" 2>"$WORK_DIR/run-$name/xray-stderr" || {
        cat "$WORK_DIR/run-$name/xray-stderr" >&2
        fail "xray generate-config failed ($name)"
      }
  FORKOP_UCI_STATE_FILE="$WORK_DIR/state" \
  XRAY_PORTS_FILE="$WORK_DIR/run-$name/ports.json" \
  XRAY_NODES_FILE="$WORK_DIR/run-$name/nodes.json" \
  FORKOP_RUNTIME_STATE_DIR="$WORK_DIR/run-$name" \
    ucode -L "$LIB" "$SING" generate-config \
      "$WORK_DIR/run-$name/singbox.json" \
      >"$WORK_DIR/run-$name/stdout" 2>"$WORK_DIR/run-$name/stderr" || {
        cat "$WORK_DIR/run-$name/stderr" >&2
        fail "sing-box generate-config failed ($name)"
      }
}

assert_config() {
  local name="$1"
  local strategy="$2"
  local iface="$3"
  node - "$WORK_DIR/run-$name/xray.json" "$WORK_DIR/run-$name/ports.json" "$WORK_DIR/run-$name/nodes.json" "$strategy" "$iface" <<'JS'
const fs = require("fs");
const config = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const ports = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
const nodes = JSON.parse(fs.readFileSync(process.argv[4], "utf8"));
const strategy = process.argv[5];
const iface = process.argv[6];
const fail = (message) => { throw new Error(message); };
if (config.reverse)
  fail("top-level reverse must not be written");
const rules = (config.routing && config.routing.rules) || [];
const tagged = (domain) => (config.outbounds || []).find((item) => item.settings && item.settings.reverse && item.settings.reverse.tag === domain);
const inboundRules = (tag) => rules.filter((rule) => Array.isArray(rule.inboundTag) && rule.inboundTag.includes(tag));
const home = tagged("home.lan");
const web = tagged("web.lan");
const vision = tagged("vision.lan");
if (!home || !web || !vision)
  fail("missing reverse outbound");
if (home.protocol !== "vless" || web.protocol !== "vless" || vision.protocol !== "vless")
  fail("home access outbound must be vless");
for (const outbound of [home, web, vision]) {
  if (outbound.streamSettings.sockopt.dialerProxy)
    fail("home channel must stay direct unless cascade is enabled");
  if (outbound.mux)
    fail("reverse outbound must not enable mux");
  const sock = outbound.streamSettings && outbound.streamSettings.sockopt;
  if (!sock || sock.mark !== 134217728)
    fail("tunnel must keep the outbound mark");
  if (!sock || sock.domainStrategy !== strategy)
    fail("tunnel domainStrategy " + (sock && sock.domainStrategy) + " != " + strategy);
  if (iface && (!sock || sock.interface !== iface))
    fail("tunnel must use the output interface");
}
if (home.settings.flow || web.settings.flow)
  fail("plain links must not gain a flow");
if (vision.settings.flow !== "xtls-rprx-vision")
  fail("vision flow must be kept");
const homeRules = inboundRules("home.lan");
const webRules = inboundRules("web.lan");
const visionRules = inboundRules("vision.lan");
if (homeRules.length !== 2 || visionRules.length !== 2)
  fail("lan exit needs a private rule and a block rule");
if (!homeRules[0].ip || !homeRules[0].ip.includes("10.0.0.0/8") || !homeRules[0].ip.includes("fc00::/7") || !homeRules[0].ip.includes("192.168.0.0/16"))
  fail("lan rule must keep private ranges");
const exitOf = (rule) => (config.outbounds || []).find((item) => item.tag === rule.outboundTag);
const assertExit = (rule, mode, mark) => {
  const exit = exitOf(rule);
  if (!exit || exit.protocol !== "freedom")
    fail("home traffic must leave through its own direct outbound");
  if (exit.tag === "direct" || exit.tag === "block")
    fail("home traffic must not use the shared direct outbound");
  const sock = exit.streamSettings && exit.streamSettings.sockopt;
  if (!sock || sock.mark !== mark)
    fail("home exit mark " + (sock && sock.mark) + " != " + mark);
  if (sock.interface || sock.domainStrategy)
    fail("home exit must not be pinned to the WAN interface or a DNS strategy");
  const firewall = (exit.settings && (exit.settings.finalRules || exit.settings.firewall)) || [];
  const legacy = exit.settings && exit.settings.finalRules;
  if (!Array.isArray(firewall) || !firewall.some((item) => item.action === "allow") || !Array.isArray(legacy))
    fail("home exit must allow reverse traffic in finalRules, which Xray 26.11 reads");
  const allow = firewall.find((item) => item.action === "allow");
  if (mode === "lan") {
    if (!allow.ip || !allow.ip.includes("192.168.0.0/16") || !allow.ip.includes("10.0.0.0/8"))
      fail("lan exit must allow private addresses");
  } else if (allow.ip || allow.port || allow.network) {
    fail("all-exit must allow every target");
  }
};
if (homeRules[0].outboundTag === "direct")
  fail("private addresses must not use the shared direct outbound");
assertExit(homeRules[0], "lan", 134217728);
assertExit(visionRules[0], "lan", 134217728);
if (homeRules[1].domain || homeRules[1].ip || homeRules[1].outboundTag !== "block")
  fail("other lan traffic must be blocked");
if (webRules.length !== 2 && webRules.length !== 3)
  fail("all-exit needs a private rule and an internet rule");
assertExit(webRules[0], "lan", 134217728);
if (!webRules[0].ip || !webRules[0].ip.includes("192.168.0.0/16"))
  fail("all-exit must keep home addresses on the LAN outbound");
let internetRule = webRules[1];
if (webRules.length === 3) {
  const dnsRule = webRules[1];
  if (String(dnsRule.port) !== "53" || dnsRule.network !== "tcp,udp" || dnsRule.outboundTag !== "dns-out")
    fail("phone DNS must be answered by the Xray DNS outbound");
  if (dnsRule.domain || dnsRule.ip)
    fail("phone DNS rule must not filter by name");
  internetRule = webRules[2];
}
if (internetRule.domain || internetRule.ip)
  fail("all-exit internet rule must not filter destinations");
assertExit(internetRule, "all", 128);
const sniff = (config.inbounds || []).find((item) => item.tag === "home-tproxy-in");
const sniff6 = (config.inbounds || []).find((item) => item.tag === "home-tproxy6-in");
if (webRules.length === 3) {
  if (!sniff || !sniff6 || sniff.port !== 1606 || sniff6.port !== 1606)
    fail("phone traffic must be sniffed on its own TPROXY port");
  const sniffing = sniff.sniffing || {};
  if (sniffing.routeOnly !== true || !Array.isArray(sniffing.destOverride) ||
      !sniffing.destOverride.includes("tls") || !sniffing.destOverride.includes("fakedns"))
    fail("home TPROXY must sniff SNI without replacing a real address");
  const sniffRules = inboundRules("home-tproxy-in");
  const directRule = sniffRules[sniffRules.length - 1];
  if (!directRule || directRule.domain || directRule.ip)
    fail("unmatched phone traffic needs a final direct rule");
  assertExit(directRule, "all", 134217728);
  if (!String(directRule.outboundTag || "").includes("-direct"))
    fail("unmatched phone traffic must not use the shared direct outbound");
  if (sniffRules.some((rule) => rule.outboundTag === "block" && Array.isArray(rule.ip) &&
      rule.ip.includes("198.18.0.0/15")))
    fail("the FakeIP sink must not be copied onto the phone");
} else if (sniff) {
  fail("home TPROXY belongs to the Xray plane only");
}
if (webRules.some((rule) => rule.outboundTag === "block"))
  fail("all-exit must not blackhole");
for (const rule of rules) {
  const tags = Array.isArray(rule.inboundTag) ? rule.inboundTag : [];
  if ((tags.includes("home.lan") || tags.includes("web.lan") || tags.includes("vision.lan")) && tags.length !== 1)
    fail("home rules must not share an inbound with other traffic");
  if ((tags.includes("home.lan") || tags.includes("web.lan") || tags.includes("vision.lan")) &&
      Array.isArray(rule.domain) && rule.domain.some((item) => String(item).indexOf("full:") === 0))
    fail("the old control domain rule must not be written");
}
const text = JSON.stringify(config);
if (text.includes("plain.lan") || text.includes("home-clash"))
  fail("plaintext links and a colliding channel name must be skipped");
if (text.includes("00000000-0000-4000-8000-000000000003"))
  fail("skipped links must not become outbounds");
if (!text.includes("00000000-0000-4000-8000-000000000002"))
  fail("vision link must become an outbound");
for (const inbound of config.inbounds || []) {
  const tag = String(inbound.tag || "");
  if (tag.startsWith("bridge-") || tag === "home" || tag === "web")
    fail("home access must not open a local inbound");
}
for (const name of ["home", "web", "vision", "plain", "again"]) {
  if (Object.prototype.hasOwnProperty.call(ports, name))
    fail(name + " must not get a listen port");
}
for (const name of ["home", "web", "vision"]) {
  const list = nodes[name] || [];
  if (list.length !== 1 || list[0].port)
    fail(name + " node must not advertise a listen port");
  if (list[0].source !== "home")
    fail(name + " node must be marked home");
}
if (!config.stats || !config.api || !String(config.api.listen || "").includes("10085"))
  fail("home access must enable the stats API");
JS
}

write_state sing-box ""
generate sidecar
assert_config sidecar UseIPv4v6 ""

write_state xray "$(printf '%s\n' \
  'forkop.settings.enable_output_network_interface=1' \
  'forkop.settings.output_network_interface=wan')"
generate primary
assert_config primary AsIs wan

write_state xray "$(printf '%s\n' \
  'forkop.blocked=section' \
  'forkop.blocked.enabled=1' \
  'forkop.blocked.action=block' \
  'forkop.blocked.ip_cidr=203.0.113.50/32' \
  'forkop.onlytv=section' \
  'forkop.onlytv.enabled=1' \
  'forkop.onlytv.action=block' \
  'forkop.onlytv.domain_suffix_text=only-tv.example' \
  'forkop.onlytv.source_ip_cidr=192.168.1.40/32' \
  'forkop.shared=section' \
  'forkop.shared.enabled=1' \
  'forkop.shared.action=block' \
  'forkop.shared.domain_suffix_text=shared.example' \
  'forkop.special=section' \
  'forkop.special.enabled=1' \
  'forkop.special.action=bypass' \
  'forkop.special.domain_suffix_text=shared.example' \
  'forkop.special.source_ip_cidr=192.168.1.41/32' \
  'forkop.whole=section' \
  'forkop.whole.enabled=1' \
  'forkop.whole.action=block' \
  'forkop.whole.fully_routed_ips=192.168.1.50/32' \
  'forkop.later=section' \
  'forkop.later.enabled=1' \
  'forkop.later.action=block' \
  'forkop.later.domain_suffix_text=later.example')"
generate phonepolicy
node - "$WORK_DIR/run-phonepolicy/xray.json" <<'JS'
const fs = require("fs");
const config = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const fail = (message) => { throw new Error(message); };
const rules = (config.routing && config.routing.rules) || [];
const phone = rules.filter((rule) => Array.isArray(rule.inboundTag) && rule.inboundTag.includes("home-tproxy-in"));
const hit = (rule, name) => Array.isArray(rule.domain) && rule.domain.some((item) => String(item).includes(name)) ||
  Array.isArray(rule.ip) && rule.ip.includes(name);
if (!phone.some((rule) => rule.outboundTag === "block" && hit(rule, "203.0.113.50/32") && !rule.source))
  fail("an IP block must apply to the phone");
if (!phone.some((rule) => rule.outboundTag === "block" && hit(rule, "only-tv.example") && !rule.source))
  fail("a device-only section must apply to the phone without the LAN address");
const shared = phone.filter((rule) => hit(rule, "shared.example"));
if (shared.length !== 1 || shared[0].outboundTag !== "block")
  fail("a device exception must not replace the general section on the phone");
if (phone.some((rule) => rule.outboundTag === "block" && Array.isArray(rule.ip) && rule.ip.includes("198.18.0.0/15")))
  fail("the FakeIP sink must stay off the phone");
const open = phone.filter((rule) => !rule.domain && !rule.ip && !rule.port && !rule.network && !rule.protocol && !rule.source);
if (open.length !== 1 || String(open[0].outboundTag || "").indexOf("home-exit-") !== 0)
  fail("a device-wide route must not cover the phone");
if (!phone.some((rule) => hit(rule, "later.example") && rule.outboundTag === "block"))
  fail("a later section must still reach the phone");
JS

write_state sing-box "$(printf '%s\n' \
  'forkop.blocked=section' \
  'forkop.blocked.enabled=1' \
  'forkop.blocked.action=block' \
  'forkop.blocked.ip_cidr=203.0.113.50/32' \
  'forkop.onlytv=section' \
  'forkop.onlytv.enabled=1' \
  'forkop.onlytv.action=block' \
  'forkop.onlytv.domain_suffix_text=only-tv.example' \
  'forkop.onlytv.source_ip_cidr=192.168.1.40/32' \
  'forkop.shared=section' \
  'forkop.shared.enabled=1' \
  'forkop.shared.action=block' \
  'forkop.shared.domain_suffix_text=shared.example' \
  'forkop.special=section' \
  'forkop.special.enabled=1' \
  'forkop.special.action=bypass' \
  'forkop.special.domain_suffix_text=shared.example' \
  'forkop.special.source_ip_cidr=192.168.1.41/32' \
  'forkop.whole=section' \
  'forkop.whole.enabled=1' \
  'forkop.whole.action=block' \
  'forkop.whole.fully_routed_ips=192.168.1.50/32' \
  'forkop.later=section' \
  'forkop.later.enabled=1' \
  'forkop.later.action=block' \
  'forkop.later.domain_suffix_text=later.example')"
generate_sing phonebox
node - "$WORK_DIR/run-phonebox/singbox.json" <<'JS'
const fs = require("fs");
const config = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const fail = (message) => { throw new Error(message); };
const rules = (config.route && config.route.rules) || [];
const phone = rules.filter((rule) => {
  const inbound = rule.inbound;
  const tags = Array.isArray(inbound) ? inbound : inbound ? [inbound] : [];
  if (tags.includes("home-tproxy-in"))
    return true;
  return Array.isArray(rule.rules) && rule.rules.some((item) => {
    const nested = item && item.inbound;
    const nestedTags = Array.isArray(nested) ? nested : nested ? [nested] : [];
    return nestedTags.includes("home-tproxy-in");
  });
});
const textOf = (rule) => JSON.stringify(rule);
if (!phone.some((rule) => rule.action === "reject" && textOf(rule).includes("203.0.113.50/32") && !textOf(rule).includes("source_ip_cidr")))
  fail("an IP block must apply to the phone on sing-box");
if (!phone.some((rule) => rule.action === "reject" && textOf(rule).includes("only-tv.example") && !textOf(rule).includes("source_ip_cidr")))
  fail("a device-only section must apply to the phone on sing-box");
const shared = phone.filter((rule) => textOf(rule).includes("shared.example"));
if (shared.length !== 1 || shared[0].action !== "reject")
  fail("a device exception must not replace the general section on sing-box");
const open = phone.filter((rule) => rule.action !== "sniff" && !textOf(rule).includes("domain") && !textOf(rule).includes("ip_cidr") && !textOf(rule).includes("port"));
if (open.length !== 1 || open[0].outbound !== "direct-out")
  fail("a device-wide route must not cover the phone on sing-box");
if (!phone.some((rule) => textOf(rule).includes("later.example") && rule.action === "reject"))
  fail("a later section must still reach the phone on sing-box");
const sniff = rules.find((rule) => rule.action === "sniff");
if (!sniff || !Array.isArray(sniff.inbound) || !sniff.inbound.includes("home-tproxy-in"))
  fail("sing-box must sniff the phone inbound");
const listeners = (config.inbounds || []).filter((item) => item.tag === "home-tproxy-in" || item.tag === "home-tproxy6-in");
const ipv6off = fs.readFileSync("/proc/sys/net/ipv6/conf/all/disable_ipv6", "utf8").trim() === "1";
const ipv6on = !ipv6off && fs.existsSync("/proc/net/if_inet6");
if (listeners.length !== 1 || listeners[0].type !== "redirect" || listeners[0].listen_port !== 1606 || listeners[0].tag !== "home-tproxy-in")
  fail("sing-box must accept redirected phone traffic on one socket at 1606");
if (listeners[0].listen !== (ipv6on ? "::" : "0.0.0.0"))
  fail("sing-box home listen must be :: when IPv6 is on, otherwise 0.0.0.0");
if ((config.inbounds || []).some((item) => item.listen_port === 1606 && item !== listeners[0]))
  fail("sing-box must not bind 1606 twice");
JS

write_state xray "$(printf '%s\n' \
  'forkop.hop=section' \
  'forkop.hop.enabled=1' \
  'forkop.hop.action=connection' \
  'forkop.hop.proxy_core=sing-box' \
  "forkop.hop.selector_proxy_links=$LINK" \
  'forkop.home.home_access_detour_enabled=1' \
  'forkop.home.home_access_detour_section=take' \
  'forkop.web.home_access_detour_enabled=1' \
  'forkop.web.home_access_detour_section=hop')"
generate cascade
node - "$WORK_DIR/run-cascade/xray.json" "$WORK_DIR/run-cascade/cascade.json" <<'JS'
const fs = require("fs");
const config = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const cascade = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
const fail = (message) => { throw new Error(message); };
const byTag = (tag) => (config.outbounds || []).find((item) => item.tag === tag);
const tagged = (domain) => (config.outbounds || []).find((item) => item.settings && item.settings.reverse && item.settings.reverse.tag === domain);
const home = tagged("home.lan");
const web = tagged("web.lan");
const vision = tagged("vision.lan");
if (!home || !web || !vision)
  fail("missing reverse outbound");
const homeVia = home.streamSettings && home.streamSettings.sockopt && home.streamSettings.sockopt.dialerProxy;
const webVia = web.streamSettings && web.streamSettings.sockopt && web.streamSettings.sockopt.dialerProxy;
if (!homeVia || !byTag(homeVia))
  fail("xray cascade must dial the home channel through the selected section");
if (byTag(homeVia).protocol === "socks")
  fail("an xray section must be used directly, not through the sing-box hop");
if (!webVia)
  fail("sing-box cascade must dial the home channel through a local hop");
const hop = byTag(webVia);
if (!hop || hop.protocol !== "socks")
  fail("sing-box cascade must use the local socks hop");
const servers = hop.settings || {};
const port = servers.port;
if (!cascade.hop || Number(cascade.hop) !== Number(port))
  fail("sing-box cascade port must be published for the transit section");
if (vision.streamSettings && vision.streamSettings.sockopt && vision.streamSettings.sockopt.dialerProxy)
  fail("a home channel without the checkbox must stay direct");
const onlyDialer = (outbound, via) => {
  const sock = outbound.streamSettings && outbound.streamSettings.sockopt;
  const keys = sock ? Object.keys(sock) : [];
  if (keys.length !== 1 || sock.dialerProxy !== via)
    fail("a cascaded reverse outbound must keep only dialerProxy");
};
onlyDialer(home, homeVia);
onlyDialer(web, webVia);
JS

write_state xray "$(printf '%s\n' \
  'forkop.settings.enable_output_network_interface=1' \
  'forkop.settings.output_network_interface=wwan0' \
  'forkop.pool=section' \
  'forkop.pool.enabled=1' \
  'forkop.pool.action=connection' \
  'forkop.pool.proxy_core=xray' \
  "forkop.pool.selector_proxy_links=$LINK $WEB" \
  'forkop.home.home_access_detour_enabled=1' \
  'forkop.home.home_access_detour_section=pool' \
  'forkop.xh=section' \
  'forkop.xh.enabled=1' \
  'forkop.xh.action=home_access' \
  'forkop.xh.home_access_link=vless://00000000-0000-4000-8000-000000000009@203.0.113.10:5443?encryption=none&security=tls&sni=gamma.example&type=xhttp&path=%2Fhome&mode=auto#xh' \
  'forkop.xh.home_access_domain=xh.lan' \
  'forkop.xh.home_access_exit=lan' \
  'forkop.xh.home_access_detour_enabled=1' \
  'forkop.xh.home_access_detour_section=pool')"
generate balancer
node - "$WORK_DIR/run-balancer/xray.json" <<'JS'
const fs = require("fs");
const config = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const fail = (message) => { throw new Error(message); };
const byTag = (tag) => (config.outbounds || []).find((item) => item.tag === tag);
const tagged = (domain) => (config.outbounds || []).find((item) => item.settings && item.settings.reverse && item.settings.reverse.tag === domain);
const home = tagged("home.lan");
const vision = tagged("vision.lan");
const xh = tagged("xh.lan");
if (!home || !vision || !xh)
  fail("missing reverse outbound");
const homeVia = home.streamSettings && home.streamSettings.sockopt && home.streamSettings.sockopt.dialerProxy;
const hop = byTag(homeVia);
if (!hop || hop.protocol !== "loopback")
  fail("a balancer cascade must enter through loopback, not the sniffed socks inbound");
if (!hop.settings || hop.settings.inboundTag !== hop.tag)
  fail("loopback must re-enter on its own tag");
const rules = (config.routing && config.routing.rules) || [];
const loopRule = rules.find((rule) => Array.isArray(rule.inboundTag) && rule.inboundTag.includes(hop.tag));
if (!loopRule || loopRule.balancerTag !== "balancer-pool")
  fail("loopback traffic must be sent to the section balancer");
if (home.streamSettings && home.streamSettings.xhttpSettings)
  fail("a tcp cascade must not gain xhttp settings");
const xhttp = xh.streamSettings && xh.streamSettings.xhttpSettings;
const xmux = xhttp && xhttp.extra && xhttp.extra.xmux;
if (!xhttp || xhttp.mode !== "stream-up" || xhttp.path !== "/home")
  fail("a cascaded xhttp channel must use stream-up and keep its path");
if (!xmux || xmux.maxConnections !== 3 || xmux.cMaxReuseTimes !== 0 || xmux.hKeepAlivePeriod !== 0 || xmux.hMaxRequestTimes !== "600-900" || xmux.hMaxReusableSecs !== "1800-3000")
  fail("a cascaded xhttp channel must use the reverse xmux");
if (xhttp.xmux)
  fail("xmux must sit in extra, where Xray keeps it");
const xhVia = xh.streamSettings && xh.streamSettings.sockopt && xh.streamSettings.sockopt.dialerProxy;
if (xhVia !== homeVia)
  fail("the xhttp channel must use the same loopback as the other cascade");
const sock = home.streamSettings && home.streamSettings.sockopt;
const sockKeys = sock ? Object.keys(sock) : [];
if (sockKeys.length !== 1 || sock.dialerProxy !== homeVia)
  fail("a cascaded reverse outbound must keep only dialerProxy");
if (sock.interface)
  fail("a cascaded tunnel must not be pinned to the modem");
const visionSock = vision.streamSettings && vision.streamSettings.sockopt;
if (!visionSock || visionSock.interface !== "wwan0" || visionSock.dialerProxy)
  fail("a direct home channel must still use the modem");
for (const outbound of config.outbounds || []) {
  if (outbound.protocol !== "vless" || (outbound.settings && outbound.settings.reverse))
    continue;
  const iface = outbound.streamSettings && outbound.streamSettings.sockopt && outbound.streamSettings.sockopt.interface;
  if (iface !== "wwan0")
    fail("the section server that actually dials must keep the modem");
}
JS

write_state xray "$(printf '%s\n' \
  'forkop.home.home_access_detour_enabled=1' \
  'forkop.home.home_access_detour_section=missing')"
if FORKOP_UCI_STATE_FILE="$WORK_DIR/state" \
  XRAY_CONFIG="$WORK_DIR/run-missing/xray.json" \
  XRAY_PORTS_FILE="$WORK_DIR/run-missing/ports.json" \
  XRAY_CASCADE_FILE="$WORK_DIR/run-missing/cascade.json" \
  XRAY_NODES_FILE="$WORK_DIR/run-missing/nodes.json" \
  XRAY_STATE_DIR="$WORK_DIR/run-missing/xray" \
  FORKOP_RUNTIME_STATE_DIR="$WORK_DIR/run-missing" \
  ucode -L "$LIB" "$GEN" generate-config \
    "$WORK_DIR/run-missing/xray.json" "$WORK_DIR/run-missing/ports.json" \
    >"$WORK_DIR/run-missing.stdout" 2>"$WORK_DIR/run-missing.stderr"; then
  fail "a missing cascade section must not be ignored"
fi
grep -Fq 'was not found' "$WORK_DIR/run-missing.stderr" ||
  fail "a missing cascade section must be reported"

grep -Fq 'home.lan' "$WORK_DIR/run-sidecar/stderr" || true
grep -Fq 'not a TLS or Reality' "$WORK_DIR/run-sidecar/stderr" ||
  fail "plaintext link should be reported and skipped"
if grep -Fq 'cannot use Vision' "$WORK_DIR/run-sidecar/stderr"; then
  fail "vision must not be rejected"
fi
grep -Fq 'collides with its own outbound tag' "$WORK_DIR/run-sidecar/stderr" ||
  fail "a channel name that matches the outbound tag must be skipped"

cat >"$WORK_DIR/sing.json" <<JSON
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "routing_engine": "sing-box",
    "dns_server": [ "77.88.8.8" ],
    "bootstrap_dns_server": [ "77.88.8.8" ]
  },
  "section": [
    {
      ".name": "home",
      ".type": "section",
      "enabled": "1",
      "action": "home_access",
      "subnet": "10.1.0.0/16",
      "mixed_proxy_enabled": "1",
      "mixed_proxy_port": "1080",
      "home_access_link": "$LINK",
      "home_access_domain": "home.lan",
      "home_access_exit": "lan"
    }
  ]
}
JSON

mkdir -p "$WORK_DIR/sing-cache"
if ! ucode -L "$LIB" "$SING" generate-config-fixture \
  "$WORK_DIR/sing.json" "$WORK_DIR/singbox.json" "127.0.0.1" \
  >"$WORK_DIR/sing.stdout" 2>"$WORK_DIR/sing.stderr"; then
  cat "$WORK_DIR/sing.stderr" >&2
  fail "sing-box must ignore a home-access section"
fi
if grep -Fq 'home.lan' "$WORK_DIR/singbox.json"; then
  fail "sing-box must not route the home channel"
fi

FORKOP_UCI_STATE_FILE="$WORK_DIR/state" \
XRAY_CONFIG="$WORK_DIR/run-primary/xray.json" \
  ucode -L "$LIB" "$RUNTIME" home-access >"$WORK_DIR/status.json" 2>"$WORK_DIR/status.err"
node - "$WORK_DIR/status.json" <<'JS'
const fs = require("fs");
const body = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (!body.success || !Array.isArray(body.sections))
  throw new Error("status JSON is missing sections");
const home = body.sections.find((item) => item.name === "home");
const web = body.sections.find((item) => item.name === "web");
if (!home || home.domain !== "home.lan" || home.exit !== "lan" || home.state !== "down")
  throw new Error("home status " + JSON.stringify(home));
if (!web || web.exit !== "all" || web.state !== "down")
  throw new Error("web status " + JSON.stringify(web));
JS

grep -Fq 'home_access_link' "$STATE_UC" ||
  fail "changing the VLESS link must change the reload signature"
grep -Fq 'action == "home_access"' "$SING" ||
  fail "sing-box must skip home access before route generation"
grep -Fq 'uci_home_access_enabled' "$RUNTIME" ||
  fail "xray must start for a home-access section"
grep -Fq 'home_access' "$ROOT_DIR/forkop/files/usr/bin/forkop" ||
  fail "CLI must expose home access status"
grep -Fq 'home_access' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "section form must offer home access"
if grep -Fq 'home_access_clients' "$ROOT_DIR/forkop/files/usr/bin/forkop" \
  || grep -Fq 'pollHomeAccessClients' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/main.js" \
  || grep -Fq 'home_access_poll' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" \
  || grep -Fq 'function clients(' "$ROOT_DIR/forkop/files/usr/lib/xray/home_panel.uc"; then
  fail "the router must not poll the panel for connected phones"
fi
grep -Fq 'wrapHomeLinkControl' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "long home links must wrap inside the field"
grep -Fq 'home_access_detour_enabled' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "home access must offer a cascade checkbox"
if grep -Fq 'depends("action", "home_access")' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js"; then
  fail "the home cascade checkbox must not depend on an action field this form does not have"
fi
grep -Fq 'createHomeAccessSectionContent' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "home access must have its own section form"
grep -Fq 'excludeHomeAccessSections' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/forkop.js" ||
  fail "routing list must hide home access"
grep -Fq 'fkp_dashboard-page__home-access' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/main.js" ||
  fail "dashboard must keep home access out of the routing chain"
grep -Fq 'fkp-home-status--ok' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/main.js" ||
  fail "home access status must be a colored badge"
grep -Fq 'section.action === "home_access"' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/main.js" ||
  fail "diagnostics must not probe a home access channel"
if grep -Fq 'forkop-3xui-home' "$ROOT_DIR/forkop/Makefile" "$ROOT_DIR/build.sh"; then
  fail "the 3x-ui helper must stay out of the package"
fi
[ -f "$ROOT_DIR/forkop-3xui-home.sh" ] ||
  fail "the 3x-ui helper must sit next to install.sh"
grep -Fq 'getNewVlessEnc' "$ROOT_DIR/forkop-3xui-home.sh" ||
  fail "the 3x-ui helper must take the X25519 key from the panel"
grep -Fq 'адреса" "all"' "$ROOT_DIR/forkop-3xui-home.sh" ||
  fail "the 3x-ui helper must send all phone traffic through the router unless asked"
grep -Fq '"routeOnly": True' "$ROOT_DIR/forkop-3xui-home.sh" ||
  fail "the 3x-ui helper must keep the original address when sniffing"
grep -Fq 'o.default = "all"' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "a new home section must default to all phone traffic"
grep -Fq 'mldsa65Seed' "$ROOT_DIR/forkop-3xui-home.sh" &&
  fail "the 3x-ui helper must not write an ML-DSA key"
grep -Fq 'encryption=none' "$ROOT_DIR/forkop-3xui-home.sh" &&
  fail "the 3x-ui helper must not publish an unencrypted VLESS link"
grep -Fq 'setup_home_panel' "$ROOT_DIR/forkop/files/usr/bin/forkop" ||
  fail "the router must be able to configure the 3x-ui panel"
grep -Fq 'home_access_phone' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "the home access form must show the phone link"
grep -Fq 'return baseclass.extend' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/qrcode.js" ||
  fail "the phone QR module must be a LuCI class"
grep -Fq 'qrcode.svg' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "the phone QR must call the LuCI QR class"
grep -Fq 'require view.forkop.settings as settings' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js" ||
  fail "the section form must load the settings module"
if grep -Fq 'homeAccessVpsFragment' "$ROOT_DIR/luci-app-forkop/htdocs/luci-static/resources/view/forkop/section.js"; then
  fail "the manual VPS rules fragment must stay out of the form"
fi
ucode "$ROOT_DIR/forkop/files/usr/lib/xray/home_panel.uc" selftest >/dev/null ||
  fail "the 3x-ui panel client self-test failed"
if ! ucode "$ROOT_DIR/forkop/files/usr/lib/xray/home_panel.uc" setup '{}' >"$WORK_DIR/panel-empty.out" 2>"$WORK_DIR/panel-empty.err"; then
  cat "$WORK_DIR/panel-empty.err" "$WORK_DIR/panel-empty.out" >&2
  fail "a panel setup error must be reported instead of a bare failure"
fi
grep -Fq 'Адрес панели' "$WORK_DIR/panel-empty.out" ||
  fail "a panel setup error must explain what is missing"
bash -n "$ROOT_DIR/forkop-3xui-home.sh" ||
  fail "the 3x-ui helper script must parse"
if command -v dash >/dev/null 2>&1; then
  dash -n "$ROOT_DIR/forkop-3xui-home.sh" ||
    fail "the 3x-ui helper script must parse under dash"
fi
FORKOP_3XUI_SELFTEST=1 bash "$ROOT_DIR/forkop-3xui-home.sh" >/dev/null ||
  fail "the 3x-ui helper self-test failed"
FORKOP_3XUI_SELFTEST=1 sh "$ROOT_DIR/forkop-3xui-home.sh" >/dev/null ||
  fail "the 3x-ui helper self-test failed under sh"

mkdir -p "$WORK_DIR/bin"
cat >"$WORK_DIR/bin/sing-box" <<'EOF'
#!/bin/sh
echo "sing-box version 1.12.25"
exit 0
EOF
chmod +x "$WORK_DIR/bin/sing-box"

cat >"$WORK_DIR/good.json" <<JSON
{
  "settings": {
    ".name": "settings",
    ".type": "settings",
    "routing_engine": "sing-box",
    "dns_server": [ "77.88.8.8" ],
    "bootstrap_dns_server": [ "77.88.8.8" ]
  },
  "section": [
    {
      ".name": "home",
      ".type": "section",
      "enabled": "1",
      "action": "home_access",
      "home_access_link": "$LINK",
      "home_access_domain": "home.lan",
      "home_access_exit": "lan"
    }
  ]
}
JSON

cp "$WORK_DIR/good.json" "$WORK_DIR/bad.json"
node - "$WORK_DIR/bad.json" <<'JS'
const fs = require("fs");
const body = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
body.section[0].home_access_link = body.section[0].home_access_link.replace("security=tls", "security=none");
fs.writeFileSync(process.argv[2], JSON.stringify(body));
JS

export PATH="$WORK_DIR/bin:$PATH"
if ! FORKOP_LIB="$LIB" ucode -L "$LIB" "$VALIDATOR" validate-runtime-fixture \
  "$WORK_DIR/good.json" '{"xray_installed":"1"}' >"$WORK_DIR/valid.out" 2>"$WORK_DIR/valid.err"; then
  cat "$WORK_DIR/valid.err" "$WORK_DIR/valid.out" >&2
  fail "a TLS VLESS home-access section must pass validation"
fi
cp "$WORK_DIR/good.json" "$WORK_DIR/vision.json"
node - "$WORK_DIR/vision.json" <<'JS'
const fs = require("fs");
const body = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
body.section[0].home_access_link = body.section[0].home_access_link.replace("security=tls", "security=tls&flow=xtls-rprx-vision");
fs.writeFileSync(process.argv[2], JSON.stringify(body));
JS
if ! FORKOP_LIB="$LIB" ucode -L "$LIB" "$VALIDATOR" validate-runtime-fixture \
  "$WORK_DIR/vision.json" '{"xray_installed":"1"}' >"$WORK_DIR/vision.out" 2>"$WORK_DIR/vision.err"; then
  cat "$WORK_DIR/vision.err" "$WORK_DIR/vision.out" >&2
  fail "a Vision VLESS home-access section must pass validation"
fi
if FORKOP_LIB="$LIB" ucode -L "$LIB" "$VALIDATOR" validate-runtime-fixture \
  "$WORK_DIR/bad.json" '{"xray_installed":"1"}' >"$WORK_DIR/invalid.out" 2>"$WORK_DIR/invalid.err"; then
  fail "a plain VLESS link must be rejected"
fi
grep -Fq 'needs TLS or Reality' "$WORK_DIR/invalid.out" ||
  fail "plain link rejection should name TLS or Reality"

cp "$WORK_DIR/good.json" "$WORK_DIR/empty.json"
node - "$WORK_DIR/empty.json" <<'JS'
const fs = require("fs");
const body = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
body.section[0][".name"] = "ZetaLink";
body.section[0].home_access_link = "   ";
fs.writeFileSync(process.argv[2], JSON.stringify(body));
JS
if ! FORKOP_LIB="$LIB" ucode -L "$LIB" "$VALIDATOR" validate-runtime-fixture \
  "$WORK_DIR/empty.json" '{"xray_installed":"1"}' >"$WORK_DIR/empty.out" 2>"$WORK_DIR/empty.err"; then
  cat "$WORK_DIR/empty.err" "$WORK_DIR/empty.out" >&2
  fail "a home-access section without a link must not stop Forkop"
fi

printf 'Home access checks passed\n'
