#!/usr/bin/env ucode

let fs = require("fs");
let uci_core = require("core.uci");
let connections = require("config.connections");
let parser = require("subscription.parser");
let runtime_subscription = require("singbox.subscription");
let subscription_share_link = require("subscription.share_link");
let runtime_url = require("core.url");
let xray_constants = require("xray.constants");
let xray_outbound = require("xray.outbound");
let xray_servers = require("xray.servers");
let xray_geodata = require("xray.geodata");
let engine = require("core.engine");
let foreign_dns = require("routing.foreign_dns");
let device_route = require("service.device_route");
let hostresolve = require("core.hostresolve");
let sb_constants = require("singbox.constants");
let converted_lists_cache = {};

function as_string(value) {
    return value == null ? "" : "" + value;
}

function trim(value) {
    return replace(as_string(value), /^[ \t\r\n]+|[ \t\r\n]+$/g, "");
}

function object_or_empty(value) {
    return type(value) == "object" ? value : {};
}

function array_or_empty(value) {
    return type(value) == "array" ? value : [];
}

function option(section, key, fallback) {
    let value = section[key];
    if (value == null || value == "")
        return fallback;
    return as_string(value);
}

function bool_option(section, key, fallback) {
    let value = section[key];
    if (value == null)
        return fallback ? true : false;
    value = as_string(value);
    return value == "1" || value == "true" || value == "yes" || value == "on";
}

function generate_fail(reason) {
    warn(as_string(reason), "\n");
    exit(1);
}

