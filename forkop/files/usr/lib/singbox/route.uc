#!/usr/bin/env ucode

let common = require("core.common");
let connections = require("config.connections");
let runtime_constants = require("singbox.constants");
let engine = require("core.engine");
let foreign_dns = require("routing.foreign_dns");

let option = common.option;
let bool_option = common.bool_option;

function as_string(value) {
    return value == null ? "" : "" + value;
}

function bool_value(value) {
    return value === true || value == "1" || value == "true" || value == "yes" || value == "on";
}

function config(settings, runtime) {
    let output_network_interface = option(settings, "output_network_interface", "");
    let mwan3_active = type(runtime) == "object" && bool_value(runtime.mwan3_active);
    let sniff_inbounds = [];
    if (engine.is_xray_primary()) {
        push(sniff_inbounds, runtime_constants.XRAY_PLANE_MIXED_INBOUND_TAG);
        for (let spec in engine.fullroute_sidecar_specs())
            push(sniff_inbounds, spec.inbound_tag);
    }
    else {
        push(sniff_inbounds, runtime_constants.TPROXY_INBOUND_TAG);
        push(sniff_inbounds, runtime_constants.TPROXY_INBOUND6_TAG);
        push(sniff_inbounds, runtime_constants.DNS_INBOUND_TAG);
        if (type(runtime) == "object" && bool_value(runtime.source_aware_dns))
            push(sniff_inbounds, runtime_constants.SOURCE_DNS_INBOUND_TAG);
    }
    if (type(runtime) == "object" && type(runtime.dns_health_inbounds) == "array")
        for (let inbound in runtime.dns_health_inbounds)
            push(sniff_inbounds, inbound);
    if (bool_option(settings, "route_router_traffic", false) && option(settings, "route_router_traffic_section", "") != "")
        push(sniff_inbounds, runtime_constants.REDIRECT_INBOUND_TAG);
    let result = {
        rules: [
            { action: "sniff", inbound: sniff_inbounds },
        ],
        rule_set: [],
        final: bool_option(settings, "capture_all", false) && bool_option(settings, "block_unmatched", false)
            ? runtime_constants.BLOCK_OUTBOUND_TAG
            : runtime_constants.DIRECT_OUTBOUND_TAG,
        auto_detect_interface: output_network_interface == "" && !mwan3_active,
        default_domain_resolver: type(runtime) == "object" && as_string(runtime.default_domain_resolver) != ""
            ? as_string(runtime.default_domain_resolver)
            : runtime_constants.DNS_SERVER_TAG,
        default_mark: runtime_constants.OUTBOUND_MARK
    };
    if (!engine.is_xray_primary()) {
        push(result.rules, { action: "hijack-dns", port: 53 });
        push(result.rules, { action: "hijack-dns", protocol: "dns" });
    }
    if (foreign_dns.enabled(settings)) {
        let names = foreign_dns.blocked_names(settings);
        if (length(names) > 0)
            push(result.rules, {
                action: "reject",
                inbound: sniff_inbounds,
                domain_suffix: names
            });
    }

    if (output_network_interface != "")
        result.default_interface = output_network_interface;
    if (bool_option(settings, "disable_quic", false))
        push(result.rules, { action: "reject", inbound: runtime_constants.TPROXY_INBOUND_TAG, protocol: "quic" });

    if (bool_option(settings, "exclude_bittorrent", false))
        push(result.rules, {
            action: "route",
            protocol: "bittorrent",
            outbound: runtime_constants.BYPASS_OUTBOUND_TAG
        });

    return result;
}

function target(section, outbound_tag_name) {
    let action = option(section, "action", "");
    if (connections.is_connections_action(action) ||
        action == "byedpi" || action == "zapret" || action == "zapret2")
        return { action: "route", outbound: outbound_tag_name };
    if (action == "bypass")
        return { action: "route", outbound: runtime_constants.BYPASS_OUTBOUND_TAG };
    if (action == "block")
        return { action: "reject" };
    return { unsupported: "unsupported action " + action };
}

function has_resolve_matchers(rule) {
    return rule.domain != null || rule.domain_suffix != null || rule.domain_keyword != null ||
        rule.domain_regex != null || rule.rule_set != null;
}

function xray_sidecar_section(section, action) {
    // Only the sing-box primary plane hands a section to Xray. Xray as the
    // main engine resolves names itself and must not be sent through this path.
    if (engine.is_xray_primary())
        return false;
    if (!connections.is_connections_action(action))
        return false;
    return connections.proxy_core(section) == "xray";
}

function resolve_rule_for_section(section, route_rule) {
    let action = option(section, "action", "");
    let sidecar = xray_sidecar_section(section, action);
    let should_resolve = action == "byedpi" || sidecar ||
        (connections.is_connections_action(action) &&
            bool_option(section, "resolve_real_ip_for_routing", false));

    if (!should_resolve)
        return null;

    if (!has_resolve_matchers(route_rule)) {
        return {
            warning: "Resolve real IP is enabled for '" + section[".name"] + "', but no domain or rule-set matchers found"
        };
    }

    let resolve_rule = {};
    for (let key in [ "inbound", "source_ip_cidr", "domain", "domain_suffix", "domain_keyword", "domain_regex", "rule_set", "port", "port_range" ]) {
        if (route_rule[key] != null)
            resolve_rule[key] = route_rule[key];
    }
    resolve_rule.action = "resolve";
    resolve_rule.server = runtime_constants.DNS_SERVER_TAG;
    if (sidecar) {
        // Ask the real DNS server, not FakeIP, and do not reuse a cached
        // 198.18 answer. The address family comes from the DNS setting, the
        // same as a sing-box section reached from Xray.
        resolve_rule.disable_cache = true;
    }

    return { rule: resolve_rule };
}

return {
    config,
    target,
    has_resolve_matchers,
    resolve_rule_for_section
};
