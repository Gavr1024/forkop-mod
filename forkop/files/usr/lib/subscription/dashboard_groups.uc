#!/usr/bin/env ucode

let fs = require("fs");
let uci_core = require("core.uci");
let connections = require("config.connections");
let runtime_subscription = require("singbox.subscription");
let subscription_share_link = require("subscription.share_link");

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

function read_json_file(path) {
    let text = fs.readfile(path);
    if (text == null)
        return null;
    try {
        return json(text);
    }
    catch (e) {
        return null;
    }
}

function xray_nodes_path() {
    let value = trim(getenv("XRAY_NODES_FILE"));
    if (value != "")
        return value;
    return "/var/run/forkop/xray-nodes.json";
}

function copy_link(outbound) {
    outbound = object_or_empty(outbound);
    let link = as_string(outbound.share_link || "");
    if (!subscription_share_link.is_copyable_link(link))
        link = subscription_share_link.serialize_outbound_link(outbound);
    return subscription_share_link.is_copyable_link(link) ? link : "";
}

function note_owner(owners, key, source_index) {
    key = trim(key);
    if (key == "")
        return;
    if (owners[key] == null)
        owners[key] = source_index;
    else if (owners[key] != source_index)
        owners[key] = 0;
}

function source_names(outbound, prefix) {
    let base = trim(as_string(outbound.remark || outbound.tag || ""));
    let names = [];
    if (base != "")
        push(names, base);
    prefix = trim(prefix);
    if (prefix != "" && base != "")
        push(names, prefix + " " + base);
    return names;
}

function remember_source_identity(link_owners, name_owners, outbound, prefix, source_index) {
    note_owner(link_owners, copy_link(outbound), source_index);
    for (let name in source_names(outbound, prefix))
        note_owner(name_owners, name, source_index);
}

function claim_owner(owners, key) {
    key = trim(key);
    if (key == "")
        return 0;
    let source_index = int(owners[key] || 0);
    return source_index > 0 ? source_index : 0;
}

function singbox_servers(cache) {
    cache = object_or_empty(cache);
    let links = object_or_empty(cache.links);
    let names = object_or_empty(object_or_empty(cache.outboundMetadata).names);
    let tags = array_or_empty(cache.subscriptionTags);
    if (length(tags) == 0) {
        tags = [];
        for (let tag in links)
            push(tags, tag);
    }
    let servers = [];
    for (let tag in tags) {
        tag = trim(tag);
        if (tag == "")
            continue;
        push(servers, {
            tag: tag,
            link: as_string(links[tag] || ""),
            name: as_string(names[tag] || "")
        });
    }
    return servers;
}

function xray_servers(section_name) {
    let all = object_or_empty(read_json_file(xray_nodes_path()));
    let servers = [];
    for (let node in array_or_empty(all[section_name])) {
        node = object_or_empty(node);
        if (as_string(node.source || "") != "subscription")
            continue;
        let tag = trim(node.tag);
        if (tag == "")
            continue;
        push(servers, {
            tag: tag,
            link: as_string(node.link || ""),
            name: as_string(node.name || "")
        });
    }
    return servers;
}

function finished_servers(section, section_name, cache) {
    if (connections.proxy_core(section) == "xray")
        return xray_servers(section_name);
    return singbox_servers(cache);
}

function write_grouping(section_name, sources, metadata) {
    let path = runtime_subscription.section_cache_path(section_name);
    let slash = rindex(path, "/");
    if (slash > 0) {
        let parent = substr(path, 0, slash);
        if (fs.stat(parent) == null)
            system("mkdir -p '" + replace(parent, /'/g, "'\\''") + "' >/dev/null 2>&1");
    }
    let state = object_or_empty(read_json_file(path));
    if (trim(state.section) == "") {
        state = runtime_subscription.new_section_state(section_name);
    }
    state.subscriptionSources = object_or_empty(sources);
    state.subscriptionMetadata = array_or_empty(metadata);
    let tmp = path + ".tmp";
    if (!fs.writefile(tmp, sprintf("%J\n", state)))
        return false;
    return fs.rename(tmp, path);
}

function group_section(section) {
    section = object_or_empty(section);
    let section_name = trim(section[".name"]);
    if (section_name == "")
        return false;

    let cache = object_or_empty(read_json_file(runtime_subscription.section_cache_path(section_name)));
    let servers = finished_servers(section, section_name, cache);
    let urls = connections.subscription_urls(section);
    let link_owners = {};
    let name_owners = {};
    let cards = runtime_subscription.new_section_state(section_name);
    for (let i = 0; i < length(urls); i++) {
        let source_index = i + 1;
        let source_section = runtime_subscription.source_id(section_name, source_index);
        let prefix = connections.subscription_node_prefix(section, urls[i]);
        for (let outbound in runtime_subscription.read_source_outbounds(source_section))
            remember_source_identity(link_owners, name_owners, outbound, prefix, source_index);
        if (connections.subscription_dashboard_metadata_enabled(section, urls[i]))
            runtime_subscription.merge_source_metadata(
                cards,
                section_name,
                source_section,
                source_index,
                urls[i]
            );
    }

    let sources = {};
    for (let server in servers) {
        let source_index = claim_owner(link_owners, server.link);
        if (source_index <= 0)
            source_index = claim_owner(name_owners, server.name);
        if (source_index > 0)
            sources[server.tag] = source_index;
    }
    return write_grouping(section_name, sources, cards.subscriptionMetadata);
}

function refresh_all() {
    if (!uci_core.available())
        return true;
    let ok = true;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        if (!connections.is_connections_action(as_string(section.action || "")))
            continue;
        if (!group_section(section))
            ok = false;
    }
    return ok;
}

let mode = ARGV[0] || "";
if (mode == "refresh") {
    exit(refresh_all() ? 0 : 1);
}
else if (mode == "group-section") {
    let section = read_json_file(ARGV[1] || "");
    if (type(section) != "object")
        exit(1);
    exit(group_section(section) ? 0 : 1);
}
else if (mode != "") {
    warn("Usage: subscription/dashboard_groups.uc <refresh|group-section> ...\n");
    exit(1);
}