function ensure_dir(path) {
    path = as_string(path);
    if (path == "" || path == "/" || path == ".")
        return true;
    if (fs.stat(path) != null)
        return true;
    system("mkdir -p '" + replace(path, /'/g, "'\\''") + "' >/dev/null 2>&1");
    return fs.stat(path) != null;
}

function write_json_file(path, value) {
    let tmp = as_string(path) + ".tmp";
    if (!fs.writefile(tmp, sprintf("%J\n", value)))
        return false;
    return fs.rename(tmp, path);
}

function parse_json_text(value) {
    try {
        return json(as_string(value));
    }
    catch (e) {
        return null;
    }
}

function unique_tag(base, taken) {
    base = as_string(base);
    if (base == "")
        base = "proxy";
    if (!taken[base])
        return base;
    for (let i = 1; i < 100000; i++) {
        let candidate = base + "-" + i;
        if (!taken[candidate])
            return candidate;
    }
    return base + "-overflow";
}

function is_leaf_ir(outbound) {
    outbound = object_or_empty(outbound);
    let kind = as_string(outbound.type || "");
    if (kind == "selector" || kind == "urltest" || kind == "dns" || kind == "block" || kind == "direct")
        return false;
    return xray_outbound.supported_ir(outbound);
}

function settings_section() {
    if (!uci_core.available())
        return {};
    return object_or_empty(uci_core.get_all("forkop", "settings"));
}

function xray_log_level() {
    let level = lc(option(settings_section(), "log_level", "warn"));
    if (level == "debug" || level == "trace")
        return "debug";
    if (level == "info")
        return "info";
    if (level == "error" || level == "fatal" || level == "panic")
        return "error";
    if (level == "none")
        return "none";
    return "warning";
}

function output_network_interface() {
    let settings = settings_section();
    if (!bool_option(settings, "enable_output_network_interface", false))
        return "";
    return trim(option(settings, "output_network_interface", ""));
}

function global_freedom_fragment_spec() {
    let settings = settings_section();
    if (!bool_option(settings, "xray_freedom_fragment", false))
        return null;
    return {
        enabled: true,
        packets: option(settings, "xray_freedom_fragment_packets", "tlshello"),
        length: option(settings, "xray_freedom_fragment_length", "100-200"),
        interval: option(settings, "xray_freedom_fragment_interval", "10-20"),
        max_split: option(settings, "xray_freedom_fragment_max_split", "100-200"),
        noise: bool_option(settings, "xray_freedom_fragment_noise", false),
        noise_type: option(settings, "xray_freedom_fragment_noise_type", "rand"),
        noise_rand: option(settings, "xray_freedom_fragment_noise_rand", "10-20"),
        noise_packet: option(settings, "xray_freedom_fragment_noise_packet", ""),
        noise_delay: option(settings, "xray_freedom_fragment_noise_delay", "10-16")
    };
}

function section_finalmask_spec(section) {
    if (!bool_option(section, "xray_finalmask", false))
        return null;
    return {
        enabled: true,
        packets: option(section, "xray_finalmask_packets", "tlshello"),
        length: option(section, "xray_finalmask_length", "100-200"),
        interval: option(section, "xray_finalmask_interval", "10-20"),
        max_split: option(section, "xray_finalmask_max_split", "100-200"),
        noise: bool_option(section, "xray_finalmask_noise", false),
        noise_type: option(section, "xray_finalmask_noise_type", "rand"),
        noise_rand: option(section, "xray_finalmask_noise_rand", "10-20"),
        noise_rand_range: option(section, "xray_finalmask_noise_rand_range", "0-255"),
        noise_packet: option(section, "xray_finalmask_noise_packet", ""),
        noise_delay: option(section, "xray_finalmask_noise_delay", "10-16")
    };
}

function freedom_outbound() {
    let outbound = {
        protocol: "freedom",
        tag: xray_constants.FREEDOM_TAG,
        streamSettings: { sockopt: xray_outbound.sockopt() }
    };
    return xray_outbound.apply_freedom_fragment(outbound, global_freedom_fragment_spec());
}

function blackhole_outbound() {
    return {
        protocol: "blackhole",
        tag: xray_constants.BLACKHOLE_TAG
    };
}

function socks_inbound(tag, port) {
    return {
        tag: as_string(tag),
        listen: xray_constants.XRAY_SOCKS_LISTEN,
        port: int(port, 10),
        protocol: "socks",
        settings: {
            udp: true,
            auth: "noauth",
            ip: xray_constants.XRAY_SOCKS_LISTEN
        },
        sniffing: {
            enabled: true,
            destOverride: [ "http", "tls", "quic" ],
            routeOnly: true
        }
    };
}

function prepare_share_link(link) {
    link = trim(link);
    if (link == "")
        return "";
    if (lc(substr(link, 0, 8)) == "vmess://")
        return link;
    let decoded = trim(runtime_url.decode(link));
    return decoded != "" ? decoded : link;
}

function share_link_scheme(link) {
    let marker = index(as_string(link), "://");
    return marker > 0 ? lc(substr(link, 0, marker)) : "unknown";
}

function section_mux_spec(section) {
    if (!bool_option(section, "xray_mux_enabled", false))
        return { enabled: false };
    let concurrency = int(option(section, "xray_mux_concurrency", "8"), 10);
    if (concurrency == null || concurrency < 1)
        concurrency = 8;
    if (concurrency > 128)
        concurrency = 128;
    let udp443 = lc(trim(option(section, "xray_mux_udp443", "reject")));
    if (udp443 != "allow" && udp443 != "skip")
        udp443 = "reject";
    return {
        enabled: true,
        concurrency: concurrency,
        xudp: bool_option(section, "xray_mux_xudp", true),
        udp443: udp443
    };
}

function add_converted(config, taken, ir, tag_base, display_names, display_name, mux_spec) {
    let tag = unique_tag(tag_base, taken);
    let converted = xray_outbound.convert_ir(ir, tag);
    if (converted == null)
        return "";
    xray_outbound.apply_mux(converted, mux_spec);
    taken[tag] = true;
    push(config.outbounds, converted);
    if (type(display_names) == "object") {
        let name = trim(as_string(display_name || ""));
        if (name == "")
            name = trim(as_string(ir.tag || ir.remark || ""));
        display_names[tag] = name != "" ? name : tag;
    }
    return tag;
}

function warp_reserved(value) {
    let parts = split(trim(value), ",");
    if (length(parts) != 3)
        return null;
    let result = [];
    for (let part in parts) {
        part = trim(part);
        if (match(part, /^[0-9]+$/) == null)
            return null;
        let number = int(part, 10);
        if (number < 0 || number > 255)
            return null;
        push(result, number);
    }
    return result;
}

function warp_addresses(value) {
    let result = [];
    for (let item in split(as_string(value), ",")) {
        item = trim(item);
        if (item == "")
            continue;
        if (index(item, "/") < 0)
            item += index(item, ":") >= 0 ? "/128" : "/32";
        push(result, item);
    }
    return result;
}

function warp_peer_endpoint(raw) {
    let host = trim(runtime_url.host(raw));
    let port = int(runtime_url.port(raw) || 0, 10);
    let colon = rindex(host, ":");
    if (colon > 0 && index(substr(host, 0, colon), ":") < 0) {
        let tail = substr(host, colon + 1);
        if (match(tail, /^[0-9]+$/) != null) {
            host = substr(host, 0, colon);
            if (port <= 0)
                port = int(tail, 10);
        }
    }
    if (host == "" || port <= 0 || port > 65535)
        return "";
    return host + ":" + port;
}

function add_warp_link(config, taken, section, raw, display_names) {
    let query = runtime_url.query_params(raw);
    let private_key = trim(as_string(query.privatekey || ""));
    let public_key = trim(as_string(query.publickey || ""));
    let endpoint = warp_peer_endpoint(raw);
    let addresses = warp_addresses(query.address);
    let reserved = warp_reserved(query.reserved);
    if (private_key == "" || public_key == "" || endpoint == "" || length(addresses) == 0 || reserved == null)
        return "";

    let section_name = as_string(section[".name"]);
    let tag = unique_tag(section_name + "-warp", taken);
    let outbound = {
        tag,
        protocol: "wireguard",
        settings: {
            secretKey: private_key,
            address: addresses,
            mtu: 1280,
            reserved,
            noKernelTun: true,
            peers: [{
                publicKey: public_key,
                endpoint,
                allowedIPs: [ "0.0.0.0/0", "::/0" ],
                keepAlive: 25
            }]
        },
        streamSettings: {
            sockopt: xray_outbound.sockopt()
        }
    };
    taken[tag] = true;
    push(config.outbounds, outbound);
    if (type(display_names) == "object") {
        let label = trim(runtime_url.fragment(raw));
        display_names[tag] = label != "" ? label : "WARP";
    }
    return tag;
}

function add_warp_clients(config, taken, section, tags, display_names, exclude_keys) {
    let section_name = as_string(section[".name"]);
    let n = 0;
    for (let client in connections.warp_clients(section)) {
        let exclude_key = "warp:" + as_string(client[".name"] || "");
        let label = trim(option(client, "name", ""));
        if (connections.outbound_key_excluded(section, exclude_key) ||
            connections.display_name_excluded(section, label))
            continue;
        n++;
        let private_key = trim(option(client, "private_key", ""));
        let public_key = trim(option(client, "public_key", ""));
        let host = trim(option(client, "endpoint_host", ""));
        let port = int(option(client, "endpoint_port", "2408"), 10);
        let reserved = warp_reserved(option(client, "reserved", ""));
        let v4 = trim(option(client, "address_v4", ""));
        if (private_key == "" || public_key == "" || host == "" || port <= 0 || reserved == null || v4 == "") {
            warn("xray: skipped incomplete WARP profile in section '" + section_name + "'\n");
            continue;
        }
        let addresses = [ index(v4, "/") < 0 ? v4 + "/32" : v4 ];
        let v6 = trim(option(client, "address_v6", ""));
        if (v6 != "" && !bool_option(client, "ipv4_only", false))
            push(addresses, index(v6, "/") < 0 ? v6 + "/128" : v6);
        if (label == "")
            label = "WARP " + n;
        let tag = unique_tag(section_name + "-warp-" + n, taken);
        let outbound = {
            tag,
            protocol: "wireguard",
            settings: {
                secretKey: private_key,
                address: addresses,
                mtu: 1280,
                reserved,
                noKernelTun: true,
                peers: [{
                    publicKey: public_key,
                    endpoint: host + ":" + port,
                    allowedIPs: [ "0.0.0.0/0", "::/0" ],
                    keepAlive: 25
                }]
            },
            streamSettings: {
                sockopt: xray_outbound.sockopt()
            }
        };
        taken[tag] = true;
        push(config.outbounds, outbound);
        push(tags, tag);
        if (type(exclude_keys) == "object")
            exclude_keys[tag] = exclude_key;
        if (type(display_names) == "object")
            display_names[tag] = label;
    }
}

function add_manual_links(config, taken, section, tags, display_names, exclude_keys, copy_links) {
    let section_name = as_string(section[".name"]);
    let links = connections.connection_urls(section);
    for (let i = 0; i < length(links); i++) {
        let exclude_key = "link:" + as_string(links[i]);
        let raw = prepare_share_link(links[i]);
        if (connections.outbound_key_excluded(section, exclude_key) ||
            connections.display_name_excluded(section, trim(runtime_url.fragment(raw))))
            continue;
        let scheme = lc(share_link_scheme(raw));
        if (scheme == "warp") {
            let tag = add_warp_link(config, taken, section, raw, display_names);
            if (tag != "") {
                push(tags, tag);
                if (type(exclude_keys) == "object")
                    exclude_keys[tag] = exclude_key;
                if (type(copy_links) == "object")
                    copy_links[tag] = trim(as_string(links[i]));
            }
            else
                warn("xray: invalid WARP link in section '" + section_name + "'\n");
            continue;
        }
        if (scheme == "wireguard" || scheme == "wg" || scheme == "awg" || scheme == "amneziawg" || scheme == "vpn") {
            warn("xray: WireGuard and AmneziaWG links work only in a sing-box section ('" + section_name + "')\n");
            continue;
        }
        if (scheme == "tuic") {
            warn("xray: TUIC links work only in a sing-box section ('" + section_name + "')\n");
            continue;
        }
        let ir = parser.parse_share_link(raw);
        if (type(ir) != "object")
            ir = parser.parse_share_link(trim(as_string(links[i])));
        if (type(ir) != "object") {
            warn("xray: skipped invalid share-link (", share_link_scheme(raw), ") in section '", section_name, "'\n");
            continue;
        }
        if (lc(as_string(ir.type || "")) == "hysteria2" && type(ir.obfs) == "object" && as_string(object_or_empty(ir.obfs).type || "") != "" && as_string(ir.obfs.type) != "none")
            warn("xray: Hysteria2 '" + as_string(ir.tag || "") + "' in section '" + section_name + "' uses " + as_string(ir.obfs.type) + " via FinalMask\n");
        if (connections.display_name_excluded(section, trim(as_string(ir.remark || ir.tag || ""))))
            continue;
        let tag_base = as_string(ir.tag || (section_name + "-" + (i + 1)));
        let tag = add_converted(config, taken, ir, tag_base, display_names, ir.tag || ir.remark, section_mux_spec(section));
        if (tag != "") {
            push(tags, tag);
            if (type(exclude_keys) == "object")
                exclude_keys[tag] = exclude_key;
            if (type(copy_links) == "object")
                copy_links[tag] = trim(as_string(links[i]));
        }
        else
            warn("xray: share-link (", as_string(ir.type || share_link_scheme(raw)), ") in section '", section_name, "' could not be converted to Xray 26 outbound\n");
    }
    add_warp_clients(config, taken, section, tags, display_names, exclude_keys);
}

function add_json_outbounds(config, taken, section, tags, display_names, exclude_keys) {
    let section_name = as_string(section[".name"]);
    let items = connections.outbound_jsons(section);
    for (let i = 0; i < length(items); i++) {
        let exclude_key = connections.json_exclude_key(items[i]);
        if (connections.outbound_key_excluded(section, exclude_key))
            continue;
        let parsed = parse_json_text(items[i]);
        if (type(parsed) != "object") {
            generate_fail("xray JSON outbound is invalid in section " + section_name);
        }
        if (connections.display_name_excluded(section, trim(as_string(parsed.tag || ""))))
            continue;
        let tag_base = as_string(parsed.tag || (section_name + "-json-" + (i + 1)));
        let tag = add_converted(config, taken, parsed, tag_base, display_names, parsed.tag, section_mux_spec(section));
        if (tag != "") {
            push(tags, tag);
            if (type(exclude_keys) == "object")
                exclude_keys[tag] = exclude_key;
        }
        else
            warn("xray: JSON outbound in section '", section_name, "' is not supported\n");
    }
}

function add_xdrive_outbounds(config, taken, section, tags, display_names, exclude_keys) {
    let section_name = as_string(section[".name"]);
    let items = connections.xdrive_outbounds(section);
    for (let i = 0; i < length(items); i++) {
        let exclude_key = connections.xdrive_exclude_key(items[i]);
        if (connections.outbound_key_excluded(section, exclude_key))
            continue;
        let parsed = parse_json_text(items[i]);
        if (type(parsed) != "object") {
            warn("xray: skipped invalid XDRIVE outbound in section '" + section_name + "'\n");
            continue;
        }
        let label = trim(as_string(parsed.name || ""));
        if (connections.display_name_excluded(section, label))
            continue;
        if (label == "")
            label = "XDRIVE " + (i + 1);
        let tag = unique_tag(label, taken);
        let outbound = xray_outbound.build_xdrive_outbound(parsed, tag);
        if (outbound == null) {
            warn("xray: XDRIVE outbound '" + label + "' in section '" + section_name + "' is incomplete\n");
            continue;
        }
        taken[tag] = true;
        push(config.outbounds, outbound);
        push(tags, tag);
        if (type(exclude_keys) == "object")
            exclude_keys[tag] = exclude_key;
        if (type(display_names) == "object")
            display_names[tag] = label;
    }
}

function subscription_copy_link(outbound) {
    let link = as_string(object_or_empty(outbound).share_link || "");
    if (!subscription_share_link.is_copyable_link(link))
        link = subscription_share_link.serialize_outbound_link(outbound);
    return subscription_share_link.is_copyable_link(link) ? link : "";
}

function subscription_flag(value) {
    return value === true || value == 1 || value == "1" || value == "true" || value == "yes";
}

function subscription_urltest_group(outbound) {
    return type(outbound) == "object" && as_string(outbound.type || "") == "urltest" && subscription_flag(outbound.__forkop_allow_group);
}

function subscription_visibility(outbounds) {
    let urltest = {};
    let detour = {};
    for (let outbound in array_or_empty(outbounds)) {
        if (type(outbound) != "object")
            continue;
        if (subscription_urltest_group(outbound)) {
            for (let tag_name in array_or_empty(outbound.outbounds)) {
                tag_name = as_string(tag_name);
                if (tag_name != "")
                    urltest[tag_name] = true;
            }
        }
        let via = as_string(outbound.detour || "");
        if (via != "")
            detour[via] = true;
    }
    return { urltest: urltest, detour: detour };
}

function subscription_leaf_hidden(outbound, refs, hide_urltest, hide_detour) {
    outbound = object_or_empty(outbound);
    refs = object_or_empty(refs);
    let tag_name = as_string(outbound.tag || "");
    let urltest = object_or_empty(refs.urltest);
    let detour = object_or_empty(refs.detour);
    let by_urltest = tag_name != "" && urltest[tag_name];
    let by_detour = tag_name != "" && detour[tag_name];
    if (by_urltest && hide_urltest)
        return true;
    if (by_detour && hide_detour)
        return true;
    return subscription_flag(outbound.__forkop_hidden) && !by_urltest && !by_detour;
}

function fp_member_base(display, seq) {
    let label = replace(as_string(display), /[^0-9A-Za-z_-]+/g, "_");
    if (label == "")
        label = "node";
    if (length(label) > 48)
        label = substr(label, 0, 48);
    return "_fp." + seq + "." + label;
}

function section_uses_urltest(section) {
    return length(connections.urltests(section)) > 0;
}

function urltest_probe_url(section) {
    for (let urltest_id in connections.urltests(section))
        return connections.urltest_testing_url(section, urltest_id);
    return "https://www.gstatic.com/generate_204";
}

function urltest_interval(section) {
    for (let urltest_id in connections.urltests(section))
        return connections.urltest_check_interval(section, urltest_id);
    return "3m";
}

function add_interfaces(config, taken, section, tags, display_names, exclude_keys) {
    let section_name = as_string(section[".name"]);
    let items = connections.interfaces(section);
    for (let i = 0; i < length(items); i++) {
        let iface = trim(as_string(items[i]));
        if (iface == "")
            continue;
        let exclude_key = "iface:" + iface;
        if (connections.outbound_key_excluded(section, exclude_key) ||
            connections.display_name_excluded(section, iface))
            continue;
        let tag_base = section_name + "-iface-" + (i + 1);
        let tag = unique_tag(tag_base, taken);
        let converted = xray_outbound.convert_interface(iface, tag);
        if (converted == null)
            continue;
        xray_outbound.apply_freedom_fragment(converted, global_freedom_fragment_spec());
        taken[tag] = true;
        push(config.outbounds, converted);
        push(tags, tag);
        if (type(exclude_keys) == "object")
            exclude_keys[tag] = exclude_key;
        if (type(display_names) == "object")
            display_names[tag] = iface;
    }
}

function detour_target_name(section) {
    if (!bool_option(section, "outbound_detour_enabled", false))
        return "";
    return trim(option(section, "outbound_detour_section", ""));
}

function section_index_by_name(sections, name) {
    name = as_string(name);
    for (let i = 0; i < length(sections); i++) {
        if (as_string(sections[i][".name"]) == name)
            return i;
    }
    return -1;
}

function outbound_by_tag(config, tag) {
    tag = as_string(tag);
    for (let outbound in array_or_empty(config.outbounds)) {
        if (type(outbound) == "object" && as_string(outbound.tag || "") == tag)
            return outbound;
    }
    return null;
}

function is_chainable_leaf(outbound) {
    outbound = object_or_empty(outbound);
    let proto = lc(as_string(outbound.protocol || ""));
    if (proto == "" || proto == "freedom" || proto == "blackhole" || proto == "dns" || proto == "loopback")
        return false;
    return true;
}

function detour_leaf_tags(config, tags) {
    let result = [];
    for (let tag in array_or_empty(tags)) {
        if (is_chainable_leaf(outbound_by_tag(config, tag)))
            push(result, as_string(tag));
    }
    return result;
}

function apply_detour_to_leaf_tags(config, tags, via_tag) {
    via_tag = as_string(via_tag);
    if (via_tag == "")
        return;
    for (let outbound in array_or_empty(config.outbounds)) {
        if (!is_chainable_leaf(outbound))
            continue;
        let tag = as_string(outbound.tag || "");
        for (let leaf in tags) {
            if (as_string(leaf) == tag) {
                xray_outbound.apply_dialer_proxy(outbound, via_tag);
                break;
            }
        }
    }
}

function add_via_socks(config, taken, target, port) {
    let via_tag = unique_tag("via-" + as_string(target), taken);
    let via = xray_outbound.socks_chain_outbound(via_tag, port);
    if (via == null)
        return "";
    taken[via_tag] = true;
    push(config.outbounds, via);
    return via_tag;
}

function apply_section_detour(config, taken, section, tags, xray_sections, connection_sections, cascade, deferred) {
    let target = detour_target_name(section);
    if (target == "")
        return;
    if (target == as_string(section[".name"]))
        generate_fail("xray cascade for '" + target + "' cannot point to itself");

    let leaf_tags = detour_leaf_tags(config, tags);
    if (length(leaf_tags) == 0)
        return;

    let xray_index = section_index_by_name(xray_sections, target);
    if (xray_index >= 0) {
        push(deferred, {
            tags: leaf_tags,
            target: target,
            xray_index: xray_index
        });
        return;
    }

    let conn_index = section_index_by_name(connection_sections, target);
    if (conn_index < 0)
        generate_fail("xray cascade target '" + target + "' was not found");
    let port = xray_constants.XRAY_CASCADE_PORT_BASE + conn_index;
    cascade[target] = port;
    let via_tag = add_via_socks(config, taken, target, port);
    if (via_tag == "")
        generate_fail("xray cascade target '" + target + "' has no listen port");
    apply_detour_to_leaf_tags(config, leaf_tags, via_tag);
}

function target_inbound_rule(config, inbound) {
    inbound = as_string(inbound);
    for (let rule in array_or_empty(object_or_empty(config.routing).rules)) {
        if (type(rule) != "object")
            continue;
        for (let tag in array_or_empty(rule.inboundTag)) {
            if (as_string(tag) == inbound)
                return rule;
        }
    }
    return null;
}

function resolve_deferred_xray_detours(config, taken, deferred) {
    for (let item in array_or_empty(deferred)) {
        item = object_or_empty(item);
        let target = as_string(item.target || "");
        let rule = target_inbound_rule(config, xray_constants.inbound_tag(target));
        let via_tag = "";
        if (type(rule) == "object" && as_string(rule.outboundTag || "") != "")
            via_tag = as_string(rule.outboundTag);
        else {
            let port = xray_constants.XRAY_SOCKS_PORT_BASE + int(item.xray_index || 0);
            via_tag = add_via_socks(config, taken, target, port);
        }
        if (via_tag == "")
            generate_fail("xray cascade target '" + target + "' has no usable outbound");
        apply_detour_to_leaf_tags(config, array_or_empty(item.tags), via_tag);
    }
}

function read_selected_outbounds() {
    let data = parse_json_text(fs.readfile(xray_constants.XRAY_SELECTED_FILE) || "{}");
    return type(data) == "object" ? data : {};
}

function chosen_section_outbound(section_name, tags) {
    let chosen = as_string(object_or_empty(read_selected_outbounds())[section_name] || "");
    if (chosen == "" || chosen == xray_constants.XRAY_URLTEST_TAG)
        return "";
    for (let tag in tags)
        if (tag == chosen)
            return chosen;
    return "";
}

function xray_balancer_strategy(section) {
    let raw = lc(trim(option(section, "xray_balancer_strategy", "")));
    if (raw == "off" || raw == "disabled" || raw == "none")
        return "off";
    if (raw == "roundrobin" || raw == "round_robin")
        return "roundRobin";
    if (raw == "leastping" || raw == "least_ping")
        return "leastPing";
    if (raw == "leastload" || raw == "least_load")
        return "leastLoad";
    if (raw == "random" || raw == "auto" || raw == "")
        return "random";
    return "random";
}

function xray_probe_url(section) {
    let url = trim(option(section, "xray_probe_url", ""));
    if (url != "")
        return url;
    if (section_uses_urltest(section))
        return urltest_probe_url(section);
    return "https://www.gstatic.com/generate_204";
}

function xray_probe_interval(section) {
    let interval = trim(option(section, "xray_probe_interval", ""));
    if (match(interval, /^[0-9]+(ms|s|m|h)$/) != null)
        return interval;
    if (section_uses_urltest(section))
        return urltest_interval(section);
    return "3m";
}

function xray_probe_concurrency(section) {
    if (option(section, "xray_probe_concurrency", "") == "")
        return true;
    return bool_option(section, "xray_probe_concurrency", true);
}

function parse_unit_fraction(value, fallback) {
    value = trim(as_string(value));
    if (match(value, /^[0-9]+(\.[0-9]+)?$/) == null)
        return fallback;
    let parsed = null;
    try {
        parsed = json(value);
    }
    catch (e) {
        return fallback;
    }
    if (type(parsed) != "int" && type(parsed) != "double")
        return fallback;
    if (parsed < 0)
        return 0;
    if (parsed > 1)
        return 1;
    return parsed;
}

function least_load_settings(section) {
    let expected = int(option(section, "xray_leastload_expected", "1"));
    if (expected == null || expected < 1)
        expected = 1;
    if (expected > 16)
        expected = 16;
    let max_rtt = trim(option(section, "xray_leastload_max_rtt", "1s"));
    if (match(max_rtt, /^[0-9]+(ms|s|m|h)$/) == null)
        max_rtt = "1s";
    return {
        expected: expected,
        maxRTT: max_rtt,
        tolerance: parse_unit_fraction(option(section, "xray_leastload_tolerance", "0.5"), 0.5),
        baselines: [ max_rtt ]
    };
}

function section_fallback_request(section) {
    let raw = trim(option(section, "xray_fallback_target", ""));
    let tab = index(raw, "\t");
    if (tab <= 0)
        return null;
    let other = trim(substr(raw, 0, tab));
    let server = trim(substr(raw, tab + 1));
    if (other == "" || server == "" || other == as_string(section[".name"]))
        return null;
    return { section: other, server: server };
}

function strategy_needs_observatory(strategy, fallback) {
    return strategy == "leastPing" || strategy == "leastLoad" || fallback != null;
}

function ensure_observatory(config, section, tags) {
    if (type(config.observatory) != "object")
        config.observatory = {
            subjectSelector: [],
            probeUrl: xray_probe_url(section),
            probeInterval: xray_probe_interval(section),
            enableConcurrency: xray_probe_concurrency(section)
        };
    let seen = {};
    for (let existing in array_or_empty(config.observatory.subjectSelector))
        seen[as_string(existing)] = true;
    for (let tag in tags) {
        tag = as_string(tag);
        if (tag == "" || seen[tag])
            continue;
        let outbound = outbound_by_tag(config, tag);
        if (lc(as_string(object_or_empty(outbound).protocol || "")) == "loopback")
            continue;
        seen[tag] = true;
        push(config.observatory.subjectSelector, tag);
    }
}

function resolve_fallback_tag(nodes_map, request) {
    request = object_or_empty(request);
    let nodes = array_or_empty(nodes_map[as_string(request.section)]);
    let wanted = as_string(request.server);
    for (let node in nodes) {
        node = object_or_empty(node);
        if (as_string(node.tag) == wanted || as_string(node.name) == wanted)
            return as_string(node.tag);
    }
    return "";
}

function balancer_by_tag(config, tag) {
    for (let balancer in array_or_empty(object_or_empty(config.routing).balancers)) {
        balancer = object_or_empty(balancer);
        if (as_string(balancer.tag) == tag)
            return balancer;
    }
    return null;
}

function fallback_balancer_target(requests, section_name) {
    for (let item in array_or_empty(requests)) {
        item = object_or_empty(item);
        if (as_string(item.owner) == section_name && as_string(item.server) == "__balancer__")
            return as_string(item.section);
    }
    return "";
}

function fallback_balancer_cycle(requests, owner, target) {
    let seen = {};
    let current = target;
    while (current != "") {
        if (current == owner || seen[current])
            return true;
        seen[current] = true;
        current = fallback_balancer_target(requests, current);
    }
    return false;
}

function prepend_routing_rule(config, rule) {
    let old = array_or_empty(object_or_empty(config.routing).rules);
    if (type(config.routing) != "object")
        config.routing = { rules: [] };
    config.routing.rules = [];
    push(config.routing.rules, rule);
    for (let existing in old)
        push(config.routing.rules, existing);
}

function ensure_balancer_loopback(config, target_section) {
    let target = xray_constants.balancer_tag(target_section);
    if (balancer_by_tag(config, target) == null)
        return "";
    let loopback = "_bl_" + target;
    let found = false;
    for (let outbound in array_or_empty(config.outbounds)) {
        outbound = object_or_empty(outbound);
        if (as_string(outbound.tag) == loopback)
            found = true;
    }
    if (!found)
        push(config.outbounds, {
            tag: loopback,
            protocol: "loopback",
            settings: { inboundTag: loopback }
        });
    let ruled = false;
    for (let rule in array_or_empty(object_or_empty(config.routing).rules)) {
        rule = object_or_empty(rule);
        for (let tag in array_or_empty(rule.inboundTag))
            if (as_string(tag) == loopback)
                ruled = true;
    }
    if (!ruled)
        prepend_routing_rule(config, {
            type: "field",
            inboundTag: [ loopback ],
            balancerTag: target
        });
    return loopback;
}

function add_subscription_profile_group(config, taken, section, display, members) {
    if (type(config.routing) != "object")
        config.routing = { rules: [], balancers: [] };
    if (type(config.routing.balancers) != "array")
        config.routing.balancers = [];
    if (type(config.routing.rules) != "array")
        config.routing.rules = [];

    let tag = unique_tag(display, taken);
    taken[tag] = true;
    let balancer = unique_tag("_bg_" + tag, taken);
    taken[balancer] = true;
    push(config.routing.balancers, {
        tag: balancer,
        selector: members,
        strategy: { type: "leastPing" },
        fallbackTag: members[0]
    });
    push(config.outbounds, {
        tag: tag,
        protocol: "loopback",
        settings: { inboundTag: tag }
    });
    prepend_routing_rule(config, {
        type: "field",
        inboundTag: [ tag ],
        balancerTag: balancer
    });
    ensure_observatory(config, section, members);
    return { tag: tag, balancer: balancer };
}

function add_subscriptions(config, taken, section, tags, display_names, share_links, exclude_keys, member_tags, with_groups, group_details) {
    let section_name = as_string(section[".name"]);
    let urls = connections.subscription_urls(section);
    let fp_seq = 0;
    for (let i = 0; i < length(urls); i++) {
        let source_section = runtime_subscription.source_id(section_name, i + 1);
        if (!runtime_subscription.source_cache_is_current(
            source_section,
            urls[i],
            connections.subscription_user_agent(section, urls[i]),
            connections.subscription_hwid(section, urls[i])
        ))
            continue;

        let outbounds = runtime_subscription.read_source_outbounds(source_section);
        let node_prefix = trim(as_string(connections.subscription_node_prefix(section, urls[i])));
        let include_groups = with_groups !== false && connections.subscription_include_urltest_groups(section, urls[i]);
        let hide_members = connections.subscription_hide_urltest_group_outbounds(section, urls[i]);
        let hide_detour = connections.subscription_hide_detour_outbounds(section, urls[i]);
        if (!include_groups)
            hide_members = false;
        let refs = subscription_visibility(outbounds);
        let urltest_refs = object_or_empty(refs.urltest);
        let ir_tag = {};
        let prepared = {};
        let prepared_by_tag = {};
        for (let index = 0; index < length(outbounds); index++) {
            let outbound = outbounds[index];
            if (!is_leaf_ir(outbound))
                continue;
            let display = as_string(outbound.remark || outbound.tag || "server");
            if (node_prefix != "")
                display = node_prefix + " " + display;
            if (connections.subscription_name_excluded(section, display))
                continue;
            let source_tag = as_string(outbound.tag || "");
            let in_group = include_groups && source_tag != "" && urltest_refs[source_tag] == true;
            let hidden = subscription_leaf_hidden(outbound, refs, hide_members, hide_detour);
            let tag_base = display;
            if (in_group) {
                fp_seq++;
                tag_base = fp_member_base(display, fp_seq);
            }
            let tag = add_converted(config, taken, outbound, tag_base, display_names, display, section_mux_spec(section));
            if (tag == "")
                continue;
            ir_tag[source_tag] = tag;
            if (in_group && type(member_tags) == "array")
                push(member_tags, tag);
            prepared[as_string(index)] = {
                tag: tag,
                display: display,
                hidden: hidden,
                link: subscription_copy_link(outbound)
            };
            prepared_by_tag[tag] = prepared[as_string(index)];
        }

        for (let index = 0; index < length(outbounds); index++) {
            let outbound = outbounds[index];
            let prepared_leaf = prepared[as_string(index)];
            if (type(prepared_leaf) == "object") {
                if (prepared_leaf.hidden)
                    continue;
                push(tags, prepared_leaf.tag);
                if (type(share_links) == "object" && as_string(prepared_leaf.link) != "")
                    share_links[prepared_leaf.tag] = prepared_leaf.link;
                if (type(exclude_keys) == "object")
                    exclude_keys[prepared_leaf.tag] = "sub:" + prepared_leaf.display;
                continue;
            }
            if (!include_groups || !subscription_urltest_group(outbound))
                continue;
            let display = as_string(outbound.remark || outbound.tag || "urltest");
            if (node_prefix != "")
                display = node_prefix + " " + display;
            if (connections.subscription_name_excluded(section, display))
                continue;
            let members = [];
            let member_rows = [];
            let seen_member = {};
            for (let child in array_or_empty(outbound.outbounds)) {
                let mapped = as_string(ir_tag[as_string(child)] || "");
                if (mapped == "" || seen_member[mapped])
                    continue;
                seen_member[mapped] = true;
                push(members, mapped);
                let info = object_or_empty(prepared_by_tag[mapped]);
                let converted = outbound_by_tag(config, mapped);
                push(member_rows, {
                    tag: mapped,
                    name: as_string(info.display || mapped),
                    type: lc(as_string(object_or_empty(converted).protocol || "")),
                    link: as_string(info.link || "")
                });
            }
            if (length(members) == 0)
                continue;
            let created = add_subscription_profile_group(config, taken, section, display, members);
            let tag = as_string(type(created) == "object" ? created.tag : created);
            if (tag == "")
                continue;
            push(tags, tag);
            if (type(display_names) == "object")
                display_names[tag] = display;
            if (type(exclude_keys) == "object")
                exclude_keys[tag] = "sub:" + display;
            if (type(group_details) == "object" && group_details != null)
                group_details[tag] = {
                    members: member_rows,
                    url: xray_probe_url(section),
                    interval: xray_probe_interval(section),
                    balancer: as_string(type(created) == "object" ? created.balancer : "")
                };
        }
    }
}

function apply_balancer_fallbacks(config, nodes_map, requests) {
    requests = array_or_empty(requests);
    for (let item in requests) {
        item = object_or_empty(item);
        let owner = as_string(item.owner);
        let tag = "";
        if (as_string(item.server) == "__balancer__") {
            let target_section = as_string(item.section);
            if (fallback_balancer_cycle(requests, owner, target_section)) {
                warn("Xray fallback balancer for section '" + owner + "' would loop. Skipped\n");
                continue;
            }
            tag = ensure_balancer_loopback(config, target_section);
            if (tag == "") {
                warn("Xray fallback balancer for section '" + owner + "' was not found\n");
                continue;
            }
        }
        else {
            tag = resolve_fallback_tag(nodes_map, item);
            if (tag == "") {
                warn("Xray fallback server for section '" + owner + "' was not found\n");
                continue;
            }
        }
        for (let balancer in array_or_empty(object_or_empty(config.routing).balancers)) {
            if (type(balancer) != "object")
                continue;
            if (as_string(balancer.tag) != as_string(item.balancer))
                continue;
            let inside = false;
            for (let selected in array_or_empty(balancer.selector))
                if (as_string(selected) == tag)
                    inside = true;
            if (inside)
                continue;
            balancer.fallbackTag = tag;
        }
    }
}

function node_stream_security(stream) {
    let security = lc(as_string(object_or_empty(stream).security || ""));
    if (security == "none" || security == "zero" || security == "auto")
        return "";
    return security;
}

function node_stream_mask(stream) {
    let mask = object_or_empty(object_or_empty(stream).finalmask);
    for (let item in array_or_empty(mask.udp)) {
        let kind = lc(as_string(object_or_empty(item).type || ""));
        if (kind != "" && kind != "none")
            return kind;
    }
    for (let item in array_or_empty(mask.tcp)) {
        let kind = lc(as_string(object_or_empty(item).type || ""));
        if (kind != "" && kind != "none")
            return kind;
    }
    return "";
}

function outbound_connection_profile(outbound) {
    outbound = object_or_empty(outbound);
    let protocol = lc(as_string(outbound.protocol || ""));
    if (protocol == "" || protocol == "loopback" || protocol == "blackhole" || protocol == "freedom" || protocol == "dns")
        return null;
    let stream = object_or_empty(outbound.streamSettings);
    let network = lc(as_string(stream.network || ""));
    if (network == "" || network == "raw")
        network = "tcp";
    if (network == "hysteria")
        network = "quic";
    return {
        protocol: protocol,
        network: network,
        security: node_stream_security(stream),
        mask: node_stream_mask(stream)
    };
}

function common_member_profile(config, member_tags) {
    let protocol = "";
    let network = "";
    let security = "";
    let mask = "";
    let mask_same = true;
    let count = 0;
    for (let tag in array_or_empty(member_tags)) {
        tag = as_string(tag);
        if (tag == "")
            return null;
        let fingerprint = outbound_connection_profile(outbound_by_tag(config, tag));
        if (fingerprint == null)
            return null;
        if (count == 0) {
            protocol = fingerprint.protocol;
            network = fingerprint.network;
            security = fingerprint.security;
            mask = fingerprint.mask;
        }
        else if (protocol != fingerprint.protocol || network != fingerprint.network || security != fingerprint.security)
            return null;
        else if (mask != fingerprint.mask)
            mask_same = false;
        count++;
    }
    if (count == 0)
        return null;
    return {
        protocol: protocol,
        network: network,
        security: security,
        mask: mask_same ? mask : ""
    };
}

function loopback_member_profile(config, tag) {
    tag = as_string(tag);
    let balancer_tag = "";
    for (let rule in array_or_empty(object_or_empty(config.routing).rules)) {
        rule = object_or_empty(rule);
        let matched = false;
        for (let inbound in array_or_empty(rule.inboundTag))
            if (as_string(inbound) == tag)
                matched = true;
        if (matched && as_string(rule.balancerTag || "") != "")
            balancer_tag = as_string(rule.balancerTag);
    }
    if (balancer_tag == "")
        return null;
    for (let balancer in array_or_empty(object_or_empty(config.routing).balancers)) {
        balancer = object_or_empty(balancer);
        if (as_string(balancer.tag || "") != balancer_tag)
            continue;
        return common_member_profile(config, balancer.selector);
    }
    return null;
}

function apply_urltest_node_fields(node, group_details, tag) {
    let details = object_or_empty(object_or_empty(group_details)[as_string(tag)]);
    let members = array_or_empty(details.members);
    if (length(members) == 0)
        return node;
    node.urlTestMembers = members;
    node.urlTestUrl = as_string(details.url || "");
    node.urlTestInterval = as_string(details.interval || "");
    node.urlTestBalancer = as_string(details.balancer || "");
    return node;
}

function ensure_member_probe_ports(config, section_name, section_nodes, node_seq) {
    let have = {};
    for (let node in section_nodes)
        have[as_string(object_or_empty(node).tag || "")] = true;
    let next_index = length(section_nodes);
    for (let node in section_nodes) {
        for (let member in array_or_empty(object_or_empty(node).urlTestMembers)) {
            member = object_or_empty(member);
            let tag = as_string(member.tag || "");
            if (tag == "" || have[tag])
                continue;
            have[tag] = true;
            next_index++;
            let node_port = int(node_seq.next || xray_constants.XRAY_NODE_PORT_BASE);
            if (node_port < xray_constants.XRAY_NODE_PORT_BASE)
                node_port = xray_constants.XRAY_NODE_PORT_BASE;
            node_seq.next = node_port + 1;
            push(config.inbounds, socks_inbound(xray_constants.node_inbound_tag(section_name, next_index), node_port));
            push(config.routing.rules, {
                type: "field",
                inboundTag: [ xray_constants.node_inbound_tag(section_name, next_index) ],
                outboundTag: tag
            });
            member.port = node_port;
        }
    }
}

function section_speed_hash(section) {
    let name = as_string(section[".name"]);
    let hash = 0;
    let i = 0;
    while (i < length(name)) {
        hash = (hash * 33 + ord(substr(name, i, 1))) % 4095;
        i++;
    }
    if (hash < 1)
        hash = 1;
    return hash;
}

function section_wants_egress_mark(section) {
    if (option(section, "speed_limit_place", "") != "egress")
        return false;
    let action = option(section, "action", "");
    if (action == "block" || action == "zapret" || action == "zapret2" || action == "byedpi")
        return false;
    let down = trim(option(section, "speed_limit_down_mbit", ""));
    let up = trim(option(section, "speed_limit_up_mbit", ""));
    let shared = trim(option(section, "speed_limit_mbit", ""));
    return (match(down, /^[0-9]+$/) != null && int(down) > 0) ||
        (match(up, /^[0-9]+$/) != null && int(up) > 0) ||
        (down == "" && up == "" && match(shared, /^[0-9]+$/) != null && int(shared) > 0);
}

function egress_outbound_markable(outbound) {
    if (type(outbound) != "object")
        return false;
    let protocol = lc(as_string(outbound.protocol || ""));
    if (protocol == "" || protocol == "blackhole" || protocol == "loopback" || protocol == "dns")
        return false;
    if (protocol == "socks") {
        let settings = object_or_empty(outbound.settings);
        let address = lc(trim(as_string(settings.address || "")));
        if (address == "" && type(settings.servers) == "array" && length(settings.servers) > 0)
            address = lc(trim(as_string(object_or_empty(settings.servers[0]).address || "")));
        if (address == "127.0.0.1" || address == "::1" || address == "localhost")
            return false;
    }
    let mark = int(object_or_empty(object_or_empty(outbound.streamSettings).sockopt).mark || 0);
    if (mark >= 0x01000000 && mark < 0x03000000)
        return false;
    return true;
}

function apply_section_egress_mark(config, section, tags) {
    if (!section_wants_egress_mark(section))
        return;
    let mark = xray_constants.OUTBOUND_MARK + section_speed_hash(section);
    for (let tag in tags) {
        let outbound = outbound_by_tag(config, tag);
        if (!egress_outbound_markable(outbound))
            continue;
        if (type(outbound.streamSettings) != "object")
            outbound.streamSettings = {};
        if (type(outbound.streamSettings.sockopt) != "object")
            outbound.streamSettings.sockopt = {};
        outbound.streamSettings.sockopt.mark = mark;
    }
}

function subscription_download_pending(section) {
    let urls = connections.subscription_urls(section);
    if (length(urls) == 0)
        return false;
    let section_name = as_string(section[".name"]);
    for (let i = 0; i < length(urls); i++) {
        if (runtime_subscription.source_cache_is_current(
            runtime_subscription.source_id(section_name, i + 1),
            urls[i],
            connections.subscription_user_agent(section, urls[i]),
            connections.subscription_hwid(section, urls[i])
        ))
            return false;
    }
    return true;
}

function add_section(config, taken, section, ports, index, xray_sections, connection_sections, cascade, deferred, nodes_map, node_seq, fallback_requests) {
    let section_name = as_string(section[".name"]);
    let tags = [];
    let display_names = {};
    let exclude_keys = {};

    let manual_links = {};
    add_manual_links(config, taken, section, tags, display_names, exclude_keys, manual_links);
    let subscription_links = {};
    let subscription_from = length(tags);
    let profile_members = [];
    let group_details = {};
    add_subscriptions(config, taken, section, tags, display_names, subscription_links, exclude_keys, profile_members, true, group_details);
    let subscription_tags = {};
    for (let i = subscription_from; i < length(tags); i++)
        subscription_tags[as_string(tags[i])] = true;
    add_json_outbounds(config, taken, section, tags, display_names, exclude_keys);
    add_xdrive_outbounds(config, taken, section, tags, display_names, exclude_keys);
    add_interfaces(config, taken, section, tags, display_names, exclude_keys);
    let dial_tags = [];
    for (let tag in tags)
        push(dial_tags, tag);
    for (let tag in profile_members)
        push(dial_tags, tag);
    apply_section_detour(config, taken, section, dial_tags, xray_sections, connection_sections, cascade, deferred);
    let mask = section_finalmask_spec(section);
    if (mask != null) {
        for (let tag in dial_tags)
            xray_outbound.apply_tcp_finalmask(outbound_by_tag(config, tag), mask);
    }

    if (length(tags) == 0) {
        let waiting = subscription_download_pending(section);
        if (connections.outbound_excluded_signature(section) == "" && !waiting)
            generate_fail("xray section '" + section_name + "' has no usable outbounds");
        if (waiting)
            warn("xray: section '" + section_name + "' has no downloaded subscription yet; matching traffic will be blocked until it is downloaded\n");
        let tag = unique_tag(section_name + (waiting ? "-waiting" : "-excluded"), taken);
        taken[tag] = true;
        push(config.outbounds, { tag: tag, protocol: "blackhole", settings: {} });
        push(tags, tag);
    }

    let port = xray_constants.XRAY_SOCKS_PORT_BASE + index;
    push(config.inbounds, socks_inbound(xray_constants.inbound_tag(section_name), port));
    ports[section_name] = port;

    let inbound = xray_constants.inbound_tag(section_name);
    let pinned = chosen_section_outbound(section_name, tags);
    let strategy = xray_balancer_strategy(section);
    let fallback_req = (strategy == "leastPing" || strategy == "leastLoad") ? section_fallback_request(section) : null;
    let use_balancer = strategy != "off" && pinned == "" && (length(tags) > 1 || fallback_req != null);
    if (use_balancer) {
        let balancer = xray_constants.balancer_tag(section_name);
        let selector = [];
        for (let tag in tags)
            push(selector, tag);
        let balancer_cfg = {
            tag: balancer,
            selector: selector,
            strategy: { type: strategy }
        };
        if (strategy == "leastLoad")
            balancer_cfg.strategy.settings = least_load_settings(section);
        if (strategy == "leastPing" || strategy == "leastLoad")
            balancer_cfg.fallbackTag = tags[0];
        push(config.routing.balancers, balancer_cfg);
        push(config.routing.rules, {
            type: "field",
            inboundTag: [ inbound ],
            balancerTag: balancer
        });
        if (strategy_needs_observatory(strategy, fallback_req))
            ensure_observatory(config, section, tags);
        if (fallback_req != null && type(fallback_requests) == "array")
            push(fallback_requests, {
                owner: section_name,
                balancer: balancer,
                section: fallback_req.section,
                server: fallback_req.server
            });
    }
    else {
        push(config.routing.rules, {
            type: "field",
            inboundTag: [ inbound ],
            outboundTag: pinned != "" ? pinned : tags[0]
        });
    }

    let section_nodes = [];
    if (type(node_seq) != "object")
        node_seq = { next: xray_constants.XRAY_NODE_PORT_BASE };
    for (let i = 0; i < length(tags); i++) {
        let tag = as_string(tags[i]);
        let node_port = int(node_seq.next || xray_constants.XRAY_NODE_PORT_BASE);
        if (node_port < xray_constants.XRAY_NODE_PORT_BASE)
            node_port = xray_constants.XRAY_NODE_PORT_BASE;
        node_seq.next = node_port + 1;
        let node_inbound = xray_constants.node_inbound_tag(section_name, i + 1);
        push(config.inbounds, socks_inbound(node_inbound, node_port));
        push(config.routing.rules, {
            type: "field",
            inboundTag: [ node_inbound ],
            outboundTag: tag
        });
        let kind = "proxy";
        let outbound = outbound_by_tag(config, tag);
        let iface_name = "";
        if (lc(as_string(object_or_empty(outbound).protocol || "")) == "freedom") {
            kind = "iface";
            iface_name = trim(as_string(object_or_empty(object_or_empty(outbound.streamSettings).sockopt).interface || ""));
        }
        let stream = object_or_empty(object_or_empty(outbound).streamSettings);
        let network = lc(as_string(stream.network || ""));
        if (network == "raw")
            network = "tcp";
        if (network == "hysteria")
            network = "quic";
        let node_name = trim(as_string(display_names[tag] || ""));
        if (node_name == "")
            node_name = iface_name != "" ? iface_name : tag;
        let node_protocol = as_string(object_or_empty(outbound).protocol || "");
        if (lc(node_protocol) == "loopback") {
            node_protocol = "URLTest";
            network = "";
        }
        let group_profile = lc(node_protocol) == "urltest" ? loopback_member_profile(config, tag) : null;
        push(section_nodes, {
            tag: tag,
            port: node_port,
            name: node_name,
            kind: kind,
            protocol: node_protocol,
            network: network,
            security: node_stream_security(stream),
            mask: node_stream_mask(stream),
            groupProtocol: group_profile != null ? group_profile.protocol : "",
            groupNetwork: group_profile != null ? group_profile.network : "",
            groupSecurity: group_profile != null ? group_profile.security : "",
            groupMask: group_profile != null ? group_profile.mask : "",
            source: subscription_tags[tag] ? "subscription" : "",
            link: subscription_links[tag] || manual_links[tag] || "",
            excludeKey: exclude_keys[tag] || ""
        });
        section_nodes[length(section_nodes) - 1] = apply_urltest_node_fields(section_nodes[length(section_nodes) - 1], group_details, tag);
    }
    ensure_member_probe_ports(config, section_name, section_nodes, node_seq);
    nodes_map[section_name] = section_nodes;
    apply_section_egress_mark(config, section, dial_tags);
}

function enabled_xray_sections() {
    let result = [];
    if (!uci_core.available())
        return result;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        if (!connections.is_connections_action(option(section, "action", "")))
            continue;
        if (connections.proxy_core(section) != "xray")
            continue;
        push(result, section);
    }
    return result;
}

function enabled_connection_sections() {
    let result = [];
    if (!uci_core.available())
        return result;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        if (!connections.is_connections_action(option(section, "action", "")))
            continue;
        push(result, section);
    }
    return result;
}

function enabled_sections_any() {
    let result = [];
    if (!uci_core.available())
        return result;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        push(result, section);
    }
    return result;
}

function enabled_action_index(action_name, target_section) {
    let index = 0;
    let target = option(target_section, ".name", "");
    for (let section in enabled_sections_any()) {
        if (option(section, "action", "") != action_name)
            continue;
        index++;
        if (option(section, ".name", "") == target)
            return index;
    }
    return 0;
}

function list_values(section, key) {
    let value = object_or_empty(section)[key];
    if (type(value) == "array")
        return value;
    value = trim(as_string(value));
    if (value == "")
        return [];
    let result = [];
    for (let item in split(value, /[ \t\r\n,]+/)) {
        item = trim(as_string(item));
        if (item != "")
            push(result, item);
    }
    return result;
}

function csv_values(section, key, kind) {
    let raw = "";
    try {
        raw = connections.rule_condition_csv(section, key, kind);
    }
    catch (e) {
        raw = "";
    }
    let result = [];
    for (let item in split(as_string(raw), /[, \t\r\n]+/)) {
        item = trim(as_string(item));
        if (item != "")
            push(result, item);
    }
    return result;
}

function push_unique(result, value, seen) {
    value = trim(as_string(value));
    if (value == "")
        return;
    if (type(seen) == "object") {
        if (seen[value])
            return;
        seen[value] = true;
        push(result, value);
        return;
    }
    for (let existing in result) {
        if (as_string(existing) == value)
            return;
    }
    push(result, value);
}

function geosite_dat_present() {
    return xray_geodata.v2fly_geosite_present() || xray_geodata.allow_domains_dat_present();
}

function community_geosite(name) {
    return xray_geodata.community_ext_tag(name);
}

function section_converted_lists(section) {
    let cache_key = as_string(object_or_empty(section)[".name"] || "");
    if (cache_key != "" && type(converted_lists_cache[cache_key]) == "object")
        return converted_lists_cache[cache_key];

    let domains = [];
    let ips = [];
    let seen_domains = {};
    let seen_ips = {};
    let unmapped = false;
    let ruleset_refs = [];
    for (let community in connections.community_lists(section)) {
        let converted = { ok: false, domains: [], ips: [] };
        try {
            converted = xray_geodata.community_matchers(community);
        }
        catch (e) {
            converted = { ok: false, domains: [], ips: [] };
        }
        if (!converted.ok)
            unmapped = true;
        else {
            for (let value in array_or_empty(converted.domains))
                push_unique(domains, value, seen_domains);
            for (let value in array_or_empty(converted.ips))
                push_unique(ips, value, seen_ips);
        }
    }
    for (let reference in connections.rule_sets(section))
        push(ruleset_refs, reference);
    for (let reference in connections.rule_sets_with_subnets(section))
        push(ruleset_refs, reference);
    for (let reference in ruleset_refs) {
        let converted = { ok: false, domains: [], ips: [] };
        try {
            converted = xray_geodata.ruleset_matchers(reference);
        }
        catch (e) {
            converted = { ok: false, domains: [], ips: [] };
        }
        if (!converted.ok)
            unmapped = true;
        else {
            for (let value in array_or_empty(converted.domains))
                push_unique(domains, value, seen_domains);
            for (let value in array_or_empty(converted.ips))
                push_unique(ips, value, seen_ips);
        }
    }
    for (let reference in list_values(section, "domain_ip_lists")) {
        let converted = { ok: false, domains: [], ips: [] };
        try {
            converted = xray_geodata.list_file_matchers(reference);
        }
        catch (e) {
            converted = { ok: false, domains: [], ips: [] };
        }
        if (!converted.ok)
            unmapped = true;
        else {
            for (let value in array_or_empty(converted.domains))
                push_unique(domains, value, seen_domains);
            for (let value in array_or_empty(converted.ips))
                push_unique(ips, value, seen_ips);
        }
    }
    let result = { domains, ips, unmapped };
    if (cache_key != "")
        converted_lists_cache[cache_key] = result;
    return result;
}

function section_has_unmapped_domain_list(section) {
    return section_converted_lists(section).unmapped;
}

function usable_xray_matchers(values) {
    let result = [];
    let seen = {};
    for (let value in array_or_empty(values))
        if (xray_geodata.dat_matcher_usable(value))
            push_unique(result, value, seen);
    return result;
}

function as_xray_domain_matcher(kind, value) {
    value = trim(as_string(value));
    if (value == "")
        return "";
    if (index(value, "geosite:") == 0 || index(value, "ext:") == 0 ||
        index(value, "full:") == 0 || index(value, "domain:") == 0 ||
        index(value, "keyword:") == 0 || index(value, "regexp:") == 0)
        return value;
    if (kind == "domain")
        return "full:" + value;
    if (kind == "domain_keyword")
        return "keyword:" + value;
    if (kind == "domain_regex")
        return "regexp:" + value;
    return "domain:" + value;
}

function section_domain_matchers(section) {
    let result = [];
    let seen = {};
    for (let value in csv_values(section, "domain", "domains"))
        push_unique(result, as_xray_domain_matcher("domain", value), seen);
    for (let value in csv_values(section, "domain_suffix", "domains"))
        push_unique(result, as_xray_domain_matcher("domain_suffix", value), seen);
    for (let value in csv_values(section, "domain_keyword", "generic"))
        push_unique(result, as_xray_domain_matcher("domain_keyword", value), seen);
    for (let value in csv_values(section, "domain_regex", "generic"))
        push_unique(result, as_xray_domain_matcher("domain_regex", value), seen);

    for (let value in list_values(section, "domain"))
        push_unique(result, as_xray_domain_matcher("domain_suffix", value), seen);
    for (let value in list_values(section, "domain_suffix_text"))
        push_unique(result, as_xray_domain_matcher("domain_suffix", value), seen);
    for (let value in list_values(section, "domain_list"))
        push_unique(result, as_xray_domain_matcher("domain_suffix", value), seen);
    for (let value in section_converted_lists(section).domains)
        push_unique(result, as_xray_domain_matcher("domain_suffix", value), seen);
    return usable_xray_matchers(result);
}

function section_ip_matchers(section) {
    let result = [];
    let seen = {};
    for (let value in csv_values(section, "ip_cidr", "subnets"))
        push_unique(result, value, seen);
    for (let value in csv_values(section, "subnet", "subnets"))
        push_unique(result, value, seen);
    for (let key in [ "subnet", "ip_cidr", "user_subnet" ]) {
        for (let value in list_values(section, key))
            push_unique(result, value, seen);
        for (let value in list_values(section, key + "_text"))
            push_unique(result, value, seen);
    }
    for (let value in section_converted_lists(section).ips)
        push_unique(result, value, seen);
    return usable_xray_matchers(result);
}

function tproxy_inbound_tags() {
    return [
        xray_constants.XRAY_TPROXY_TAG,
        xray_constants.XRAY_TPROXY6_TAG,
        xray_constants.XRAY_TPROXY_FAKEIP_TAG,
        xray_constants.XRAY_TPROXY_FAKEIP6_TAG
    ];
}

function tproxy_inbound(tag, listen) {
    return {
        tag: as_string(tag),
        listen: as_string(listen),
        port: xray_constants.XRAY_TPROXY_PORT,
        protocol: "dokodemo-door",
        settings: {
            network: "tcp,udp",
            followRedirect: true
        },
        streamSettings: {
            sockopt: {
                tproxy: "tproxy"
            }
        },
        sniffing: {
            enabled: true,
            destOverride: [ "fakedns", "http", "tls", "quic" ],
            metadataOnly: false,
            routeOnly: true
        }
    };
}

function tproxy_fakeip_inbound(tag, listen) {
    return {
        tag: as_string(tag),
        listen: as_string(listen),
        port: xray_constants.XRAY_TPROXY_FAKEIP_PORT,
        protocol: "dokodemo-door",
        settings: {
            network: "tcp,udp",
            followRedirect: true
        },
        streamSettings: {
            sockopt: {
                tproxy: "tproxy"
            }
        },
        sniffing: {
            enabled: true,
            destOverride: [ "fakedns", "http", "tls", "quic" ],
            metadataOnly: false,
            routeOnly: false
        }
    };
}

function dns_inbound_at(tag, listen, port) {
    return {
        tag: as_string(tag),
        listen: as_string(listen),
        port: int(port),
        protocol: "dokodemo-door",
        settings: {
            address: "1.1.1.1",
            port: 53,
            network: "tcp,udp"
        }
    };
}

function dns_inbound() {
    return dns_inbound_at(
        xray_constants.XRAY_DNS_INBOUND_TAG,
        xray_constants.XRAY_DNS_LISTEN,
        xray_constants.XRAY_DNS_PORT
    );
}

function redirect_inbound() {
    return {
        tag: xray_constants.XRAY_REDIRECT_TAG,
        listen: xray_constants.XRAY_REDIRECT_LISTEN,
        port: xray_constants.XRAY_REDIRECT_PORT,
        protocol: "dokodemo-door",
        settings: {
            network: "tcp",
            followRedirect: true
        },
        sniffing: {
            enabled: true,
            destOverride: [ "fakedns", "http", "tls", "quic" ],
            metadataOnly: false,
            routeOnly: false
        }
    };
}

function dns_outbound() {
    return {
        protocol: "dns",
        tag: xray_constants.XRAY_DNS_OUTBOUND_TAG,
        settings: {
            nonIPQuery: "drop",
            blockTypes: [64, 65]
        },
        streamSettings: { sockopt: xray_outbound.sockopt() }
    };
}

function singbox_sidecar_outbound() {
    return {
        protocol: "socks",
        tag: xray_constants.SINGBOX_SIDECAR_TAG,
        settings: {
            address: xray_constants.SINGBOX_SIDECAR_LISTEN,
            port: xray_constants.SINGBOX_SIDECAR_PORT
        },
        streamSettings: {
            sockopt: xray_outbound.sockopt()
        }
    };
}

function router_traffic_section_name() {
    let settings = settings_section();
    if (!bool_option(settings, "route_router_traffic", false))
        return "";
    return option(settings, "route_router_traffic_section", "");
}

function settings_list(key, fallback) {
    let result = [];
    let value = object_or_empty(settings_section())[key];
    if (type(value) == "array") {
        for (let item in value) {
            item = trim(as_string(item));
            if (item != "")
                push(result, item);
        }
    }
    else {
        value = trim(as_string(value));
        if (value != "") {
            for (let item in split(value, /[ \t\r\n]+/)) {
                item = trim(as_string(item));
                if (item != "")
                    push(result, item);
            }
        }
    }
    if (length(result) == 0 && fallback != "")
        push(result, as_string(fallback));
    return result;
}

function xray_query_strategy() {
    let strategy = lc(option(settings_section(), "dns_strategy", "prefer_ipv4"));
    if (strategy == "ipv6_only")
        return "UseIPv6";
    if (strategy == "ipv4_only")
        return "UseIPv4";
    return "UseIP";
}

function xray_dial_strategy() {
    let strategy = lc(option(settings_section(), "dns_strategy", "prefer_ipv4"));
    if (strategy == "ipv6_only")
        return "UseIPv6";
    if (strategy == "ipv4_only")
        return "UseIPv4";
    if (strategy == "prefer_ipv6")
        return "UseIPv6v4";
    return "UseIPv4v6";
}

function apply_dial_strategy(config) {
    let strategy = xray_dial_strategy();
    let primary = false;
    try {
        primary = engine.is_xray_primary();
    }
    catch (e) {
        primary = false;
    }
    for (let outbound in array_or_empty(config.outbounds)) {
        let tag = as_string(outbound.tag || "");
        if (tag == xray_constants.SINGBOX_SIDECAR_TAG ||
            tag == xray_constants.XRAY_DNS_OUTBOUND_TAG ||
            tag == xray_constants.BLACKHOLE_TAG)
            continue;
        let protocol = lc(as_string(outbound.protocol || ""));
        if (protocol == "hysteria" || protocol == "loopback")
            continue;
        if (type(outbound.streamSettings) != "object")
            outbound.streamSettings = {};
        if (type(outbound.streamSettings.sockopt) != "object")
            outbound.streamSettings.sockopt = xray_outbound.sockopt();
        if (primary && protocol != "freedom" && protocol != "blackhole" && protocol != "dns") {
            outbound.streamSettings.sockopt.domainStrategy = "AsIs";
            continue;
        }
        if (protocol == "freedom" &&
            type(outbound.settings) == "object" &&
            as_string(outbound.settings.domainStrategy || "") != "") {
            // settings.domainStrategy is not what DialSystem reads. Without sockopt.domainStrategy
            // the router resolver answers FakeIP and the interface dials 198.18.
            let explicit = as_string(outbound.settings.domainStrategy);
            if (explicit == "UseIP")
                explicit = strategy;
            outbound.streamSettings.sockopt.domainStrategy = explicit;
            continue;
        }
        outbound.streamSettings.sockopt.domainStrategy = strategy;
        if (protocol == "freedom") {
            if (type(outbound.settings) != "object")
                outbound.settings = {};
            if (as_string(outbound.settings.domainStrategy || "") == "")
                outbound.settings.domainStrategy = strategy;
        }
    }
}

function dns_server_token(value) {
    value = trim(as_string(value));
    let hash = index(value, "#");
    if (hash > 0)
        value = trim(substr(value, 0, hash));
    let space = index(value, " ");
    if (space > 0)
        value = trim(substr(value, 0, space));
    return value;
}

function dns_certificate_token(value) {
    value = trim(as_string(value));
    let hash = index(value, "#");
    if (hash < 0)
        return "";
    return lc(trim(substr(value, hash + 1)));
}

function doh_hostname_for(value) {
    let host = lc(dns_server_token(value));
    if (host == "8.8.8.8" || host == "8.8.4.4")
        return "dns.google";
    if (host == "1.1.1.1" || host == "1.0.0.1" || host == "1.1.1.2")
        return "cloudflare-dns.com";
    if (host == "9.9.9.9" || host == "149.112.112.112")
        return "dns.quad9.net";
    if (host == "208.67.222.222" || host == "208.67.220.220")
        return "doh.opendns.com";
    if (host == "223.5.5.5" || host == "223.6.6.6")
        return "dns.alidns.com";
    if (host == "77.88.8.8" || host == "77.88.8.1")
        return "common.dot.dns.yandex.net";
    return "";
}

function dot_hostname_for(value) {
    let host = lc(dns_server_token(value));
    if (host == "8.8.8.8" || host == "8.8.4.4")
        return "dns.google";
    if (host == "1.1.1.1" || host == "1.0.0.1" || host == "1.1.1.2")
        return "one.one.one.one";
    if (host == "9.9.9.9" || host == "149.112.112.112")
        return "dns.quad9.net";
    if (host == "208.67.222.222" || host == "208.67.220.220")
        return "dns.opendns.com";
    if (host == "223.5.5.5" || host == "223.6.6.6")
        return "dns.alidns.com";
    if (host == "77.88.8.8" || host == "77.88.8.1")
        return "common.dot.dns.yandex.net";
    return "";
}

function doq_hostname_for(value) {
    let host = lc(dns_server_token(value));
    if (host == "9.9.9.9" || host == "149.112.112.112" || host == "dns.quad9.net")
        return "dns.quad9.net";
    if (host == "9.9.9.11" || host == "149.112.112.11" || host == "dns11.quad9.net")
        return "dns11.quad9.net";
    if (host == "223.5.5.5" || host == "223.6.6.6" || host == "dns.alidns.com")
        return "dns.alidns.com";
    if (host == "94.140.14.14" || host == "94.140.15.15" || host == "dns.adguard-dns.com")
        return "dns.adguard-dns.com";
    if (host == "94.140.14.140" || host == "94.140.15.141" || host == "unfiltered.adguard-dns.com")
        return "unfiltered.adguard-dns.com";
    if (host == "94.140.14.15" || host == "94.140.15.16" || host == "family.adguard-dns.com")
        return "family.adguard-dns.com";
    return "";
}

function doh3_hostname_for(value) {
    let host = lc(dns_server_token(value));
    if (host == "8.8.8.8" || host == "8.8.4.4" || host == "dns.google")
        return "dns.google";
    if (host == "1.1.1.1" || host == "1.0.0.1" || host == "cloudflare-dns.com")
        return "cloudflare-dns.com";
    if (host == "9.9.9.9" || host == "149.112.112.112" || host == "dns.quad9.net")
        return "dns.quad9.net";
    if (host == "9.9.9.11" || host == "149.112.112.11" || host == "dns11.quad9.net")
        return "dns11.quad9.net";
    if (host == "223.5.5.5" || host == "223.6.6.6" || host == "dns.alidns.com")
        return "dns.alidns.com";
    if (host == "94.140.14.14" || host == "94.140.15.15" || host == "dns.adguard-dns.com")
        return "dns.adguard-dns.com";
    if (host == "94.140.14.140" || host == "94.140.15.141" || host == "unfiltered.adguard-dns.com")
        return "unfiltered.adguard-dns.com";
    if (host == "94.140.14.15" || host == "94.140.15.16" || host == "family.adguard-dns.com")
        return "family.adguard-dns.com";
    return "";
}

// DoQ/DoH3 settings are IPs, same as DoH/DoT. Xray still needs the certificate
// name: quic+local uses that name as SNI, and dns.hosts pins it to this IP so
// the system lookup inside quic.DialAddr cannot come back as 198.18.
function dns_pinned_ip(name) {
    name = lc(trim(as_string(name)));
    if (name == "dns.quad9.net")
        return "9.9.9.9";
    if (name == "dns11.quad9.net")
        return "9.9.9.11";
    if (name == "dns.google")
        return "8.8.8.8";
    if (name == "cloudflare-dns.com" || name == "one.one.one.one")
        return "1.1.1.1";
    if (name == "dns.alidns.com")
        return "223.5.5.5";
    if (name == "dns.adguard-dns.com")
        return "94.140.14.14";
    if (name == "unfiltered.adguard-dns.com")
        return "94.140.14.140";
    if (name == "family.adguard-dns.com")
        return "94.140.14.15";
    if (name == "doh.opendns.com" || name == "dns.opendns.com")
        return "208.67.222.222";
    if (name == "common.dot.dns.yandex.net")
        return "77.88.8.8";
    return "";
}

function add_dns_host(hosts, name, ip) {
    name = trim(as_string(name));
    ip = dns_server_token(ip);
    if (name == "" || ip == "" || match(ip, /^[0-9.]+$/) == null)
        return;
    let existing = hosts[name];
    if (existing == null) {
        hosts[name] = ip;
        return;
    }
    if (type(existing) == "array") {
        push_unique(existing, ip);
        return;
    }
    if (as_string(existing) != ip)
        hosts[name] = [ existing, ip ];
}

function decorate_certificate_name(value, dns_type, extra_name) {
    extra_name = lc(trim(as_string(extra_name)));
    if (extra_name == "" || dns_certificate_token(value) != "")
        return as_string(value);
    let host = dns_server_token(value);
    if (match(host, /^[0-9]+(\.[0-9]+){3}$/) == null)
        return as_string(value);
    dns_type = lc(as_string(dns_type || ""));
    let known = "";
    if (dns_type == "doq")
        known = doq_hostname_for(host);
    else if (dns_type == "doh3")
        known = doh3_hostname_for(host);
    else if (dns_type == "dot")
        known = dot_hostname_for(host);
    else if (dns_type == "doh")
        known = doh_hostname_for(host);
    else
        return as_string(value);
    if (known != "")
        return as_string(value);
    return trim(as_string(value)) + "#" + extra_name;
}

function tls_dns_name(dns_type, value) {
    let host = dns_server_token(value);
    let mapped = "";
    dns_type = lc(as_string(dns_type || ""));
    if (dns_type == "doh")
        mapped = doh_hostname_for(host);
    else if (dns_type == "dot")
        mapped = dot_hostname_for(host);
    else if (dns_type == "doq")
        mapped = doq_hostname_for(host);
    else if (dns_type == "doh3")
        mapped = doh3_hostname_for(host);
    if (mapped == "")
        mapped = dns_certificate_token(value);
    return mapped != "" ? mapped : host;
}

function xray_dns_server_address(dns_type, value) {
    let named = tls_dns_name(dns_type, value);
    value = dns_server_token(value);
    if (value == "")
        return "";
    let existing = lc(runtime_url.scheme(value));
    if (existing == "https" || existing == "https+local" || existing == "h3" ||
        existing == "quic" || existing == "quic+local" ||
        existing == "tls" || existing == "tcp" || existing == "udp")
        return value;

    let host = trim(as_string(runtime_url.host(value)));
    if (host == "")
        host = value;
    let path = as_string(runtime_url.path(value));
    let port = as_string(runtime_url.port(value));
    dns_type = lc(as_string(dns_type || "udp"));
    if (dns_type == "doh" || dns_type == "doh3") {
        if (named != "")
            host = named;
        if (path == "" || path == "/")
            path = "/dns-query";
        return "https://" + host + path;
    }
    if (dns_type == "dot") {
        if (named != "")
            host = named;
        if (port == "")
            port = "853";
        return "tls://" + host + ":" + port;
    }
    if (dns_type == "doq") {
        if (named == "")
            named = host;
        if (port == "")
            port = "853";
        // Plain quic:// is not a DNS client. Xray only dials DoQ for quic+local://
        // and uses the URL host as SNI, so the certificate name has to stay here.
        return "quic+local://" + named + ":" + port;
    }
    return host;
}

function dns_action_tag(section_name) {
    return "dns-action-" + as_string(section_name);
}

function section_first_dns_server(section) {
    let values = list_values(section, "dns_server");
    if (length(values) > 0)
        return trim(as_string(values[0]));
    return option(section, "dns_server", "");
}

function collect_dns_action_servers(sections) {
    let servers = [];
    for (let section in array_or_empty(sections)) {
        if (option(section, "action", "") != "dns")
            continue;
        let domains = section_domain_matchers(section);
        if (length(domains) == 0)
            continue;
        let dns_type = option(section, "dns_type", "udp");
        let server_value = decorate_certificate_name(
            section_first_dns_server(section),
            dns_type,
            option(section, "dns_server_name", "")
        );
        let address = xray_dns_server_address(dns_type, server_value);
        if (address == "")
            continue;
        push(servers, {
            address: address,
            tag: dns_action_tag(option(section, ".name", "")),
            domains: domains,
            skipFallback: true,
            timeoutMs: 2000
        });
    }
    return servers;
}

function fake_dns_domain_usable(value) {
    value = trim(as_string(value));
    if (value == "")
        return false;
    return xray_geodata.dat_matcher_usable(value);
}

function fake_dns_alias_matcher(value) {
    value = trim(as_string(value));
    if (index(value, "domain:") == 0)
        return substr(value, 7);
    if (index(value, "full:") == 0)
        return substr(value, 5);
    return "";
}

function collect_byedpi_real_dns_domains(sections) {
    let domains = [];
    let seen = {};
    for (let section in array_or_empty(sections)) {
        if (option(section, "action", "") != "byedpi")
            continue;
        for (let value in section_domain_matchers(section)) {
            if (fake_dns_domain_usable(value))
                push_unique(domains, value, seen);
        }
    }
    return domains;
}

function dns_answer_is_route(section) {
    return option(section, "action", "") == "dns" && lc(option(section, "dns_answer", "real")) == "route";
}

function collect_routed_dns_domains(sections) {
    let blocked = {};
    let domains = [];
    let seen = {};
    for (let section in array_or_empty(sections)) {
        let action = option(section, "action", "");
        if (action == "bypass" || (action == "dns" && !dns_answer_is_route(section))) {
            for (let value in section_domain_matchers(section)) {
                value = trim(as_string(value));
                if (value != "")
                    blocked[value] = true;
            }
            continue;
        }
        if (!dns_answer_is_route(section))
            continue;
        for (let value in section_domain_matchers(section)) {
            value = trim(as_string(value));
            if (value == "" || blocked[value])
                continue;
            blocked[value] = true;
            if (fake_dns_domain_usable(value))
                push_unique(domains, value, seen);
        }
    }
    return domains;
}

function collect_fake_dns_domains(sections) {
    let domains = [];
    let seen = {};
    let unmapped = false;
    let claimed = {};
    let owned_dns = {};
    push_unique(domains, "full:fakeip.podkop.fyi", seen);
    push_unique(domains, "full:ip.podkop.fyi", seen);
    push_unique(domains, "full:use-application-dns.net", seen);
    for (let section in array_or_empty(sections)) {
        let claim_action = option(section, "action", "");
        if (claim_action != "dns" && claim_action != "byedpi")
            continue;
        for (let value in section_domain_matchers(section)) {
            value = trim(as_string(value));
            if (value == "" || owned_dns[value])
                continue;
            owned_dns[value] = true;
            claimed[value] = true;
        }
    }
    for (let section in array_or_empty(sections)) {
        let action = option(section, "action", "");
        if (action == "dns" || action == "bypass")
            continue;
        if (action != "block" && !connections.is_connections_action(action))
            continue;
        if (section_has_unmapped_domain_list(section))
            unmapped = true;
        for (let value in section_domain_matchers(section)) {
            if (claimed[value])
                continue;
            if (fake_dns_domain_usable(value))
                push_unique(domains, value, seen);
        }
    }
    return { domains, unmapped };
}

function push_interface_dial_dns(servers, domains, dns_type) {
    if (length(domains) == 0)
        return;
    let pinned = false;
    let settings_cert = option(settings_section(), "dns_certificate_name", "");
    let dial_type = option(settings_section(), "dns_type", "udp");
    for (let value in settings_list("dns_server", "8.8.8.8")) {
        value = decorate_certificate_name(value, dial_type, settings_cert);
        let address = xray_dns_server_address(dns_type, value);
        if (address == "")
            continue;
        push(servers, {
            address: address,
            tag: xray_constants.XRAY_DNS_REMOTE_TAG,
            domains: domains,
            skipFallback: true,
            disableCache: true,
            serveStale: false,
            timeoutMs: 2000
        });
        pinned = true;
        break;
    }
    if (!pinned)
        push(servers, {
            address: "8.8.8.8",
            tag: xray_constants.XRAY_DNS_REMOTE_TAG,
            domains: domains,
            skipFallback: true,
            disableCache: true,
            serveStale: false,
            timeoutMs: 2000
        });
}

function dns_cache_ttl() {
    let value = trim(option(settings_section(), "dns_rewrite_ttl", "60"));
    if (match(value, /^[0-9]+$/) == null)
        return 60;
    let ttl = int(value, 10);
    if (ttl == null || ttl < 0)
        return 60;
    if (ttl > 86400)
        return 86400;
    return ttl;
}

function dns_host_has_ip(hosts, name) {
    let existing = hosts[name];
    if (existing == null)
        return false;
    if (type(existing) == "array")
        return length(existing) > 0;
    return match(as_string(existing), /^[0-9]+(\.[0-9]+){3}$/) != null;
}

function remember_unpinned_dns_name(hosts, lookup_names, name) {
    name = lc(trim(as_string(name)));
    if (name == "" || match(name, /^[0-9.]+$/) != null || index(name, ":") >= 0)
        return;
    if (!dns_host_has_ip(hosts, name))
        lookup_names[name] = true;
}

function pin_custom_dns_hosts(hosts, lookup_names) {
    let pending = [];
    for (let name in lookup_names) {
        name = lc(trim(as_string(name)));
        if (name == "" || dns_host_has_ip(hosts, name))
            continue;
        let pinned = dns_pinned_ip(name);
        if (pinned != "") {
            add_dns_host(hosts, name, pinned);
            continue;
        }
        push(pending, name);
    }
    if (length(pending) == 0)
        return;
    let found = hostresolve.resolve_hosts(pending);
    for (let name in pending) {
        let ips = found[name];
        if (type(ips) != "array")
            continue;
        for (let ip in ips) {
            if (match(as_string(ip), /^[0-9]+(\.[0-9]+){3}$/) != null)
                add_dns_host(hosts, name, ip);
        }
    }
}

function dns_query_parallel() {
    if (lc(option(settings_section(), "dns_query_mode", "parallel")) != "sequential")
        return true;
    return length(settings_list("dns_server", "")) < 2 &&
        length(settings_list("bootstrap_dns_server", "")) < 2;
}

function primary_dns_config(sections) {
    let fake = collect_fake_dns_domains(sections);
    let dns_type = option(settings_section(), "dns_type", "udp");
    let servers = [];
    let routed_domains = collect_routed_dns_domains(sections);
    if (length(routed_domains) > 0) {
        push(servers, {
            address: "fakedns",
            domains: routed_domains,
            skipFallback: true,
            disableCache: true,
            serveStale: false
        });
    }
    for (let server in collect_dns_action_servers(sections))
        push(servers, server);
    let byedpi_domains = collect_byedpi_real_dns_domains(sections);
    if (length(byedpi_domains) > 0) {
        let pinned = false;
        let settings_cert = option(settings_section(), "dns_certificate_name", "");
        for (let value in settings_list("dns_server", "8.8.8.8")) {
            value = decorate_certificate_name(value, dns_type, settings_cert);
            let address = xray_dns_server_address(dns_type, value);
            if (address == "")
                continue;
            push(servers, {
                address: address,
                tag: xray_constants.XRAY_DNS_REMOTE_TAG,
                domains: byedpi_domains,
                skipFallback: true,
                timeoutMs: 2000
            });
            pinned = true;
            break;
        }
        if (!pinned)
            push(servers, {
                address: "8.8.8.8",
                tag: xray_constants.XRAY_DNS_REMOTE_TAG,
                domains: byedpi_domains,
                skipFallback: true,
                timeoutMs: 2000
            });
    }
    let fake_server = {
        address: "fakedns",
        skipFallback: true,
        disableCache: true,
        serveStale: false
    };
    if (length(fake.domains) > 0)
        fake_server.domains = fake.domains;
    push(servers, fake_server);
    // Freedom dials with FakeEnable off, so FakeDNS is skipped. disableFallbackIfMatch
    // would then return nothing. A second match on the real resolver supplies the IP
    // that an interface outbound sends out. disableCache keeps that IP away from clients.
    push_interface_dial_dns(servers, fake.domains, dns_type);

    let hosts = {
        "use-application-dns.net": "127.0.0.1",
        "mask.icloud.com": "127.0.0.1",
        "mask-h2.icloud.com": "127.0.0.1"
    };
    if (foreign_dns.enabled(settings_section())) {
        for (let name in foreign_dns.sinkhole_names(settings_section()))
            hosts[name] = "127.0.0.1";
    }
    let resolver_hosts = [];
    let lookup_names = {};
    let settings_cert = option(settings_section(), "dns_certificate_name", "");
    for (let value in settings_list("dns_server", "8.8.8.8")) {
        value = decorate_certificate_name(value, dns_type, settings_cert);
        let address = xray_dns_server_address(dns_type, value);
        if (address == "")
            continue;
        push(servers, {
            address: address,
            tag: xray_constants.XRAY_DNS_REMOTE_TAG,
            timeoutMs: 2000
        });
        let mapped = "";
        if (lc(dns_type) == "dot")
            mapped = dot_hostname_for(value);
        else if (lc(dns_type) == "doq")
            mapped = doq_hostname_for(value);
        else if (lc(dns_type) == "doh3")
            mapped = doh3_hostname_for(value);
        else
            mapped = doh_hostname_for(value);
        if (mapped != "") {
            push_unique(resolver_hosts, "full:" + mapped);
            add_dns_host(hosts, mapped, value);
            add_dns_host(hosts, mapped, dns_pinned_ip(mapped));
        }
        let scheme_host = trim(as_string(runtime_url.host(address)));
        if (scheme_host != "" && mapped != scheme_host &&
            match(scheme_host, /^[0-9.]+$/) == null && match(scheme_host, /:/) == null) {
            push_unique(resolver_hosts, "full:" + scheme_host);
            add_dns_host(hosts, scheme_host, value);
            add_dns_host(hosts, scheme_host, dns_pinned_ip(scheme_host));
        }
        remember_unpinned_dns_name(hosts, lookup_names, mapped);
        remember_unpinned_dns_name(hosts, lookup_names, scheme_host);
    }
    for (let section in array_or_empty(sections)) {
        if (option(section, "action", "") != "dns")
            continue;
        let section_type = option(section, "dns_type", "udp");
        let section_server = decorate_certificate_name(
            section_first_dns_server(section),
            section_type,
            option(section, "dns_server_name", "")
        );
        let section_address = xray_dns_server_address(section_type, section_server);
        let section_name = trim(as_string(runtime_url.host(section_address)));
        if (section_name != "" && match(section_name, /^[0-9.]+$/) == null && index(section_name, ":") < 0) {
            push_unique(resolver_hosts, "full:" + section_name);
            add_dns_host(hosts, section_name, dns_server_token(section_server));
            add_dns_host(hosts, section_name, dns_pinned_ip(section_name));
            remember_unpinned_dns_name(hosts, lookup_names, section_name);
        }
    }
    pin_custom_dns_hosts(hosts, lookup_names);
    if (length(servers) == 1)
        push(servers, { address: "8.8.8.8", tag: xray_constants.XRAY_DNS_REMOTE_TAG });

    for (let value in settings_list("bootstrap_dns_server", "77.88.8.8")) {
        let host = dns_server_token(value);
        if (host == "")
            continue;
        let entry = {
            address: host,
            tag: xray_constants.XRAY_DNS_BOOTSTRAP_TAG,
            skipFallback: true
        };
        if (length(resolver_hosts) > 0)
            entry.domains = resolver_hosts;
        push(servers, entry);
    }

    return {
        hosts,
        servers,
        queryStrategy: xray_query_strategy(),
        disableCache: false,
        disableFallbackIfMatch: true,
        enableParallelQuery: dns_query_parallel(),
        serveStale: true,
        serveExpiredTTL: dns_cache_ttl(),
        timeoutMs: 2000,
        fakedns: [
            { ipPool: xray_constants.FAKEIP_INET4_POOL, poolSize: 65535 },
            { ipPool: xray_constants.FAKEIP_INET6_ISSUED, poolSize: 65535 }
        ]
    };
}

function apply_primary_plane(config, taken) {
    push(config.inbounds, tproxy_inbound(xray_constants.XRAY_TPROXY_TAG, "0.0.0.0"));
    push(config.inbounds, tproxy_inbound(xray_constants.XRAY_TPROXY6_TAG, "::"));
    push(config.inbounds, tproxy_fakeip_inbound(xray_constants.XRAY_TPROXY_FAKEIP_TAG, "0.0.0.0"));
    push(config.inbounds, tproxy_fakeip_inbound(xray_constants.XRAY_TPROXY_FAKEIP6_TAG, "::"));
    push(config.inbounds, dns_inbound());
    push(config.inbounds, dns_inbound_at(
        xray_constants.XRAY_DNS_REDIR_TAG, "0.0.0.0", xray_constants.XRAY_DNS_REDIR_PORT
    ));
    push(config.inbounds, dns_inbound_at(
        xray_constants.XRAY_DNS_REDIR6_TAG, "::", xray_constants.XRAY_DNS_REDIR_PORT
    ));
    if (router_traffic_section_name() != "")
        push(config.inbounds, redirect_inbound());
    push(config.outbounds, dns_outbound());
    taken[xray_constants.XRAY_DNS_OUTBOUND_TAG] = true;

    config.dns = primary_dns_config(enabled_sections_any());

    push(config.routing.rules, {
        type: "field",
        inboundTag: [
            xray_constants.XRAY_DNS_INBOUND_TAG,
            xray_constants.XRAY_DNS_REDIR_TAG,
            xray_constants.XRAY_DNS_REDIR6_TAG
        ],
        outboundTag: xray_constants.XRAY_DNS_OUTBOUND_TAG
    });

    if (engine.need_singbox_sidecar()) {
        push(config.outbounds, singbox_sidecar_outbound());
        taken[xray_constants.SINGBOX_SIDECAR_TAG] = true;
    }
}

function section_socks_route_target(config, section_name) {
    let rule = target_inbound_rule(config, xray_constants.inbound_tag(section_name));
    if (type(rule) != "object")
        return null;
    let balancer = as_string(rule.balancerTag || "");
    if (balancer != "")
        return { balancerTag: balancer };
    let outbound = as_string(rule.outboundTag || "");
    if (outbound != "")
        return { outboundTag: outbound };
    return null;
}

function push_tproxy_rule(config, target, extra) {
    let rule = {
        type: "field",
        inboundTag: tproxy_inbound_tags()
    };
    if (target.balancerTag)
        rule.balancerTag = target.balancerTag;
    else
        rule.outboundTag = target.outboundTag;
    extra = object_or_empty(extra);
    for (let key in extra)
        rule[key] = extra[key];
    push(config.routing.rules, rule);
}

function plane_fallback_tag() {
    if (engine.need_singbox_sidecar())
        return xray_constants.SINGBOX_SIDECAR_TAG;
    if (bool_option(settings_section(), "capture_all", false) &&
        bool_option(settings_section(), "block_unmatched", false))
        return xray_constants.BLACKHOLE_TAG;
    return xray_constants.FREEDOM_TAG;
}

function ensure_singbox_fullroute_outbound(config, spec) {
    for (let outbound in array_or_empty(config.outbounds)) {
        if (type(outbound) == "object" && as_string(outbound.tag) == spec.outbound_tag)
            return;
    }
    push(config.outbounds, {
        protocol: "socks",
        tag: spec.outbound_tag,
        settings: {
            address: "127.0.0.1",
            port: spec.port
        },
        streamSettings: {
            sockopt: xray_outbound.sockopt()
        }
    });
}

function section_tproxy_target(config, section) {
    let name = option(section, ".name", "");
    if (name == "")
        return null;
    if (connections.proxy_core(section) == "xray")
        return section_socks_route_target(config, name);
    let spec = engine.fullroute_sidecar_spec(name);
    if (spec != null) {
        ensure_singbox_fullroute_outbound(config, spec);
        return { outboundTag: spec.outbound_tag };
    }
    return { outboundTag: xray_constants.SINGBOX_SIDECAR_TAG };
}

function section_policy_tproxy_target(section) {
    let action = option(section, "action", "");
    let name = option(section, ".name", "");
    if (action == "bypass")
        return { outboundTag: xray_constants.FREEDOM_TAG };
    if (action == "block")
        return { outboundTag: xray_constants.BLACKHOLE_TAG };
    if (action == "byedpi" || action == "zapret" || action == "zapret2")
        return { outboundTag: xray_constants.outbound_tag(name) };
    return null;
}

function usable_source_token(value) {
    value = trim(as_string(value));
    let hash = index(value, "#");
    if (hash >= 0)
        value = trim(substr(value, 0, hash));
    let slash = index(value, "//");
    if (slash >= 0)
        value = trim(substr(value, 0, slash));
    if (match(value, /^[0-9A-Fa-f:.]+(\/[0-9]+)?$/) == null)
        return "";
    return value;
}

function section_source_list(section, key) {
    let result = [];
    for (let value in csv_values(section, key, "subnets"))
        push_unique(result, usable_source_token(value));
    for (let value in list_values(section, key))
        push_unique(result, usable_source_token(value));
    for (let value in list_values(section, key + "_text"))
        push_unique(result, usable_source_token(value));
    return result;
}

function source_list_without(sources, denied) {
    let skip = {};
    for (let item in denied)
        skip[trim(as_string(item))] = true;
    let result = [];
    for (let item in sources) {
        if (skip[trim(as_string(item))])
            continue;
        push(result, item);
    }
    return result;
}

function source_host(value) {
    value = trim(as_string(value));
    let slash = index(value, "/");
    if (slash >= 0)
        value = trim(substr(value, 0, slash));
    return value;
}

function source_prefix(value, fallback) {
    value = trim(as_string(value));
    let slash = index(value, "/");
    if (slash < 0)
        return fallback;
    let raw = trim(substr(value, slash + 1));
    if (match(raw, /^[0-9]+$/) == null)
        return -1;
    return int(raw);
}

function ipv4_number(text) {
    let parts = split(trim(text), ".");
    if (length(parts) != 4)
        return -1;
    let value = 0;
    for (let part in parts) {
        if (match(part, /^[0-9]+$/) == null)
            return -1;
        let n = int(part);
        if (n < 0 || n > 255)
            return -1;
        value = value * 256 + n;
    }
    return value;
}

function ipv4_in_cidr(ip, rule) {
    let bits = source_prefix(rule, 32);
    let host = ipv4_number(ip);
    let network = ipv4_number(source_host(rule));
    if (host < 0 || network < 0 || bits < 0 || bits > 32)
        return false;
    if (bits == 0)
        return true;
    let shift = 32 - bits;
    return (host >> shift) == (network >> shift);
}

function hex_value(text) {
    text = lc(trim(text));
    if (text == "" || length(text) > 4)
        return -1;
    let digits = "0123456789abcdef";
    let value = 0;
    let i = 0;
    while (i < length(text)) {
        let pos = index(digits, substr(text, i, 1));
        if (pos < 0)
            return -1;
        value = value * 16 + pos;
        i++;
    }
    return value;
}

function ipv6_hextets(text) {
    text = lc(trim(text));
    let zone = index(text, "%");
    if (zone >= 0)
        text = substr(text, 0, zone);
    if (text == "" || index(text, ".") >= 0)
        return [];
    let dbl = index(text, "::");
    let head = [];
    let tail = [];
    if (dbl >= 0) {
        if (index(substr(text, dbl + 2), "::") >= 0)
            return [];
        let left = dbl == 0 ? "" : substr(text, 0, dbl);
        let right = substr(text, dbl + 2);
        if (left != "")
            head = split(left, ":");
        if (right != "")
            tail = split(right, ":");
    }
    else
        head = split(text, ":");
    let missing = dbl >= 0 ? 8 - length(head) - length(tail) : 0;
    if (missing < 0 || (dbl < 0 && length(head) != 8))
        return [];
    let out = [];
    for (let part in head) {
        let n = hex_value(part);
        if (n < 0)
            return [];
        push(out, n);
    }
    let i = 0;
    while (i < missing) {
        push(out, 0);
        i++;
    }
    for (let part in tail) {
        let n = hex_value(part);
        if (n < 0)
            return [];
        push(out, n);
    }
    if (length(out) != 8)
        return [];
    return out;
}

function ipv6_in_cidr(ip, rule) {
    let bits = source_prefix(rule, 128);
    let host = ipv6_hextets(ip);
    let network = ipv6_hextets(source_host(rule));
    if (length(host) != 8 || length(network) != 8 || bits < 0 || bits > 128)
        return false;
    let i = 0;
    while (i < 8) {
        let take = bits - i * 16;
        if (take >= 16) {
            if (host[i] != network[i])
                return false;
        }
        else if (take > 0) {
            let shift = 16 - take;
            return (host[i] >> shift) == (network[i] >> shift);
        }
        else
            return true;
        i++;
    }
    return true;
}

function source_listed(candidate, rules) {
    candidate = usable_source_token(candidate);
    if (candidate == "")
        return false;
    let host = source_host(candidate);
    let v6 = index(host, ":") >= 0;
    for (let rule in rules) {
        rule = usable_source_token(rule);
        if (rule == "")
            continue;
        let rule_host = source_host(rule);
        if ((index(rule_host, ":") >= 0) != v6)
            continue;
        if (v6) {
            if (ipv6_in_cidr(host, rule))
                return true;
        }
        else if (ipv4_in_cidr(host, rule))
            return true;
    }
    return false;
}

function sources_accepted_by(candidates, allow, deny) {
    let result = [];
    for (let ip in candidates) {
        if (source_listed(ip, deny))
            continue;
        if (length(allow) > 0 && !source_listed(ip, allow))
            continue;
        push_unique(result, ip);
    }
    return result;
}

function apply_section_tproxy_matchers(config, section, target) {
    if (target == null)
        return;
    let domains = section_domain_matchers(section);
    let ips = section_ip_matchers(section);
    if (length(domains) > 0)
        push_tproxy_rule(config, target, { domain: domains });
    if (length(ips) > 0)
        push_tproxy_rule(config, target, { ip: ips });
}

function matcher_plan(section, target) {
    if (target == null)
        return null;
    let domains = section_domain_matchers(section);
    let ips = section_ip_matchers(section);
    if (length(domains) == 0 && length(ips) == 0)
        return null;
    return {
        section: section,
        target: target,
        domains: domains,
        ips: ips,
        allow: section_source_list(section, "source_ip_cidr"),
        deny: section_source_list(section, "excluded_source_ips")
    };
}

function push_scoped_matcher(config, target, kind, values, sources) {
    if (length(values) == 0)
        return;
    let extra = {};
    extra[kind] = values;
    if (sources != null) {
        if (length(sources) == 0)
            return;
        extra.source = sources;
    }
    push_tproxy_rule(config, target, extra);
}

function emit_source_catch(config, target, sources) {
    if (target == null || length(sources) == 0)
        return;
    // Throw this device's temporary DNS addresses away before the catch-all.
    // Otherwise the section would dial 198.18 and the connection breaks.
    push_tproxy_rule(config, { outboundTag: xray_constants.BLACKHOLE_TAG }, {
        source: sources,
        ip: [
            xray_constants.FAKEIP_INET4_RANGE,
            xray_constants.FAKEIP_INET6_RANGE,
            xray_constants.FAKEIP_INET6_ISSUED
        ]
    });
    push_tproxy_rule(config, target, { source: sources });
}

// A full route that sits at this plan already owns some of the excluded
// devices. Send those devices there now, so this section's domain rule
// cannot keep them and they are not forced straight to direct.
function emit_captured_walls(config, pending, walls, at_plan) {
    let left = [];
    for (let ip in pending)
        push(left, ip);
    for (let wall in walls) {
        if (wall.before != at_plan)
            continue;
        let taken = [];
        let kept = [];
        for (let ip in left) {
            if (source_listed(ip, wall.sources))
                push(taken, ip);
            else
                push(kept, ip);
        }
        emit_source_catch(config, wall.target, taken);
        left = kept;
        if (length(left) == 0)
            return left;
    }
    return left;
}

// only_index emits one plan. later plans stay visible so an excluded device
// can be copied forward. walls are full routes that already captured a source:
// the copy must not jump over them to a section below.
function emit_matcher_plans(config, plans, only_index, walls) {
    let total = length(plans);
    let i = 0;
    let stop = total;
    if (only_index != null) {
        i = only_index;
        stop = only_index + 1;
        if (i < 0 || i >= total)
            return;
    }
    walls = array_or_empty(walls);
    while (i < stop) {
        let plan = plans[i];
        let deny = plan.deny;
        if (length(deny) > 0) {
            let pending = deny;
            let j = i + 1;
            while (j <= total && length(pending) > 0) {
                pending = emit_captured_walls(config, pending, walls, j);
                if (j >= total || length(pending) == 0)
                    break;
                let later = plans[j];
                let accepted = sources_accepted_by(pending, later.allow, later.deny);
                if (length(accepted) > 0) {
                    push_scoped_matcher(config, later.target, "domain", later.domains, accepted);
                    push_scoped_matcher(config, later.target, "ip", later.ips, accepted);
                }
                j++;
            }
            let fallback = { outboundTag: plane_fallback_tag() };
            push_scoped_matcher(config, fallback, "domain", plan.domains, pending);
            push_scoped_matcher(config, fallback, "ip", plan.ips, pending);
        }
        if (length(plan.allow) > 0) {
            let allow = source_list_without(plan.allow, deny);
            push_scoped_matcher(config, plan.target, "domain", plan.domains, allow);
            push_scoped_matcher(config, plan.target, "ip", plan.ips, allow);
        }
        else
            apply_section_tproxy_matchers(config, plan.section, plan.target);
        i++;
    }
}

// One IPv4 address removed from a prefix needs at most 32 pieces
// (128 for IPv6). Several devices in a wide network need more, so the
// guard is higher. Past it the original network is kept unchanged.
const SOURCE_PUNCH_LIMIT = 512;

function copy_words(words) {
    let out = [];
    for (let word in words)
        push(out, word);
    return out;
}

function mask_words(words, bits) {
    let out = copy_words(words);
    let i = 0;
    while (i < 8) {
        let start = i * 16;
        if (bits <= start)
            out[i] = 0;
        else if (bits < start + 16) {
            let shift = 16 - (bits - start);
            out[i] = (out[i] >> shift) << shift;
        }
        i++;
    }
    return out;
}

function parse_source_prefix(value) {
    value = usable_source_token(value);
    if (value == "")
        return null;
    let host = source_host(value);
    let v6 = index(host, ":") >= 0;
    let maxbits = v6 ? 128 : 32;
    let bits = source_prefix(value, maxbits);
    if (bits < 0 || bits > maxbits)
        return null;
    if (v6) {
        let words = ipv6_hextets(host);
        if (length(words) != 8)
            return null;
        return {
            v6: true,
            bits: bits,
            words: mask_words(words, bits)
        };
    }
    let addr = ipv4_number(host);
    if (addr < 0)
        return null;
    if (bits == 0)
        addr = 0;
    else
        addr = (addr >> (32 - bits)) << (32 - bits);
    return {
        v6: false,
        bits: bits,
        addr: addr
    };
}

function prefix_same(a, b, bits) {
    if (a.v6) {
        let i = 0;
        while (i < 8) {
            let start = i * 16;
            if (bits <= start)
                return true;
            if (bits >= start + 16) {
                if (a.words[i] != b.words[i])
                    return false;
            }
            else {
                let shift = 16 - (bits - start);
                return (a.words[i] >> shift) == (b.words[i] >> shift);
            }
            i++;
        }
        return true;
    }
    if (bits <= 0)
        return true;
    if (bits >= 32)
        return a.addr == b.addr;
    let shift = 32 - bits;
    return (a.addr >> shift) == (b.addr >> shift);
}

function prefix_overlaps(a, b) {
    if (a.v6 != b.v6)
        return false;
    if (a.bits <= b.bits)
        return prefix_same(a, b, a.bits);
    return prefix_same(a, b, b.bits);
}

function prefix_covers(outer, inner) {
    if (outer.v6 != inner.v6)
        return false;
    if (inner.bits < outer.bits)
        return false;
    return prefix_same(outer, inner, outer.bits);
}

function split_source_prefix(base) {
    if (base.v6) {
        if (base.bits >= 128)
            return [];
        let bit = base.bits;
        let right_words = copy_words(base.words);
        let word = int(bit / 16);
        let offset = bit % 16;
        right_words[word] = right_words[word] | (1 << (15 - offset));
        return [
            { v6: true, bits: bit + 1, words: copy_words(base.words) },
            { v6: true, bits: bit + 1, words: right_words }
        ];
    }
    if (base.bits >= 32)
        return [];
    let child = base.bits + 1;
    let half = 1 << (32 - child);
    return [
        { v6: false, bits: child, addr: base.addr },
        { v6: false, bits: child, addr: base.addr + half }
    ];
}

function format_source_prefix(prefix) {
    if (prefix.v6) {
        let text = "";
        let i = 0;
        for (let word in prefix.words) {
            if (i > 0)
                text = text + ":";
            text = text + sprintf("%x", word);
            i++;
        }
        if (prefix.bits == 128)
            return text;
        return text + "/" + prefix.bits;
    }
    let text = ((prefix.addr >> 24) & 255) + "." +
        ((prefix.addr >> 16) & 255) + "." +
        ((prefix.addr >> 8) & 255) + "." +
        (prefix.addr & 255);
    if (prefix.bits == 32)
        return text;
    return text + "/" + prefix.bits;
}

function append_prefix_minus(pieces, base, hole, limit) {
    if (!prefix_overlaps(base, hole)) {
        if (length(pieces) >= limit)
            return false;
        push(pieces, base);
        return true;
    }
    if (prefix_covers(hole, base))
        return true;
    let children = split_source_prefix(base);
    if (length(children) != 2) {
        if (length(pieces) >= limit)
            return false;
        push(pieces, base);
        return true;
    }
    if (!append_prefix_minus(pieces, children[0], hole, limit))
        return false;
    return append_prefix_minus(pieces, children[1], hole, limit);
}

// Xray source lists cannot say "this network except these addresses".
// Exact matches are already removed. A narrower exclusion inside a fully
// routed network is punched out here. No exclusions, or none inside the
// network, leaves the original text untouched.
function sources_punched_by_exclusions(sources, denied) {
    if (length(denied) == 0 || length(sources) == 0)
        return sources;
    let holes = [];
    for (let item in denied) {
        let hole = parse_source_prefix(item);
        if (hole != null)
            push(holes, hole);
    }
    if (length(holes) == 0)
        return sources;
    let result = [];
    for (let source in sources) {
        let base = parse_source_prefix(source);
        if (base == null) {
            push_unique(result, source);
            continue;
        }
        let pieces = [ base ];
        let failed = false;
        for (let hole in holes) {
            if (hole.v6 != base.v6)
                continue;
            let next = [];
            for (let piece in pieces) {
                if (!append_prefix_minus(next, piece, hole, SOURCE_PUNCH_LIMIT)) {
                    failed = true;
                    break;
                }
            }
            if (failed || length(next) > SOURCE_PUNCH_LIMIT) {
                failed = true;
                break;
            }
            pieces = next;
        }
        if (failed) {
            warn("forkop: fully routed ", source, " was not split: excluding addresses inside it needs more than ", SOURCE_PUNCH_LIMIT, " pieces\n");
            push_unique(result, source);
            continue;
        }
        if (length(pieces) == 1 && pieces[0].bits == base.bits) {
            push_unique(result, source);
            continue;
        }
        for (let piece in pieces)
            push_unique(result, format_source_prefix(piece));
    }
    return result;
}

function section_tproxy_source_list(section) {
    let sources = [];
    for (let value in list_values(section, "fully_routed_ips"))
        push_unique(sources, value);
    let denied = section_source_list(section, "excluded_source_ips");
    sources = source_list_without(sources, denied);
    return sources_punched_by_exclusions(sources, denied);
}

function apply_section_tproxy_sources(config, section, target) {
    if (target == null)
        return;
    let sources = section_tproxy_source_list(section);
    if (length(sources) == 0)
        return;
    // SOCKS into the shared sing-box inbound hides the LAN address, so a
    // source rule there never matches. Give this section its own entrance.
    if (engine.is_xray_primary() && connections.proxy_core(section) == "sing-box") {
        let spec = engine.fullroute_sidecar_spec(option(section, ".name", ""));
        if (spec != null) {
            ensure_singbox_fullroute_outbound(config, spec);
            emit_source_catch(config, { outboundTag: spec.outbound_tag }, sources);
            return;
        }
    }
    emit_source_catch(config, target, sources);
}

function tproxy_pin_inbound(tag, listen, port) {
    let inbound = tproxy_inbound(tag, listen);
    inbound.port = int(port);
    return inbound;
}

function apply_section_resolved_pins(config) {
    if (!engine.is_xray_primary())
        return;
    for (let spec in xray_constants.section_pin_specs()) {
        spec = object_or_empty(spec);
        let name = as_string(spec.name || "");
        if (name == "")
            continue;
        let section = null;
        for (let item in enabled_sections_any()) {
            if (option(item, ".name", "") == name) {
                section = item;
                break;
            }
        }
        if (section == null)
            continue;
        let target = section_policy_tproxy_target(section);
        if (target == null)
            target = section_tproxy_target(config, section);
        if (target == null)
            continue;
        let port = int(spec.port || 0);
        if (port <= 0)
            continue;
        push(config.inbounds, tproxy_pin_inbound(xray_constants.section_pin_tag(name), "0.0.0.0", port));
        push(config.inbounds, tproxy_pin_inbound(xray_constants.section_pin6_tag(name), "::", port));
        let rule = {
            type: "field",
            inboundTag: [
                xray_constants.section_pin_tag(name),
                xray_constants.section_pin6_tag(name)
            ]
        };
        if (target.balancerTag)
            rule.balancerTag = target.balancerTag;
        else
            rule.outboundTag = target.outboundTag;
        push(config.routing.rules, rule);
    }
}

function apply_primary_tproxy_routes(config, xray_sections) {
    apply_section_resolved_pins(config);
    // Sections run in the order they appear in the list. At each section a
    // fully routed device is taken, service addresses first, and only then
    // that section's domains. A lower section does not see the device.
    let queue = [];
    let saw_connection = false;
    for (let section in enabled_sections_any()) {
        let target = section_policy_tproxy_target(section);
        if (target == null && connections.is_connections_action(option(section, "action", ""))) {
            saw_connection = true;
            target = section_tproxy_target(config, section);
        }
        if (target != null)
            push(queue, [ section, target ]);
    }
    if (!saw_connection) {
        for (let section in array_or_empty(xray_sections)) {
            let name = option(section, ".name", "");
            if (name == "")
                continue;
            let target = section_tproxy_target(config, section);
            if (target != null)
                push(queue, [ section, target ]);
        }
    }

    let plans = [];
    let plan_index = [];
    let walls = [];
    for (let item in queue) {
        let sources = section_tproxy_source_list(item[0]);
        let plan = matcher_plan(item[0], item[1]);
        let at = -1;
        if (plan != null) {
            at = length(plans);
            push(plans, plan);
        }
        push(plan_index, at);
        if (length(sources) > 0) {
            let before = at;
            if (before < 0)
                before = length(plans);
            push(walls, { before: before, sources: sources, target: item[1] });
        }
    }

    let i = 0;
    while (i < length(queue)) {
        apply_section_tproxy_sources(config, queue[i][0], queue[i][1]);
        if (plan_index[i] >= 0)
            emit_matcher_plans(config, plans, plan_index[i], walls);
        i++;
    }

    push(config.routing.rules, {
        type: "field",
        inboundTag: tproxy_inbound_tags(),
        ip: [
            xray_constants.FAKEIP_INET4_RANGE,
            xray_constants.FAKEIP_INET6_RANGE,
            xray_constants.FAKEIP_INET6_ISSUED
        ],
        outboundTag: xray_constants.BLACKHOLE_TAG
    });

    push(config.routing.rules, {
        type: "field",
        inboundTag: tproxy_inbound_tags(),
        domain: [ "full:fakeip.podkop.fyi", "full:use-application-dns.net" ],
        outboundTag: xray_constants.FREEDOM_TAG
    });

    push(config.routing.rules, {
        type: "field",
        inboundTag: tproxy_inbound_tags(),
        outboundTag: plane_fallback_tag()
    });
}

function singbox_forced_outbound(config, section_name) {
    if (!engine.is_xray_primary())
        return null;
    let spec = engine.fullroute_sidecar_spec(section_name);
    if (spec == null)
        return null;
    ensure_singbox_fullroute_outbound(config, spec);
    return { outboundTag: spec.outbound_tag };
}

function dns_proxy_target(config) {
    let settings = settings_section();
    if (!bool_option(settings, "dns_detour_enabled", false))
        return { outboundTag: xray_constants.FREEDOM_TAG };
    let name = option(settings, "dns_detour_section", "");
    if (name == "")
        return { outboundTag: xray_constants.FREEDOM_TAG };
    // A sing-box section has no Xray inbound. The shared sidecar would route
    // 8.8.8.8 by destination and miss the selected section.
    let forced = singbox_forced_outbound(config, name);
    if (forced != null)
        return forced;
    let target = section_socks_route_target(config, name);
    if (target != null)
        return target;
    return { outboundTag: plane_fallback_tag() };
}

function apply_router_traffic_route(config) {
    let name = router_traffic_section_name();
    if (name == "")
        return;
    let rule = {
        type: "field",
        inboundTag: [ xray_constants.XRAY_REDIRECT_TAG ]
    };
    let target = section_socks_route_target(config, name);
    if (target == null)
        target = { outboundTag: plane_fallback_tag() };
    if (target.balancerTag)
        rule.balancerTag = target.balancerTag;
    else
        rule.outboundTag = as_string(target.outboundTag || plane_fallback_tag());
    prepend_routing_rule(config, rule);
}

function excluded_real_dns_wanted() {
    if (!engine.is_xray_primary())
        return false;
    if (lc(option(settings_section(), "routing_excluded_dns", "provider")) != "engine")
        return false;
    return length(settings_list("routing_excluded_ips", "")) > 0;
}

function excluded_real_dns_host() {
    for (let value in settings_list("dns_server", "77.88.8.8")) {
        let token = dns_server_token(value);
        if (match(token, /^[0-9]+(\.[0-9]+){3}$/) != null)
            return token;
        let host = trim(as_string(runtime_url.host(token)));
        if (match(host, /^[0-9]+(\.[0-9]+){3}$/) != null)
            return host;
        let pinned = dns_pinned_ip(host != "" ? host : token);
        if (pinned == "")
            pinned = dns_pinned_ip(doh_hostname_for(token));
        if (pinned == "")
            pinned = dns_pinned_ip(dot_hostname_for(token));
        if (pinned != "")
            return pinned;
    }
    return "77.88.8.8";
}

function excluded_real_dns_inbound(tag, listen) {
    return {
        tag: tag,
        listen: listen,
        port: xray_constants.XRAY_DNS_EXCLUDED_PORT,
        protocol: "dokodemo-door",
        settings: {
            address: excluded_real_dns_host(),
            port: 53,
            network: "tcp,udp"
        }
    };
}

// Xray's DNS module always answers through FakeDNS when that server matches the
// domain, and it cannot skip FakeDNS for one source. Excluded devices are sent
// to this inbound instead, which forwards the query to the configured resolver.
function apply_excluded_real_dns(config) {
    if (!excluded_real_dns_wanted())
        return;
    push(config.inbounds, excluded_real_dns_inbound(xray_constants.XRAY_DNS_EXCLUDED_TAG, "0.0.0.0"));
    push(config.inbounds, excluded_real_dns_inbound(xray_constants.XRAY_DNS_EXCLUDED6_TAG, "::"));
    let rule = {
        type: "field",
        inboundTag: [
            xray_constants.XRAY_DNS_EXCLUDED_TAG,
            xray_constants.XRAY_DNS_EXCLUDED6_TAG
        ]
    };
    let target = dns_proxy_target(config);
    if (target.balancerTag)
        rule.balancerTag = target.balancerTag;
    else
        rule.outboundTag = as_string(target.outboundTag || xray_constants.FREEDOM_TAG);
    prepend_routing_rule(config, rule);
}

function apply_dns_client_routes(config) {
    let bootstrap_rule = {
        type: "field",
        inboundTag: [ xray_constants.XRAY_DNS_BOOTSTRAP_TAG ],
        outboundTag: xray_constants.FREEDOM_TAG
    };
    let remote_rule = {
        type: "field",
        inboundTag: [ xray_constants.XRAY_DNS_REMOTE_TAG ]
    };
    let target = dns_proxy_target(config);
    if (target.balancerTag)
        remote_rule.balancerTag = target.balancerTag;
    else
        remote_rule.outboundTag = as_string(target.outboundTag || xray_constants.FREEDOM_TAG);
    prepend_routing_rule(config, remote_rule);
    prepend_routing_rule(config, bootstrap_rule);
    for (let section in enabled_sections_any()) {
        if (option(section, "action", "") != "dns")
            continue;
        let tag = dns_action_tag(option(section, ".name", ""));
        let rule = {
            type: "field",
            inboundTag: [ tag ],
            outboundTag: xray_constants.FREEDOM_TAG
        };
        if (bool_option(section, "dns_detour_enabled", false)) {
            let detour = option(section, "dns_detour_section", "");
            let forced = detour != "" ? singbox_forced_outbound(config, detour) : null;
            let target = forced != null ? forced : (detour != "" ? section_socks_route_target(config, detour) : null);
            if (target != null && target.balancerTag)
                rule.balancerTag = target.balancerTag;
            else if (target != null && as_string(target.outboundTag || "") != "")
                rule.outboundTag = target.outboundTag;
        }
        prepend_routing_rule(config, rule);
    }
}

function apply_stats_api(config) {
    config.stats = {};
    config.api = {
        tag: xray_constants.XRAY_API_TAG,
        listen: "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT),
        services: [ "HandlerService", "LoggerService", "StatsService", "RoutingService" ]
    };
    if (type(config.policy) != "object")
        config.policy = {};
    config.policy.system = {
        statsInboundUplink: true,
        statsInboundDownlink: true,
        statsOutboundUplink: true,
        statsOutboundDownlink: true
    };
    // Drop connections that went quiet. Otherwise a sleeping phone keeps them until Forkop stops.
    if (type(config.policy.levels) != "object")
        config.policy.levels = {};
    config.policy.levels["0"] = {
        handshake: 4,
        connIdle: 300,
        uplinkOnly: 2,
        downlinkOnly: 5
    };
}

function empty_config() {
    return {
        log: { loglevel: xray_log_level(), access: xray_constants.XRAY_ACCESS_LOG },
        inbounds: [],
        outbounds: [ freedom_outbound(), blackhole_outbound() ],
        routing: {
            domainStrategy: "AsIs",
            rules: [],
            balancers: []
        }
    };
}

function sanitize_matcher_list(values) {
    return usable_xray_matchers(values);
}

function sanitize_routing_rule(rule) {
    if (type(rule) != "object")
        return rule;
    let had_domain = type(rule.domain) == "array";
    let had_ip = type(rule.ip) == "array";
    if (had_domain) {
        rule.domain = sanitize_matcher_list(rule.domain);
        if (length(rule.domain) == 0)
            delete rule.domain;
    }
    if (had_ip) {
        rule.ip = sanitize_matcher_list(rule.ip);
        if (length(rule.ip) == 0)
            delete rule.ip;
    }
    if ((had_domain || had_ip) && rule.domain == null && rule.ip == null)
        return null;
    return rule;
}

function sanitize_generated_config(config) {
    if (type(config) != "object")
        return;
    if (type(config.routing) == "object" && type(config.routing.rules) == "array") {
        let rules = [];
        for (let rule in config.routing.rules) {
            let next = sanitize_routing_rule(rule);
            if (next != null)
                push(rules, next);
        }
        config.routing.rules = rules;
    }
    if (type(config.dns) != "object" || type(config.dns.servers) != "array")
        return;
    for (let server in config.dns.servers) {
        if (type(server) != "object" || type(server.domains) != "array")
            continue;
        server.domains = sanitize_matcher_list(server.domains);
        if (length(server.domains) == 0)
            delete server.domains;
    }
}

function add_byedpi_outbound(config, taken, section) {
    let name = option(section, ".name", "");
    let index = enabled_action_index("byedpi", section);
    if (name == "" || index <= 0)
        return;
    let tag = xray_constants.outbound_tag(name);
    let port = int(sb_constants.BYEDPI_PORT_BASE) + index - 1;
    push(config.outbounds, {
        tag: tag,
        protocol: "socks",
        settings: {
            address: sb_constants.BYEDPI_LISTEN_ADDRESS,
            port: port
        },
        streamSettings: {
            sockopt: xray_outbound.sockopt()
        }
    });
    taken[tag] = true;
}

function add_zapret_outbound(config, taken, section, action_name, ports) {
    let name = option(section, ".name", "");
    let index = enabled_action_index(action_name, section);
    if (name == "" || index <= 0)
        return;
    let tag = xray_constants.outbound_tag(name);
    let base = action_name == "zapret2"
        ? int(sb_constants.ZAPRET2_ROUTE_MARK_BASE)
        : int(sb_constants.ZAPRET_ROUTE_MARK_BASE);
    push(config.outbounds, {
        tag: tag,
        protocol: "freedom",
        settings: {
            domainStrategy: "UseIP"
        },
        streamSettings: {
            sockopt: {
                mark: base + index
            }
        }
    });
    taken[tag] = true;
    let probe_port = (action_name == "zapret2" ? 17220 : 17120) + index - 1;
    let probe_in = "zapret-probe-" + name;
    push(config.inbounds, socks_inbound(probe_in, probe_port));
    if (type(config.routing) != "object")
        config.routing = {};
    if (type(config.routing.rules) != "array")
        config.routing.rules = [];
    push(config.routing.rules, {
        type: "field",
        inboundTag: [ probe_in ],
        outboundTag: tag
    });
    if (type(ports) == "object")
        ports[sb_constants.outbound_tag(name)] = probe_port;
}

function add_native_policy_outbounds(config, taken, ports) {
    for (let section in enabled_sections_any()) {
        let action = option(section, "action", "");
        if (action == "byedpi")
            add_byedpi_outbound(config, taken, section);
        else if (action == "zapret" || action == "zapret2")
            add_zapret_outbound(config, taken, section, action, ports);
    }
}

function socks_server_address(outbound) {
    let settings = object_or_empty(outbound.settings);
    let address = lc(trim(as_string(settings.address || "")));
    if (address != "")
        return address;
    let servers = array_or_empty(settings.servers);
    if (length(servers) == 0)
        return "";
    return lc(trim(as_string(object_or_empty(servers[0]).address || "")));
}

function outbound_is_local_socks(outbound) {
    outbound = object_or_empty(outbound);
    if (lc(as_string(outbound.protocol || "")) != "socks")
        return false;
    let address = socks_server_address(outbound);
    return address == "127.0.0.1" || address == "::1" || address == "localhost";
}

function outbound_mark_value(outbound) {
    return int(object_or_empty(object_or_empty(object_or_empty(outbound).streamSettings).sockopt).mark || 0);
}

function outbound_is_provider_direct(outbound) {
    if (lc(as_string(object_or_empty(outbound).protocol || "")) != "freedom")
        return false;
    let mark = outbound_mark_value(outbound);
    if (mark <= 0)
        return false;
    let zapret = int(sb_constants.ZAPRET_ROUTE_MARK_BASE);
    let zapret2 = int(sb_constants.ZAPRET2_ROUTE_MARK_BASE);
    return (mark >= zapret && mark < zapret + 256) || (mark >= zapret2 && mark < zapret2 + 256);
}

function apply_output_interface(config) {
    let iface = output_network_interface();
    for (let outbound in array_or_empty(config.outbounds)) {
        if (type(outbound) != "object")
            continue;
        if (lc(as_string(outbound.protocol || "")) == "blackhole" ||
            lc(as_string(outbound.protocol || "")) == "loopback")
            continue;
        if (index(as_string(outbound.tag || ""), "home-exit-") == 0)
            continue;
        // dialerProxy already hands the socket to another outbound. Pinning the
        // modem here is wrong: that hop, not this socket, leaves the router.
        if (trim(as_string(object_or_empty(object_or_empty(outbound.streamSettings).sockopt).dialerProxy || "")) != "") {
            if (type(outbound.streamSettings) == "object" && type(outbound.streamSettings.sockopt) == "object")
                delete outbound.streamSettings.sockopt.interface;
            continue;
        }
        if (outbound_is_local_socks(outbound)) {
            // Same as sing-box dialing Xray: keep the outbound mark, but do not
            // bind the modem. The mark does not pull a 127.0.0.1 dial outside.
            if (type(outbound.settings) == "object" && type(outbound.settings.servers) == "array" &&
                type(outbound.streamSettings) == "object" && type(outbound.streamSettings.sockopt) == "object")
                delete outbound.streamSettings.sockopt.interface;
            continue;
        }
        if (iface == "" || outbound_is_provider_direct(outbound))
            continue;
        if (type(outbound.streamSettings) != "object")
            outbound.streamSettings = {};
        if (type(outbound.streamSettings.sockopt) != "object")
            outbound.streamSettings.sockopt = xray_outbound.sockopt();
        if (trim(as_string(outbound.streamSettings.sockopt.interface || "")) != "")
            continue;
        outbound.streamSettings.sockopt.interface = iface;
    }
}

function apply_bittorrent_bypass(config) {
    if (!bool_option(settings_section(), "exclude_bittorrent", false))
        return;
    prepend_routing_rule(config, {
        type: "field",
        protocol: [ "bittorrent" ],
        outboundTag: xray_constants.FREEDOM_TAG
    });
}

function enabled_server_sections() {
    let result = [];
    if (!uci_core.available())
        return result;
    for (let section in uci_core.section_objects("forkop", "server")) {
        section = object_or_empty(section);
        if (!bool_option(section, "enabled", true))
            continue;
        push(result, section);
    }
    return result;
}

function inbound_tags_of(rule) {
    let value = object_or_empty(rule).inboundTag;
    if (type(value) == "array")
        return value;
    if (value == null || as_string(value) == "")
        return [];
    return [ as_string(value) ];
}

function rule_targets_tproxy(rule) {
    let wanted = {};
    for (let tag in tproxy_inbound_tags())
        wanted[as_string(tag)] = true;
    for (let tag in inbound_tags_of(rule))
        if (wanted[as_string(tag)])
            return true;
    return false;
}

function clone_json(value) {
    try {
        return json(sprintf("%J", value));
    }
    catch (e) {
        return null;
    }
}

function apply_server_target_rule(config, tag, target) {
    let rule = {
        type: "field",
        inboundTag: [ as_string(tag) ]
    };
    target = object_or_empty(target);
    if (as_string(target.balancerTag || "") != "")
        rule.balancerTag = target.balancerTag;
    else
        rule.outboundTag = as_string(target.outboundTag || xray_constants.FREEDOM_TAG);
    push(config.routing.rules, rule);
}

function server_section_target(config, section_name) {
    section_name = as_string(section_name);
    if (section_name == "")
        return null;
    for (let section in enabled_sections_any()) {
        if (option(section, ".name", "") != section_name)
            continue;
        let action = option(section, "action", "");
        if (action == "bypass" || action == "block")
            return null;
        let target = section_policy_tproxy_target(section);
        if (target == null)
            target = section_tproxy_target(config, section);
        return target;
    }
    return null;
}

function apply_xray_server_route(config, section, tag) {
    let mode = option(section, "routing_mode", "rules");
    let name = option(section, ".name", "");
    if (mode == "direct") {
        apply_server_target_rule(config, tag, { outboundTag: xray_constants.FREEDOM_TAG });
        return;
    }
    if (mode == "section") {
        let target = server_section_target(config, option(section, "routing_section", ""));
        if (target == null) {
            warn("Xray server '" + name + "' has no usable routing section; sending it direct\n");
            apply_server_target_rule(config, tag, { outboundTag: xray_constants.FREEDOM_TAG });
            return;
        }
        apply_server_target_rule(config, tag, target);
        return;
    }
    let cloned = [];
    for (let rule in array_or_empty(config.routing.rules)) {
        if (type(rule) != "object" || as_string(rule.type || "") != "field")
            continue;
        if (!rule_targets_tproxy(rule))
            continue;
        if (rule.source != null)
            continue;
        let copy = clone_json(rule);
        if (type(copy) != "object")
            continue;
        copy.inboundTag = [ as_string(tag) ];
        push(cloned, copy);
    }
    for (let rule in cloned)
        push(config.routing.rules, rule);
    if (length(cloned) == 0)
        apply_server_target_rule(config, tag, { outboundTag: plane_fallback_tag() });
}

function listen_port_taken(config, port) {
    port = int(port);
    if (port <= 0)
        return true;
    if (port == int(xray_constants.XRAY_API_PORT))
        return true;
    for (let inbound in array_or_empty(config.inbounds)) {
        if (type(inbound) != "object")
            continue;
        if (int(inbound.port || 0) == port)
            return true;
    }
    return false;
}

function apply_xray_servers(config) {
    if (!engine.is_xray_primary())
        return;
    for (let section in enabled_server_sections()) {
        let name = option(section, ".name", "");
        if (name == "")
            continue;
        let protocol = option(section, "protocol", "vless");
        if (!xray_servers.supported(protocol)) {
            warn("Xray server '" + name + "' protocol " + protocol + " is not supported on Xray; skipped\n");
            continue;
        }
        let tag = sb_constants.server_inbound_tag(name);
        let inbound = xray_servers.build_inbound(section, tag);
        if (type(inbound) != "object") {
            warn("Xray server '" + name + "' is incomplete; skipped\n");
            continue;
        }
        if (listen_port_taken(config, inbound.port)) {
            warn("Xray server '" + name + "' port " + inbound.port + " is already in use; skipped\n");
            continue;
        }
        push(config.inbounds, inbound);
        apply_xray_server_route(config, section, tag);
    }
}

function apply_config_egress_marks(config, nodes_map) {
    nodes_map = object_or_empty(nodes_map);
    for (let section in enabled_xray_sections()) {
        if (!section_wants_egress_mark(section))
            continue;
        let tags = [];
        for (let node in array_or_empty(nodes_map[as_string(section[".name"])])) {
            let tag = as_string(object_or_empty(node).tag || "");
            if (tag != "")
                push(tags, tag);
        }
        apply_section_egress_mark(config, section, tags);
    }
}

function home_access_sections() {
    let result = [];
    if (!uci_core.available())
        return result;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        if (as_string(section.action || "") != "home_access")
            continue;
        push(result, section);
    }
    return result;
}

function home_access_domain_text(section) {
    return trim(option(section, "home_access_domain", ""));
}

function home_access_domain_ok(value) {
    value = trim(as_string(value));
    if (value == "" || length(value) > 253 || index(value, "..") >= 0)
        return false;
    let labels = split(value, ".");
    if (length(labels) < 1)
        return false;
    for (let label in labels) {
        let n = length(label);
        if (n < 1 || n > 63)
            return false;
        if (substr(label, 0, 1) == "-" || substr(label, n - 1, 1) == "-")
            return false;
        if (match(label, /^[A-Za-z0-9-]+$/) == null)
            return false;
    }
    return true;
}

function home_access_link_raw(section) {
    return trim(option(section, "home_access_link", ""));
}

function home_access_exit_mode(section) {
    return lc(trim(option(section, "home_access_exit", "all"))) == "all" ? "all" : "lan";
}

function home_access_private_ranges() {
    return [
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "169.254.0.0/16",
        "fc00::/7",
        "fe80::/10"
    ];
}

function home_tunnel_sockopt() {
    let sock = xray_outbound.sockopt();
    let primary = false;
    try {
        primary = engine.is_xray_primary();
    }
    catch (e) {
        primary = false;
    }
    sock.domainStrategy = primary ? "AsIs" : xray_dial_strategy();
    return sock;
}

// Reality defaults to stream-one. The reverse dial that comes up through
// dialerProxy uses stream-up and this xmux. extra wins over a top-level
// xmux, so the values have to live there. Applied to every home xhttp
// tunnel, so an old link with mode=auto is corrected too.
function apply_home_reverse_xhttp(outbound) {
    outbound = object_or_empty(outbound);
    let stream = object_or_empty(outbound.streamSettings);
    if (lc(as_string(stream.network || "")) != "xhttp")
        return;
    if (type(stream.xhttpSettings) != "object")
        stream.xhttpSettings = {};
    stream.xhttpSettings.mode = "stream-up";
    if (type(stream.xhttpSettings.extra) != "object")
        stream.xhttpSettings.extra = {};
    stream.xhttpSettings.extra.xmux = {
        maxConnections: 3,
        cMaxReuseTimes: 0,
        hMaxRequestTimes: "600-900",
        hMaxReusableSecs: "1800-3000",
        hKeepAlivePeriod: 0
    };
    outbound.streamSettings = stream;
}

function home_detour_target(section) {
    if (!bool_option(section, "home_access_detour_enabled", false))
        return "";
    return trim(option(section, "home_access_detour_section", ""));
}

function apply_home_tunnel_detour(config, taken, section, tunnel_tag, xray_sections, connection_sections, cascade) {
    let name = as_string(section[".name"] || "");
    let target = home_detour_target(section);
    if (target == "") {
        if (bool_option(section, "home_access_detour_enabled", false))
            warn("xray: home access '" + name + "' cascade is on but no section is selected; dialing directly\n");
        return;
    }
    if (target == name)
        generate_fail("home access cascade for '" + name + "' cannot point to itself");

    let via_tag = "";
    let xray_index = section_index_by_name(xray_sections, target);
    if (xray_index >= 0) {
        let rule = target_inbound_rule(config, xray_constants.inbound_tag(target));
        if (type(rule) == "object" && as_string(rule.outboundTag || "") != "")
            via_tag = as_string(rule.outboundTag);
        else if (type(rule) == "object" && as_string(rule.balancerTag || "") != "") {
            // A balancer has no outbound tag, and dialerProxy cannot name a
            // balancer. The shared SOCKS inbound sniffs TLS, so a Reality
            // reverse handshake is treated as a site visit and never comes up.
            // Loopback injects the same socket into the balancer without sniffing.
            via_tag = ensure_balancer_loopback(config, target);
        }
        else {
            let port = xray_constants.XRAY_SOCKS_PORT_BASE + xray_index;
            via_tag = add_via_socks(config, taken, target, port);
        }
    } else {
        let conn_index = section_index_by_name(connection_sections, target);
        if (conn_index < 0)
            generate_fail("home access cascade target '" + target + "' was not found");
        let port = xray_constants.XRAY_CASCADE_PORT_BASE + conn_index;
        cascade[target] = port;
        via_tag = add_via_socks(config, taken, "home-" + target, port);
    }
    if (via_tag == "")
        generate_fail("home access cascade target '" + target + "' has no usable outbound");
    let outbound = outbound_by_tag(config, tunnel_tag);
    if (type(outbound) != "object")
        generate_fail("home access cascade for '" + name + "' has no outbound");
    xray_outbound.apply_dialer_proxy(outbound, via_tag);
    // A reverse dial that comes up keeps only dialerProxy. mark and
    // domainStrategy stay on the hop that actually opens the socket.
    outbound.streamSettings.sockopt = { dialerProxy: via_tag };
}

function mark_value(raw) {
    raw = lc(trim(as_string(raw)));
    if (substr(raw, 0, 2) != "0x")
        return int(raw);
    let hex = substr(raw, 2);
    let digits = "0123456789abcdef";
    let value = 0;
    for (let i = 0; i < length(hex); i++) {
        let pos = index(digits, substr(hex, i, 1));
        if (pos < 0)
            return 0;
        value = value * 16 + pos;
    }
    return value;
}

function home_tproxy_mark() {
    // Not the FakeIP mark and not the outbound mark. Those two are already
    // claimed by tproxy and by "do not capture this socket". A third mark lets
    // the output NAT chain redirect only the phone's internet dial into the
    // home inbound. LAN traffic never carries it.
    return 128;
}

function home_exit_outbound(tag, exit_mode, mark) {
    let rule = { action: "allow" };
    if (exit_mode == "lan")
        rule.ip = home_access_private_ranges();
    let rules = [ rule ];
    // Xray 26.11 reads finalRules. Newer builds renamed it to firewall and ignore an unknown name.
    // LAN uses the outbound mark so neither redirect nor tproxy takes it.
    // Internet uses the home divert mark. nft redirects that socket to the
    // home inbound, which sniffs the name and then chooses the section or direct.
    return {
        protocol: "freedom",
        tag: tag,
        settings: {
            firewall: rules,
            finalRules: rules
        },
        streamSettings: {
            sockopt: { mark: int(mark) }
        }
    };
}

function home_sniff_tags() {
    return [
        xray_constants.XRAY_HOME_TPROXY_TAG,
        xray_constants.XRAY_HOME_TPROXY6_TAG
    ];
}

function home_sniff_inbound(tag, listen) {
    // NAT redirect, not tproxy. followRedirect reads the address the phone
    // actually dialed. routeOnly keeps that address for the dial: a section
    // proxy connects to it, and a site in no section leaves with it.
    return {
        tag: as_string(tag),
        listen: as_string(listen),
        port: xray_constants.XRAY_HOME_TPROXY_PORT,
        protocol: "dokodemo-door",
        settings: {
            network: "tcp,udp",
            followRedirect: true
        },
        sniffing: {
            enabled: true,
            destOverride: [ "fakedns", "http", "tls", "quic" ],
            metadataOnly: false,
            routeOnly: true
        }
    };
}

function home_rule_is_catch_all(rule) {
    return rule.domain == null && rule.ip == null && rule.port == null &&
        rule.protocol == null && rule.network == null && rule.source == null;
}

function home_rule_is_fakeip_sink(rule) {
    if (as_string(rule.outboundTag || "") != xray_constants.BLACKHOLE_TAG || rule.domain != null)
        return false;
    let ips = rule.ip;
    if (type(ips) != "array" || length(ips) == 0)
        return false;
    let fake = {};
    fake[xray_constants.FAKEIP_INET4_RANGE] = true;
    fake[xray_constants.FAKEIP_INET6_RANGE] = true;
    fake[xray_constants.FAKEIP_INET6_ISSUED] = true;
    for (let ip in ips)
        if (!fake[as_string(ip)])
            return false;
    return true;
}

function home_rule_is_device_wide(rule) {
    return rule.source != null && rule.domain == null && rule.ip == null &&
        rule.port == null && rule.sourcePort == null && rule.protocol == null &&
        rule.network == null && rule.user == null;
}

function home_rule_match_key(rule) {
    return sprintf("%J", {
        domain: rule.domain,
        ip: rule.ip,
        port: rule.port,
        network: rule.network,
        protocol: rule.protocol
    });
}

// Phone packets come back from the kernel on the home TPROXY port, not on the
// LAN port. Copy the section matches. The final rule is a direct outbound
// with the outbound mark, so a site in no section leaves instead of being
// closed by the shared fallback.
function ensure_home_sniff_plane(config, taken) {
    let tag = xray_constants.XRAY_HOME_TPROXY_TAG;
    for (let inbound in array_or_empty(config.inbounds))
        if (type(inbound) == "object" && as_string(inbound.tag) == tag)
            return;
    push(config.inbounds, home_sniff_inbound(tag, "0.0.0.0"));
    push(config.inbounds, home_sniff_inbound(xray_constants.XRAY_HOME_TPROXY6_TAG, "::"));
    let direct_tag = unique_tag("home-exit-direct", taken);
    taken[direct_tag] = true;
    push(config.outbounds, home_exit_outbound(direct_tag, "all", xray_constants.OUTBOUND_MARK));
    let copies = [];
    let seen_open = {};
    let seen_copied = {};
    let tproxy_tags = {};
    for (let tag in tproxy_inbound_tags())
        tproxy_tags[as_string(tag)] = true;
    let pending = [];
    for (let rule in array_or_empty(config.routing.rules)) {
        if (type(rule) != "object" || as_string(rule.type || "") != "field")
            continue;
        let hits = false;
        let tags = rule.inboundTag;
        if (type(tags) != "array")
            tags = tags == null || as_string(tags) == "" ? [] : [ as_string(tags) ];
        for (let tag in tags)
            if (tproxy_tags[as_string(tag)])
                hits = true;
        if (!hits || home_rule_is_catch_all(rule) || home_rule_is_fakeip_sink(rule) ||
            home_rule_is_device_wide(rule))
            continue;
        let sourced = rule.source != null;
        let key = home_rule_match_key(rule);
        if (!sourced)
            seen_open[key] = true;
        push(pending, { rule: rule, sourced: sourced, key: key });
    }
    for (let item in pending) {
        // A device exception repeats a rule that already applies to everyone.
        // The phone is not that device, so the general rule wins. A section
        // that exists only for listed devices has no general rule: the phone
        // follows the first of those.
        if (item.sourced && (seen_open[item.key] || seen_copied[item.key]))
            continue;
        let copy = null;
        try {
            copy = json(sprintf("%J", item.rule));
        }
        catch (e) {
            copy = null;
        }
        if (type(copy) != "object")
            continue;
        if (copy.source != null)
            delete copy.source;
        copy.inboundTag = home_sniff_tags();
        push(copies, copy);
        seen_copied[item.key] = true;
    }
    for (let copy in copies)
        push(config.routing.rules, copy);
    push(config.routing.rules, {
        type: "field",
        inboundTag: home_sniff_tags(),
        outboundTag: direct_tag
    });
}

// Phone traffic arrives on the VLESS reverse tag. It must not match LAN rules.
function apply_home_access(config, taken, nodes_map, xray_sections, connection_sections, cascade) {
    let seen_domain = {};
    let added = false;
    for (let section in home_access_sections()) {
        let name = as_string(section[".name"] || "");
        let domain = home_access_domain_text(section);
        let link = home_access_link_raw(section);
        if (name == "")
            continue;
        if (!home_access_domain_ok(domain)) {
            warn("xray: home access '" + name + "' has an invalid channel name\n");
            continue;
        }
        let domain_key = lc(domain);
        if (seen_domain[domain_key]) {
            warn("xray: home access '" + name + "' repeats channel '" + domain + "'; skipped\n");
            continue;
        }
        if (taken[domain]) {
            warn("xray: home access '" + name + "' channel '" + domain + "' is already used as a tag\n");
            continue;
        }
        let tunnel_preview = unique_tag("home-" + name, taken);
        if (tunnel_preview == domain) {
            warn("xray: home access '" + name + "' channel '" + domain + "' collides with its own outbound tag\n");
            continue;
        }
        if (lc(substr(link, 0, 8)) != "vless://") {
            warn("xray: home access '" + name + "' needs a vless:// link\n");
            continue;
        }
        let prepared = prepare_share_link(link);
        let ir = parser.parse_share_link(prepared);
        if (type(ir) != "object")
            ir = parser.parse_share_link(link);
        if (type(ir) != "object" || lc(as_string(ir.type || "")) != "vless") {
            warn("xray: home access '" + name + "' link could not be read\n");
            continue;
        }
        let tunnel_tag = add_converted(config, taken, ir, "home-" + name, null, domain, null);
        if (tunnel_tag == "") {
            warn("xray: home access '" + name + "' link is not a TLS or Reality VLESS outbound\n");
            continue;
        }
        let outbound = outbound_by_tag(config, tunnel_tag);
        if (type(outbound) != "object")
            continue;
        outbound.settings = object_or_empty(outbound.settings);
        outbound.settings.reverse = { tag: domain };
        if (outbound.mux != null)
            delete outbound.mux;
        if (outbound.settings.multiplex != null)
            delete outbound.settings.multiplex;
        outbound.streamSettings = object_or_empty(outbound.streamSettings);
        outbound.streamSettings.sockopt = home_tunnel_sockopt();
        apply_home_tunnel_detour(config, taken, section, tunnel_tag, xray_sections, connection_sections, cascade);
        apply_home_reverse_xhttp(outbound);
        let exit_mode = home_access_exit_mode(section);
        let lan_tag = unique_tag("home-exit-" + name, taken);
        taken[lan_tag] = true;
        push(config.outbounds, home_exit_outbound(lan_tag, "lan", xray_constants.OUTBOUND_MARK));
        let net_tag = "";
        if (exit_mode == "all") {
            net_tag = unique_tag("home-exit-" + name + "-net", taken);
            taken[net_tag] = true;
            // Every internet address is marked for tproxy. A real IP still has
            // to be sniffed, or a section site dialed by address never matches.
            push(config.outbounds, home_exit_outbound(net_tag, "all", home_tproxy_mark()));
        }
        taken[domain] = true;
        seen_domain[domain_key] = true;
        if (exit_mode == "lan") {
            prepend_routing_rule(config, {
                type: "field",
                inboundTag: [ domain ],
                outboundTag: xray_constants.BLACKHOLE_TAG
            });
            prepend_routing_rule(config, {
                type: "field",
                inboundTag: [ domain ],
                ip: home_access_private_ranges(),
                outboundTag: lan_tag
            });
        }
        else {
            prepend_routing_rule(config, {
                type: "field",
                inboundTag: [ domain ],
                outboundTag: net_tag
            });
            // Plain DNS from the phone must be answered here. A freedom dial
            // on port 53 leaves through the provider and comes back NXDOMAIN
            // for names the section would have given a FakeIP on Wi-Fi.
            let dns_tag = "";
            if (outbound_by_tag(config, xray_constants.XRAY_DNS_OUTBOUND_TAG) != null)
                dns_tag = xray_constants.XRAY_DNS_OUTBOUND_TAG;
            if (dns_tag != "")
                prepend_routing_rule(config, {
                    type: "field",
                    inboundTag: [ domain ],
                    network: "tcp,udp",
                    port: "53",
                    outboundTag: dns_tag
                });
            prepend_routing_rule(config, {
                type: "field",
                inboundTag: [ domain ],
                ip: home_access_private_ranges(),
                outboundTag: lan_tag
            });
            let xray_plane = false;
            try {
                xray_plane = engine.is_xray_primary();
            }
            catch (e) {
                xray_plane = false;
            }
            if (xray_plane)
                ensure_home_sniff_plane(config, taken);
        }
        if (type(nodes_map) == "object") {
            nodes_map[name] = [{
                tag: tunnel_tag,
                name: domain,
                kind: "home",
                protocol: "vless",
                network: "",
                security: "",
                source: "home"
            }];
        }
        added = true;
    }
    return added;
}

function generate_config(output_path, ports_path) {
    output_path = as_string(output_path || xray_constants.XRAY_CONFIG);
    ports_path = as_string(ports_path || xray_constants.XRAY_PORTS_FILE);

    converted_lists_cache = {};
    let sections = enabled_xray_sections();
    let connection_sections = enabled_connection_sections();
    let config = empty_config();
    let ports = {};
    let nodes_map = {};
    let node_seq = { next: xray_constants.XRAY_NODE_PORT_BASE };
    let cascade = {};
    let deferred = [];
    let fallback_requests = [];
    let taken = {};
    taken[xray_constants.FREEDOM_TAG] = true;
    taken[xray_constants.BLACKHOLE_TAG] = true;

    if (engine.is_xray_primary())
        apply_primary_plane(config, taken);

    for (let i = 0; i < length(sections); i++)
        add_section(config, taken, sections[i], ports, i, sections, connection_sections, cascade, deferred, nodes_map, node_seq, fallback_requests);
    resolve_deferred_xray_detours(config, taken, deferred);
    apply_balancer_fallbacks(config, nodes_map, fallback_requests);

    if (engine.is_xray_primary())
        add_native_policy_outbounds(config, taken, ports);
    if (engine.is_xray_primary())
        apply_dns_client_routes(config);
    if (engine.is_xray_primary())
        apply_excluded_real_dns(config);
    if (engine.is_xray_primary())
        apply_router_traffic_route(config);
    if (engine.is_xray_primary())
        apply_primary_tproxy_routes(config, sections);
    if (engine.is_xray_primary())
        apply_xray_servers(config);
    if (engine.is_xray_primary())
        apply_bittorrent_bypass(config);
    if (engine.is_xray_primary())
        apply_dial_strategy(config);
    if (engine.is_xray_primary())
        apply_output_interface(config);
    if (engine.is_xray_primary())
        apply_stats_api(config);

    let home_added = apply_home_access(config, taken, nodes_map, sections, connection_sections, cascade);
    if (home_added && engine.is_xray_primary())
        apply_output_interface(config);
    if (home_added && !engine.is_xray_primary())
        apply_stats_api(config);

    sanitize_generated_config(config);

    if (type(config.observatory) == "object" && length(array_or_empty(config.observatory.subjectSelector)) == 0)
        delete config.observatory;
    if (type(config.api) == "object" && type(config.observatory) == "object") {
        let services = array_or_empty(config.api.services);
        let enabled = false;
        for (let service in services)
            if (as_string(service) == "ObservatoryService")
                enabled = true;
        if (!enabled)
            push(config.api.services, "ObservatoryService");
    }
    if (length(array_or_empty(config.routing.balancers)) == 0)
        delete config.routing.balancers;

    let parent = "";
    let slash = rindex(output_path, "/");
    if (slash > 0)
        parent = substr(output_path, 0, slash);
    if (parent != "" && parent != "." && !ensure_dir(parent))
        generate_fail("failed to create xray config directory");
    // After dial strategy and interface binding, which can install a fresh
    // sockopt that still carries the plain outbound mark.
    apply_config_egress_marks(config, nodes_map);
    if (!write_json_file(output_path, config))
        generate_fail("failed to write xray config");
    // Temporary device routes stay out of this file. The same patch used when
    // the timer starts writes them, and stopping the timer can delete them.
    if (engine.is_xray_primary() && output_path == xray_constants.XRAY_CONFIG) {
        try {
            device_route.apply_live_rules(false);
        }
        catch (e) {
            warn("xray: temporary device routes were not applied: ", e, "\n");
        }
    }

    slash = rindex(ports_path, "/");
    parent = slash > 0 ? substr(ports_path, 0, slash) : "";
    if (parent != "" && parent != "." && !ensure_dir(parent))
        generate_fail("failed to create xray ports directory");
    if (!write_json_file(ports_path, ports))
        generate_fail("failed to write xray ports map");

    let cascade_path = xray_constants.XRAY_CASCADE_FILE;
    slash = rindex(cascade_path, "/");
    parent = slash > 0 ? substr(cascade_path, 0, slash) : "";
    if (parent != "" && parent != "." && !ensure_dir(parent))
        generate_fail("failed to create xray cascade directory");
    if (!write_json_file(cascade_path, cascade))
        generate_fail("failed to write xray cascade map");

    let nodes_path = xray_constants.XRAY_NODES_FILE;
    slash = rindex(nodes_path, "/");
    parent = slash > 0 ? substr(nodes_path, 0, slash) : "";
    if (parent != "" && parent != "." && !ensure_dir(parent))
        generate_fail("failed to create xray nodes directory");
    if (!write_json_file(nodes_path, nodes_map))
        generate_fail("failed to write xray nodes map");

    print(sprintf("%J", { sections: length(sections), ports: ports, cascade: cascade, nodes: nodes_map }), "\n");
}

function section_object_by_name(name) {
    name = as_string(name);
    if (!uci_core.available())
        return null;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        if (as_string(section[".name"]) == name)
            return section;
    }
    return null;
}

function collect_download_tags(config, taken, section) {
    let tags = [];
    let display_names = {};
    add_manual_links(config, taken, section, tags, display_names);
    add_subscriptions(config, taken, section, tags, display_names, null, null, null, false);
    add_json_outbounds(config, taken, section, tags, display_names);
    add_xdrive_outbounds(config, taken, section, tags, display_names);
    add_interfaces(config, taken, section, tags, display_names);
    let mask = section_finalmask_spec(section);
    if (mask != null) {
        for (let tag in tags)
            xray_outbound.apply_tcp_finalmask(outbound_by_tag(config, tag), mask);
    }
    return tags;
}

function xray_detour_chain(section) {
    let chain = [];
    let seen = {};
    seen[as_string(section[".name"])] = true;
    let current = section;
    while (true) {
        let target_name = detour_target_name(current);
        if (target_name == "" || seen[target_name])
            break;
        seen[target_name] = true;
        let target = section_object_by_name(target_name);
        if (target == null)
            break;
        if (!connections.is_connections_action(option(target, "action", "")))
            break;
        if (connections.proxy_core(target) != "xray")
            break;
        push(chain, target);
        current = target;
    }
    return chain;
}

function download_bootstrap_addresses() {
    let servers = [];
    for (let value in settings_list("bootstrap_dns_server", "77.88.8.8")) {
        let host = dns_server_token(value);
        if (host == "")
            continue;
        push(servers, {
            address: host,
            skipFallback: true
        });
    }
    if (length(servers) == 0)
        push(servers, { address: "77.88.8.8", skipFallback: true });
    return servers;
}

function strip_download_marks(config) {
    for (let outbound in array_or_empty(config.outbounds)) {
        if (type(outbound) != "object")
            continue;
        let stream = outbound.streamSettings;
        if (type(stream) == "object" && type(stream.sockopt) == "object")
            delete stream.sockopt.mark;
    }
}

function apply_download_domain_strategy(config) {
    for (let outbound in array_or_empty(config.outbounds)) {
        if (type(outbound) != "object")
            continue;
        let protocol = lc(as_string(outbound.protocol || ""));
        if (protocol == "" || protocol == "freedom" || protocol == "blackhole" ||
            protocol == "dns" || protocol == "hysteria")
            continue;
        if (type(outbound.streamSettings) != "object")
            outbound.streamSettings = {};
        if (type(outbound.streamSettings.sockopt) != "object")
            outbound.streamSettings.sockopt = {};
        outbound.streamSettings.sockopt.domainStrategy = "UseIPv4";
    }
}

function download_tag_host(config, tag) {
    let outbound = outbound_by_tag(config, tag);
    if (type(outbound) != "object" || type(outbound.settings) != "object")
        return "";
    return trim(as_string(outbound.settings.address || ""));
}

function download_host_is_name(host) {
    if (host == "")
        return false;
    if (match(host, /^[0-9.]+$/) != null)
        return false;
    if (match(host, /:/) != null)
        return false;
    return true;
}

// A dead name (NXDOMAIN) must not be the dial target. If every name fails
// DNS, keep the original set: the lookup itself may be blocked.
function prefer_resolvable_download_tags(config, tags) {
    let host_by_tag = {};
    let hosts = [];
    for (let tag in tags) {
        let host = download_tag_host(config, tag);
        host_by_tag[as_string(tag)] = host;
        if (download_host_is_name(host))
            push(hosts, host);
    }
    let resolved = {};
    if (length(hosts) > 0) {
        try {
            resolved = object_or_empty(hostresolve.resolve_hosts(hosts));
        }
        catch (e) {
            resolved = {};
        }
    }
    if (type(config.dns) != "object")
        config.dns = {};
    if (length(resolved) > 0) {
        if (type(config.dns.hosts) != "object")
            config.dns.hosts = {};
        for (let host in resolved) {
            let ips = resolved[host];
            if (type(ips) == "array" && length(ips) > 0)
                config.dns.hosts[host] = ips[0];
        }
    }
    let keep = [];
    let dropped = [];
    for (let tag in tags) {
        let host = host_by_tag[as_string(tag)];
        if (!download_host_is_name(host) || type(resolved[lc(host)]) == "array")
            push(keep, tag);
        else
            push(dropped, tag);
    }
    if (length(keep) == 0 || length(dropped) == 0)
        return tags;
    let drop = {};
    for (let tag in dropped)
        drop[as_string(tag)] = true;
    let kept_outbounds = [];
    for (let outbound in array_or_empty(config.outbounds)) {
        let tag = as_string(object_or_empty(outbound).tag);
        if (drop[tag])
            continue;
        push(kept_outbounds, outbound);
    }
    config.outbounds = kept_outbounds;
    warn("xray download socks: skipped unresolved server, using the rest\n");
    return keep;
}

// One local SOCKS inbound. No TPROXY, DNS listen, nft, or packet marks.
function generate_download_socks(section_name, output_path, listen_port) {
    section_name = trim(as_string(section_name));
    output_path = as_string(output_path);
    let port = int(listen_port, 10);
    if (section_name == "" || output_path == "")
        generate_fail("download socks arguments are incomplete");
    if (port == null || port < 1 || port > 65535)
        generate_fail("download socks port is invalid");

    let section = section_object_by_name(section_name);
    if (section == null)
        generate_fail("download socks section was not found: " + section_name);
    if (!connections.is_connections_action(option(section, "action", "")))
        generate_fail("download socks section is not a connection: " + section_name);
    if (connections.proxy_core(section) != "xray")
        generate_fail("download socks section core is not xray: " + section_name);

    let config = {
        log: { loglevel: xray_log_level() },
        dns: {
            servers: download_bootstrap_addresses(),
            queryStrategy: "UseIPv4",
            disableCache: true
        },
        inbounds: [ socks_inbound("forkop-download", port) ],
        outbounds: [ freedom_outbound() ],
        routing: {
            domainStrategy: "AsIs",
            rules: [],
            balancers: []
        }
    };
    let taken = {};
    taken[xray_constants.FREEDOM_TAG] = true;

    let tag_map = {};
    let chain = xray_detour_chain(section);
    for (let i = length(chain) - 1; i >= 0; i--) {
        let item = chain[i];
        tag_map[as_string(item[".name"])] = collect_download_tags(config, taken, item);
    }
    let tags = collect_download_tags(config, taken, section);
    if (length(tags) == 0)
        generate_fail("xray download section '" + section_name + "' has no usable outbounds");
    tags = prefer_resolvable_download_tags(config, tags);

    let target_name = detour_target_name(section);
    let target_tags = array_or_empty(tag_map[target_name]);
    if (target_name != "" && length(target_tags) > 0)
        apply_detour_to_leaf_tags(config, detour_leaf_tags(config, tags), target_tags[0]);
    else if (target_name != "")
        warn("xray download socks: detour '", target_name, "' is not in this process; dialing directly\n");

    let inbound = "forkop-download";
    let pinned = chosen_section_outbound(section_name, tags);
    let strategy = xray_balancer_strategy(section);
    let use_balancer = strategy != "off" && pinned == "" && length(tags) > 1;
    if (use_balancer) {
        let balancer = xray_constants.balancer_tag(section_name);
        let selector = [];
        for (let tag in tags)
            push(selector, tag);
        let balancer_cfg = {
            tag: balancer,
            selector: selector,
            strategy: { type: strategy }
        };
        if (strategy == "leastLoad")
            balancer_cfg.strategy.settings = least_load_settings(section);
        if (strategy == "leastPing" || strategy == "leastLoad")
            balancer_cfg.fallbackTag = tags[0];
        push(config.routing.balancers, balancer_cfg);
        push(config.routing.rules, {
            type: "field",
            inboundTag: [ inbound ],
            balancerTag: balancer
        });
        if (strategy_needs_observatory(strategy, null))
            ensure_observatory(config, section, tags);
    }
    else {
        push(config.routing.rules, {
            type: "field",
            inboundTag: [ inbound ],
            outboundTag: pinned != "" ? pinned : tags[0]
        });
    }

    strip_download_marks(config);
    apply_download_domain_strategy(config);
    if (length(array_or_empty(config.routing.balancers)) == 0)
        delete config.routing.balancers;
    if (type(config.observatory) == "object" && length(array_or_empty(config.observatory.subjectSelector)) == 0)
        delete config.observatory;

    let slash = rindex(output_path, "/");
    let parent = slash > 0 ? substr(output_path, 0, slash) : "";
    if (parent != "" && !ensure_dir(parent))
        generate_fail("failed to create download socks directory");
    if (!write_json_file(output_path, config))
        generate_fail("failed to write download socks config");
}

function render_subscription_fixture(section_path) {
    section_path = as_string(section_path);
    let raw = fs.readfile(section_path);
    if (raw == null)
        generate_fail("failed to read subscription fixture");
    let section = parse_json_text(raw);
    if (type(section) != "object")
        generate_fail("subscription fixture is not an object");
    let config = empty_config();
    let taken = {};
    let tags = [];
    let display_names = {};
    let share_links = {};
    let exclude_keys = {};
    let with_groups = option(section, "profile_groups", "1") != "0";
    let group_details = {};
    add_subscriptions(config, taken, section, tags, display_names, share_links, exclude_keys, null, with_groups, group_details);
    let nodes = [];
    for (let tag in tags) {
        tag = as_string(tag);
        let outbound = outbound_by_tag(config, tag);
        let protocol = as_string(object_or_empty(outbound).protocol || "");
        if (lc(protocol) == "loopback")
            protocol = "URLTest";
        let group_profile = protocol == "URLTest" ? loopback_member_profile(config, tag) : null;
        push(nodes, {
            tag: tag,
            name: as_string(display_names[tag] || tag),
            protocol: protocol,
            groupProtocol: group_profile != null ? group_profile.protocol : "",
            groupNetwork: group_profile != null ? group_profile.network : "",
            groupSecurity: group_profile != null ? group_profile.security : "",
            groupMask: group_profile != null ? group_profile.mask : ""
        });
        nodes[length(nodes) - 1] = apply_urltest_node_fields(nodes[length(nodes) - 1], group_details, tag);
    }
    let hidden = [];
    for (let outbound in array_or_empty(config.outbounds)) {
        outbound = object_or_empty(outbound);
        let tag = as_string(outbound.tag || "");
        if (tag == "" || lc(as_string(outbound.protocol || "")) == "freedom" || lc(as_string(outbound.protocol || "")) == "blackhole")
            continue;
        let listed = false;
        for (let node in nodes)
            if (as_string(node.tag) == tag)
                listed = true;
        if (!listed)
            push(hidden, tag);
    }
    print(sprintf("%J", {
        nodes: nodes,
        hidden: hidden,
        balancers: array_or_empty(object_or_empty(config.routing).balancers)
    }), "\n");
}

let mode = ARGV[0] || "";
if (mode == "generate-config")
    generate_config(ARGV[1] || "", ARGV[2] || "");
else if (mode == "download-socks")
    generate_download_socks(ARGV[1] || "", ARGV[2] || "", ARGV[3] || "");
else if (mode == "enabled-sections")
    print(sprintf("%J", enabled_xray_sections()), "\n");
else if (mode == "render-subscription")
    render_subscription_fixture(ARGV[1] || "");
else {
    warn("Usage: xray/generator.uc <generate-config|download-socks|enabled-sections|render-subscription> ...\n");
    exit(1);
}
