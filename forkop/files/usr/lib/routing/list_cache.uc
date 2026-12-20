#!/usr/bin/env ucode

let fs = require("fs");
let uci_core = require("core.uci");
let connections = require("config.connections");
let singbox_rulesets = require("singbox.rulesets");
let user_lists = require("routing.user_lists");

const CONFIG_NAME = getenv("FORKOP_CONFIG_NAME") || "forkop";
const LIST_CACHE_DIR = getenv("FORKOP_LIST_CACHE_DIR") || "/etc/forkop/list-cache";
const LIST_CACHE_MANIFEST = getenv("FORKOP_LIST_CACHE_MANIFEST") || LIST_CACHE_DIR + "/manifest.json";
const LIST_CACHE_FORMAT = getenv("FORKOP_LIST_CACHE_FORMAT") || "1";
const SERVICE_INIT = getenv("FORKOP_SERVICE_INIT") || "/etc/init.d/forkop";
const SB_SERVICE_MIXED_INBOUND_ADDRESS = getenv("SB_SERVICE_MIXED_INBOUND_ADDRESS") || "127.0.0.1";
const SB_SERVICE_MIXED_INBOUND_PORT = int(getenv("SB_SERVICE_MIXED_INBOUND_PORT") || "4534");
const XRAY_PORTS_FILE = getenv("XRAY_PORTS_FILE") || "/var/run/forkop/xray-ports.json";
const DOWNLOAD_WAIT_SECONDS = int(getenv("FORKOP_LIST_CACHE_WAIT_SECONDS") || "45");
const LIST_RAM_DIR = "/tmp/forkop-list-cache";
const FORKOP_LIB = getenv("FORKOP_LIB") || "/usr/lib/forkop";
const DOWNLOAD_SOCKS_PORT = int(getenv("FORKOP_DOWNLOAD_SOCKS_PORT") || "38901");
const DOWNLOAD_SOCKS_DIR = getenv("FORKOP_DOWNLOAD_SOCKS_DIR") || "/var/run/forkop";
const DOWNLOAD_SOCKS_STATE = DOWNLOAD_SOCKS_DIR + "/download-socks.json";
const DOWNLOAD_SOCKS_CONFIG = DOWNLOAD_SOCKS_DIR + "/download-socks-config.json";
const DOWNLOAD_SOCKS_PID = DOWNLOAD_SOCKS_DIR + "/download-socks.pid";
const DOWNLOAD_SOCKS_LOG = DOWNLOAD_SOCKS_DIR + "/download-socks.log";

function as_string(value) {
    return value == null ? "" : "" + value;
}

function trim_string(value) {
    let text = as_string(value);
    let start_match = match(text, /^[ \t\r\n]*/);
    let start = start_match ? length(start_match[0]) : 0;
    let end = length(text);

    while (end > start && match(substr(text, end - 1, 1), /[ \t\r\n]/))
        end--;

    return substr(text, start, end - start);
}

function object_or_empty(value) {
    return type(value) == "object" ? value : {};
}

function array_or_empty(value) {
    return type(value) == "array" ? value : [];
}

function option(section, name, fallback) {
    section = object_or_empty(section);
    let value = section[name];
    if (value == null)
        return fallback;
    return as_string(value);
}

function bool_option(section, name, fallback) {
    let value = object_or_empty(section)[name];
    if (value == null)
        return fallback ? true : false;
    return value === true || value == 1 || value == "1" || value == "true" || value == "yes" || value == "on";
}

function shell_quote(value) {
    return "'" + replace(as_string(value), /'/g, "'\\''") + "'";
}

function command_from_args(args) {
    let parts = [];
    for (let arg in args)
        push(parts, shell_quote(arg));
    return join(" ", parts);
}

function command_status(command) {
    return system(command);
}

function command_success(command) {
    return command_status(command + " >/dev/null 2>&1") == 0;
}

function command_success_from_args(args) {
    return command_success(command_from_args(args));
}

function json_decode_text(text) {
    try {
        return json(as_string(text));
    }
    catch (e) {
        return null;
    }
}

function read_json_file(path) {
    let data = fs.readfile(path);
    return data == null ? null : json_decode_text(data);
}

function write_text_file(path, text) {
    let result = fs.writefile(path, text);
    if (result == null)
        return false;
    if (type(result) == "boolean" && !result)
        return false;
    return true;
}

function write_json_file(path, value) {
    return write_text_file(path, sprintf("%J", value) + "\n");
}

function ensure_dir(path) {
    path = as_string(path);
    if (path == "")
        return false;
    if (fs.stat(path) != null)
        return true;
    return command_success_from_args([ "mkdir", "-p", path ]);
}

function file_stat(path) {
    return fs.stat(as_string(path));
}

function file_exists(path) {
    return file_stat(path) != null;
}

function file_size(path) {
    let st = file_stat(path);
    if (st == null)
        return 0;
    let size = st.size;
    if (size == null)
        size = st.length;
    return int(size || 0);
}

function file_mtime(path) {
    let st = file_stat(path);
    if (st == null)
        return 0;
    return int(st.mtime || 0);
}

function now_seconds() {
    return int(clock()[0]);
}

function log_message(message, level) {
    warn(sprintf("[%s] list-cache: %s\n", as_string(level || "info"), as_string(message)));
}

function settings_section() {
    return object_or_empty(uci_core.get_all(CONFIG_NAME, "settings"));
}

function persist_enabled(settings) {
    if (type(settings) != "object")
        settings = settings_section();
    return bool_option(settings, "persist_lists_locally", true);
}

function cache_dir() {
    return LIST_CACHE_DIR;
}

function manifest_path() {
    return LIST_CACHE_MANIFEST;
}

function extension_for_url(url) {
    let ext = singbox_rulesets.file_extension(url);
    if (ext == "json")
        return "json";
    return "srs";
}

function format_for_extension(ext) {
    return as_string(ext) == "json" ? "source" : "binary";
}

function cache_basename(url) {
    return singbox_rulesets.hash12(url) + "." + extension_for_url(url);
}

function cache_ram_rel(path) {
    path = as_string(path);
    let prefix = LIST_CACHE_DIR + "/";
    let rel = path;
    if (index(path, prefix) == 0)
        rel = substr(path, length(prefix));
    else {
        let slash = rindex(path, "/");
        rel = slash >= 0 ? substr(path, slash + 1) : path;
    }
    if (rel == "")
        rel = "list";
    return rel;
}

function cache_ram_path(path) {
    return LIST_RAM_DIR + "/" + cache_ram_rel(path);
}

function staging_path(dest) {
    dest = as_string(dest);
    let slash = rindex(dest, "/");
    let dir = slash > 0 ? substr(dest, 0, slash) : "";
    if (index(dir, "/tmp/") == 0 || dir == "/tmp")
        return dest + ".tmp";
    if (!ensure_dir("/tmp/forkop-stage"))
        return dest + ".tmp";
    let token = replace(cache_ram_rel(dest), /[^A-Za-z0-9._-]+/g, "_");
    return "/tmp/forkop-stage/" + token + "." + as_string(clock()[0]) + ".tmp";
}

function gzip_file(src, dest) {
    src = as_string(src);
    dest = as_string(dest);
    if (file_size(src) == 0 || dest == "")
        return false;
    let slash = rindex(dest, "/");
    if (slash > 0 && !ensure_dir(substr(dest, 0, slash)))
        return false;
    let tmp = staging_path(dest);
    try { fs.unlink(tmp); } catch (e) { }
    if (system("gzip -c " + shell_quote(src) + " > " + shell_quote(tmp)) != 0 || file_size(tmp) == 0) {
        try { fs.unlink(tmp); } catch (e2) { }
        return false;
    }
    if (system("mv -f " + shell_quote(tmp) + " " + shell_quote(dest)) != 0)
        return false;
    return file_size(dest) > 0;
}

function gunzip_file(src, dest) {
    src = as_string(src);
    dest = as_string(dest);
    if (file_size(src) == 0 || dest == "")
        return false;
    let slash = rindex(dest, "/");
    if (slash > 0 && !ensure_dir(substr(dest, 0, slash)))
        return false;
    let tmp = staging_path(dest);
    try { fs.unlink(tmp); } catch (e) { }
    if (system("gzip -dc " + shell_quote(src) + " > " + shell_quote(tmp)) != 0 || file_size(tmp) == 0) {
        try { fs.unlink(tmp); } catch (e2) { }
        return false;
    }
    if (system("mv -f " + shell_quote(tmp) + " " + shell_quote(dest)) != 0)
        return false;
    return file_size(dest) > 0;
}

function read_stored_size(path) {
    let raw = "";
    try { raw = fs.readfile(as_string(path) + ".gz.size"); } catch (e) { raw = ""; }
    return int(trim_string(raw) || 0);
}

function write_stored_size(path, size) {
    try {
        fs.writefile(as_string(path) + ".gz.size", as_string(size) + "\n");
        return true;
    }
    catch (e) {
        return false;
    }
}

function bind_ram_alias(flash_path, ram_path) {
    flash_path = as_string(flash_path);
    ram_path = as_string(ram_path);
    if (flash_path == "" || file_size(ram_path) == 0)
        return false;
    let slash = rindex(flash_path, "/");
    if (slash > 0 && !ensure_dir(substr(flash_path, 0, slash)))
        return false;
    return system("ln -sfn " + shell_quote(ram_path) + " " + shell_quote(flash_path)) == 0 &&
        file_size(flash_path) > 0;
}

function materialize_gzip(gz_path, ram_path) {
    let recorded = read_stored_size(substr(as_string(gz_path), 0, length(as_string(gz_path)) - 3));
    if (file_size(ram_path) > 0 && (recorded <= 0 || file_size(ram_path) == recorded))
        return true;
    return gunzip_file(gz_path, ram_path);
}

function stored_list_size(path) {
    path = as_string(path);
    let recorded = read_stored_size(path);
    if (file_size(path + ".gz") > 0 && recorded > 0)
        return recorded;
    if (file_size(path + ".gz") > 0)
        return file_size(path + ".gz");
    return file_size(path);
}

function compress_cache_file(filepath) {
    filepath = as_string(filepath);
    if (file_size(filepath) == 0)
        return false;
    let size = file_size(filepath);
    if (!gzip_file(filepath, filepath + ".gz"))
        return false;
    write_stored_size(filepath, size);
    let ram = cache_ram_path(filepath);
    if (!ensure_dir(LIST_RAM_DIR) || !gunzip_file(filepath + ".gz", ram) || !bind_ram_alias(filepath, ram)) {
        try { fs.unlink(filepath + ".gz"); } catch (e) { }
        return file_size(filepath) > 0;
    }
    return true;
}

function singbox_cache_dir() {
    return LIST_CACHE_DIR + "/sing-box";
}

function cache_path_for_url(url) {
    return singbox_cache_dir() + "/" + cache_basename(url);
}

function legacy_cache_path(url) {
    return LIST_CACHE_DIR + "/" + cache_basename(url);
}

function move_cache_file(src, dest) {
    src = as_string(src);
    dest = as_string(dest);
    if (src == "" || dest == "" || src == dest || file_size(src) == 0)
        return false;
    let slash = rindex(dest, "/");
    if (slash > 0 && !ensure_dir(substr(dest, 0, slash)))
        return false;
    return system("mv -f " + shell_quote(src) + " " + shell_quote(dest)) == 0;
}

function discard_cache_copy(path) {
    path = as_string(path);
    if (path == "")
        return;
    for (let suffix in [ "", ".gz", ".gz.size" ]) {
        try { fs.unlink(path + suffix); } catch (e) { }
    }
}

function cache_copy_mtime(path) {
    let gz = file_mtime(path + ".gz");
    let raw = file_mtime(path);
    return gz > raw ? gz : raw;
}

function adopt_legacy_singbox_cache(path, legacy) {
    if (path == "" || legacy == "" || path == legacy)
        return;
    let dest_mtime = cache_copy_mtime(path);
    let legacy_mtime = cache_copy_mtime(legacy);
    if (legacy_mtime > dest_mtime) {
        if (file_size(legacy + ".gz") > 0)
            move_cache_file(legacy + ".gz", path + ".gz");
        if (file_size(legacy + ".gz.size") > 0)
            move_cache_file(legacy + ".gz.size", path + ".gz.size");
        if (file_size(path + ".gz") == 0 && file_size(legacy) > 0)
            move_cache_file(legacy, path);
    }
    if (cache_copy_mtime(path) > 0 && cache_copy_mtime(path) >= legacy_mtime)
        discard_cache_copy(legacy);
}

function ensure_cached_alias(path) {
    path = as_string(path);
    let gz = path + ".gz";
    if (file_size(gz) == 0)
        return file_size(path) > 0 ? path : "";
    let ram = cache_ram_path(path);
    if (!ensure_dir(LIST_RAM_DIR) || !materialize_gzip(gz, ram))
        return "";
    if (!bind_ram_alias(path, ram))
        return file_size(ram) > 0 ? ram : "";
    return path;
}

function usable_local_path(url, settings) {
    if (!persist_enabled(settings))
        return "";
    url = trim_string(url);
    if (url == "")
        return "";
    let path = cache_path_for_url(url);
    adopt_legacy_singbox_cache(path, legacy_cache_path(url));
    if (file_size(path + ".gz") > 0)
        return ensure_cached_alias(path);
    return file_size(path) > 0 ? path : "";
}

function local_entry(url, settings) {
    let path = usable_local_path(url, settings);
    if (path == "")
        return null;
    let ext = extension_for_url(url);
    return {
        path,
        format: format_for_extension(ext)
    };
}

function community_item(name) {
    name = trim_string(name);
    if (name == "")
        return null;
    if (singbox_rulesets.is_community(name) != true)
        return null;
    let url = singbox_rulesets.community_url(name);
    return {
        id: cache_basename(url),
        name,
        kind: "community",
        builtin: true,
        local: false,
        url,
        path: cache_path_for_url(url)
    };
}

function remote_item(reference, kind) {
    reference = trim_string(reference);
    if (reference == "")
        return null;
    if (substr(reference, 0, 7) != "http://" && substr(reference, 0, 8) != "https://")
        return null;
    return {
        id: cache_basename(reference),
        name: reference,
        kind: kind || "rule_set",
        builtin: false,
        local: false,
        url: reference,
        path: cache_path_for_url(reference)
    };
}

function local_item(reference, kind) {
    reference = trim_string(reference);
    if (reference == "" || substr(reference, 0, 1) != "/")
        return null;
    return {
        id: "local-" + singbox_rulesets.hash12(reference),
        name: reference,
        kind: kind || "custom",
        builtin: false,
        local: true,
        url: reference,
        path: reference
    };
}

function custom_reference_item(reference, kind) {
    reference = trim_string(reference);
    if (reference == "")
        return null;
    if (substr(reference, 0, 7) == "http://" || substr(reference, 0, 8) == "https://")
        return remote_item(reference, kind);
    return local_item(reference, kind);
}

function collect_selected_lists(sections) {
    let items = [];
    let seen = {};

    function add_item(item) {
        if (type(item) != "object")
            return;
        let id = as_string(item.id);
        if (id == "" || seen[id])
            return;
        seen[id] = true;
        push(items, item);
    }

    for (let section in array_or_empty(sections)) {
        section = object_or_empty(section);
        if (!bool_option(section, "enabled", true))
            continue;

        for (let name in connections.community_lists(section))
            add_item(community_item(name));
        for (let reference in connections.rule_sets(section))
            add_item(custom_reference_item(reference, "rule_set"));
        for (let reference in connections.rule_sets_with_subnets(section))
            add_item(custom_reference_item(reference, "rule_set"));
        for (let reference in connections.whitespace_list_value(section, "domain_ip_lists"))
            add_item(custom_reference_item(reference, "domain_ip_list"));
        for (let reference in connections.whitespace_list_value(section, "remote_domain_lists"))
            add_item(custom_reference_item(reference, "remote_domain_list"));
        for (let reference in connections.whitespace_list_value(section, "remote_subnet_lists"))
            add_item(custom_reference_item(reference, "remote_subnet_list"));
        for (let reference in connections.whitespace_list_value(section, "local_domain_lists"))
            add_item(custom_reference_item(reference, "local_domain_list"));
        for (let reference in connections.whitespace_list_value(section, "local_subnet_lists"))
            add_item(custom_reference_item(reference, "local_subnet_list"));
    }

    return items;
}

function section_list_items(section) {
    let items = [];
    section = object_or_empty(section);
    for (let name in connections.community_lists(section))
        push(items, community_item(name));
    for (let reference in connections.rule_sets(section))
        push(items, custom_reference_item(reference, "rule_set"));
    for (let reference in connections.rule_sets_with_subnets(section))
        push(items, custom_reference_item(reference, "rule_set"));
    for (let reference in connections.whitespace_list_value(section, "domain_ip_lists"))
        push(items, custom_reference_item(reference, "domain_ip_list"));
    for (let reference in connections.whitespace_list_value(section, "remote_domain_lists"))
        push(items, custom_reference_item(reference, "remote_domain_list"));
    for (let reference in connections.whitespace_list_value(section, "remote_subnet_lists"))
        push(items, custom_reference_item(reference, "remote_subnet_list"));
    for (let reference in connections.whitespace_list_value(section, "local_domain_lists"))
        push(items, custom_reference_item(reference, "local_domain_list"));
    for (let reference in connections.whitespace_list_value(section, "local_subnet_lists"))
        push(items, custom_reference_item(reference, "local_subnet_list"));
    return items;
}

function collect_selected_lists_from_uci() {
    return collect_selected_lists(uci_core.section_objects(CONFIG_NAME, "section"));
}

function hex_port(port) {
    return sprintf("%04X", int(port));
}

function tcp_table_has_listen(path, port) {
    let data = fs.readfile(path);
    if (data == null)
        return false;

    let needle = ":" + hex_port(port);
    for (let line in split(as_string(data), "\n")) {
        if (index(line, needle) < 0)
            continue;
        if (match(line, /[ \t]0A[ \t]/) != null)
            return true;
    }
    return false;
}

function download_port_ready(port) {
    port = int(port || SB_SERVICE_MIXED_INBOUND_PORT);
    if (tcp_table_has_listen("/proc/net/tcp", port))
        return true;
    if (tcp_table_has_listen("/proc/net/tcp6", port))
        return true;
    return false;
}

function service_is_running() {
    return command_success_from_args([ SERVICE_INIT, "running" ]);
}

function read_xray_ports() {
    let data = null;
    try {
        data = json(fs.readfile(XRAY_PORTS_FILE) || "{}");
    }
    catch (e) {
        data = null;
    }
    return type(data) == "object" ? data : {};
}

function xray_section_socks_proxy_url(section_name) {
    section_name = trim_string(section_name);
    if (section_name == "")
        return "";
    let ports = read_xray_ports();
    let port = int(ports[section_name] || 0);
    if (port <= 0)
        return "";
    return "socks5h://" + SB_SERVICE_MIXED_INBOUND_ADDRESS + ":" + port;
}

function xray_socks_proxy_url(section_name) {
    section_name = trim_string(section_name);
    let ports = read_xray_ports();
    let port = int(ports[section_name] || 0);
    let used = section_name;
    if (port <= 0) {
        for (let name in ports) {
            let candidate = int(ports[name] || 0);
            if (candidate <= 0)
                continue;
            port = candidate;
            used = name;
            if (section_name != "")
                log_message("Xray SOCKS for '" + section_name + "' is missing; using '" + used + "'", "warn");
            break;
        }
    }
    if (port <= 0)
        return "";
    return "socks5h://" + SB_SERVICE_MIXED_INBOUND_ADDRESS + ":" + port;
}

function curl_proxy_spec(proxy_address) {
    proxy_address = trim_string(proxy_address);
    if (proxy_address == "")
        return "";
    if (index(proxy_address, "://") >= 0)
        return proxy_address;
    return "http://" + proxy_address;
}

function proxy_listen_port(proxy_address) {
    let spec = curl_proxy_spec(proxy_address);
    if (spec == "")
        return 0;
    let at = index(spec, "://");
    let rest = at >= 0 ? substr(spec, at + 3) : spec;
    let matched = match(rest, /:([0-9]+)$/);
    return matched ? int(matched[1]) : 0;
}

function self_pid() {
    let stat = as_string(fs.readfile("/proc/self/stat") || "");
    let space = index(stat, " ");
    let pid = space > 0 ? substr(stat, 0, space) : "";
    return match(pid, /^[0-9]+$/) != null ? pid : "";
}

function read_pid_file(path) {
    let text = trim_string(fs.readfile(path) || "");
    let newline = index(text, "\n");
    if (newline >= 0)
        text = substr(text, 0, newline);
    text = trim_string(text);
    return match(text, /^[0-9]+$/) != null ? text : "";
}

function command_capture(command) {
    let out = "/tmp/forkop-list-cache-cmd";
    system(command + " > " + shell_quote(out) + " 2>/dev/null");
    let text = as_string(fs.readfile(out) || "");
    try { fs.unlink(out); } catch (e) { }
    return text;
}

function process_cmdline(pid) {
    pid = trim_string(pid);
    if (match(pid, /^[0-9]+$/) == null)
        return "";
    // BusyBox ucode stops fs.readfile at the first NUL, so /proc/pid/cmdline
    // would be only the binary and the socks process looks dead.
    let text = trim_string(command_capture("tr '\\000' ' ' < /proc/" + pid + "/cmdline"));
    if (text != "")
        return text;
    let data = fs.readfile("/proc/" + pid + "/cmdline");
    if (data == null)
        return "";
    return replace(as_string(data), /\0/g, " ");
}

function process_alive(pid) {
    pid = trim_string(pid);
    return match(pid, /^[0-9]+$/) != null && command_success_from_args([ "kill", "-0", pid ]);
}

function download_socks_pid_matches(pid) {
    let cmd = process_cmdline(pid);
    return cmd != "" && index(cmd, DOWNLOAD_SOCKS_CONFIG) >= 0;
}

function read_download_socks_state() {
    return object_or_empty(read_json_file(DOWNLOAD_SOCKS_STATE));
}

function download_socks_owner_blocking(state) {
    let owner = trim_string(object_or_empty(state).owner);
    if (owner == "" || owner == self_pid())
        return false;
    return process_alive(owner);
}

function stop_download_socks() {
    let state = read_download_socks_state();
    if (download_socks_owner_blocking(state))
        return false;

    let pid = read_pid_file(DOWNLOAD_SOCKS_PID);
    if (pid == "")
        pid = trim_string(state.pid);
    if (download_socks_pid_matches(pid)) {
        command_success_from_args([ "kill", pid ]);
        command_success_from_args([ "sleep", "1" ]);
        if (download_socks_pid_matches(pid))
            command_success_from_args([ "kill", "-9", pid ]);
    }
    try { fs.unlink(DOWNLOAD_SOCKS_PID); } catch (e) { }
    try { fs.unlink(DOWNLOAD_SOCKS_STATE); } catch (e2) { }
    for (let name in [ "xray", "sing-box" ]) {
        let listed = replace(command_capture("pidof " + shell_quote(name)), /\n/g, " ");
        for (let candidate in split(listed, " ")) {
            candidate = trim_string(candidate);
            if (!download_socks_pid_matches(candidate))
                continue;
            command_success_from_args([ "kill", candidate ]);
            command_success_from_args([ "sleep", "1" ]);
            if (download_socks_pid_matches(candidate))
                command_success_from_args([ "kill", "-9", candidate ]);
        }
    }
    return true;
}

function download_socks_reusable(section_name) {
    if (service_is_running())
        return false;
    let state = read_download_socks_state();
    if (as_string(state.section) != section_name)
        return false;
    if (int(state.port || 0) != DOWNLOAD_SOCKS_PORT)
        return false;
    let pid = read_pid_file(DOWNLOAD_SOCKS_PID);
    if (pid == "")
        pid = trim_string(state.pid);
    if (!download_socks_pid_matches(pid))
        return false;
    return download_port_ready(DOWNLOAD_SOCKS_PORT);
}

function active_download_socks_address() {
    if (service_is_running())
        return "";
    let state = read_download_socks_state();
    let address = trim_string(state.address);
    if (address == "")
        return "";
    let pid = read_pid_file(DOWNLOAD_SOCKS_PID);
    if (pid == "")
        pid = trim_string(state.pid);
    if (!download_socks_pid_matches(pid))
        return "";
    if (!download_port_ready(int(state.port || DOWNLOAD_SOCKS_PORT)))
        return "";
    return address;
}

function download_section_object(section_name) {
    for (let section in uci_core.section_objects(CONFIG_NAME, "section")) {
        section = object_or_empty(section);
        if (as_string(section[".name"]) == section_name)
            return section;
    }
    return null;
}

function download_core_bin(core) {
    if (core == "xray")
        return getenv("XRAY_BIN") || "/usr/bin/xray";
    return getenv("FORKOP_SING_BOX_BIN") || getenv("SING_BOX_BIN") || "/usr/bin/sing-box";
}

function generate_download_socks_config(core, section_name) {
    if (!ensure_dir(DOWNLOAD_SOCKS_DIR))
        return false;
    let script = core == "xray" ? "/xray/generator.uc" : "/singbox/generator.uc";
    let args = [
        "ucode", "-L", FORKOP_LIB, FORKOP_LIB + script,
        "download-socks", section_name, DOWNLOAD_SOCKS_CONFIG, "" + DOWNLOAD_SOCKS_PORT
    ];
    let gen_log = DOWNLOAD_SOCKS_DIR + "/download-socks-gen.log";
    let ok = system(command_from_args(args) + " >" + shell_quote(gen_log) + " 2>&1") == 0;
    if (!ok || file_size(DOWNLOAD_SOCKS_CONFIG) == 0) {
        log_message("download socks config failed for '" + section_name + "' (" + core + ")", "error");
        return false;
    }
    return true;
}

function start_download_socks(settings) {
    if (service_is_running())
        return false;
    let section_name = trim_string(option(settings, "download_lists_via_proxy_section", ""));
    if (section_name == "")
        return false;
    if (download_socks_reusable(section_name)) {
        log_message("reusing download socks for section '" + section_name + "'", "info");
        return true;
    }
    if (!stop_download_socks()) {
        log_message("download socks is busy with another update", "warn");
        return false;
    }

    let section = download_section_object(section_name);
    if (section == null) {
        log_message("download section '" + section_name + "' was not found", "error");
        return false;
    }
    if (!connections.is_connections_action(option(section, "action", ""))) {
        log_message("download section '" + section_name + "' is not a connection", "error");
        return false;
    }

    let core = connections.proxy_core(section);
    let bin = download_core_bin(core);
    if (file_size(bin) == 0) {
        log_message("download socks binary is missing: " + bin, "error");
        return false;
    }
    if (!generate_download_socks_config(core, section_name))
        return false;

    let test_args = core == "xray"
        ? [ bin, "run", "-test", "-c", DOWNLOAD_SOCKS_CONFIG ]
        : [ bin, "check", "-c", DOWNLOAD_SOCKS_CONFIG ];
    if (system(command_from_args(test_args) + " >>" + shell_quote(DOWNLOAD_SOCKS_LOG) + " 2>&1") != 0) {
        log_message("download socks config was rejected by " + core, "error");
        return false;
    }

    try { fs.unlink(DOWNLOAD_SOCKS_LOG); } catch (e) { }
    let run_args = core == "xray"
        ? [ bin, "run", "-c", DOWNLOAD_SOCKS_CONFIG ]
        : [ bin, "run", "-c", DOWNLOAD_SOCKS_CONFIG, "-D", DOWNLOAD_SOCKS_DIR ];
    if (system("setsid " + command_from_args(run_args) + " >>" + shell_quote(DOWNLOAD_SOCKS_LOG) + " 2>&1 1000>&- & echo $! > " + shell_quote(DOWNLOAD_SOCKS_PID)) != 0) {
        log_message("failed to start download socks", "error");
        return false;
    }
    let pid = "";
    let attempt = 0;
    while (attempt < 5) {
        pid = read_pid_file(DOWNLOAD_SOCKS_PID);
        if (download_socks_pid_matches(pid))
            break;
        if (process_alive(pid) && download_port_ready(DOWNLOAD_SOCKS_PORT))
            break;
        command_success_from_args([ "sleep", "1" ]);
        attempt++;
    }
    if (!download_socks_pid_matches(pid) && !(process_alive(pid) && download_port_ready(DOWNLOAD_SOCKS_PORT))) {
        log_message("download socks process did not stay up", "error");
        stop_download_socks();
        return false;
    }

    let address = "socks5h://" + SB_SERVICE_MIXED_INBOUND_ADDRESS + ":" + DOWNLOAD_SOCKS_PORT;
    write_json_file(DOWNLOAD_SOCKS_STATE, {
        pid: int(pid),
        port: DOWNLOAD_SOCKS_PORT,
        address: address,
        core: core,
        config: DOWNLOAD_SOCKS_CONFIG,
        section: section_name,
        owner: self_pid()
    });
    log_message("started " + core + " download socks for '" + section_name + "' on port " + DOWNLOAD_SOCKS_PORT, "info");
    return true;
}

function download_proxy_address(settings, purpose) {
    if (type(settings) != "object")
        settings = settings_section();
    purpose = as_string(purpose || "lists");
    if (purpose != "components" && !service_is_running()) {
        let ephemeral = active_download_socks_address();
        if (ephemeral != "")
            return ephemeral;
        if (download_port_ready(DOWNLOAD_SOCKS_PORT))
            return "socks5h://" + SB_SERVICE_MIXED_INBOUND_ADDRESS + ":" + DOWNLOAD_SOCKS_PORT;
        log_message("Forkop is stopped and download socks is not listening", "error");
        return "";
    }
    let enabled_key = purpose == "components" ? "download_components_via_proxy" : "download_lists_via_proxy";
    let section_key = purpose == "components" ? "download_components_via_proxy_section" : "download_lists_via_proxy_section";
    if (!bool_option(settings, enabled_key, false))
        return "";
    let section_name = trim_string(option(settings, section_key, ""));
    if (section_name == "")
        section_name = trim_string(option(settings, "download_lists_via_proxy_section", ""));
    if (section_name == "")
        return "";
    if (connections.is_xray_primary())
        return xray_socks_proxy_url(section_name);
    let port = SB_SERVICE_MIXED_INBOUND_PORT + (purpose == "components" ? 1 : 0);
    return SB_SERVICE_MIXED_INBOUND_ADDRESS + ":" + port;
}

function lists_proxy_address(settings) {
    return download_proxy_address(settings, "lists");
}

function curl_fetch(url, output_path, proxy_address, timeout_seconds) {
    let args = [
        "curl", "-sS", "-L", "--fail", "--retry", "2",
        "--max-time", "" + int(timeout_seconds || 45),
        "-A", "forkop-list-cache/1.0.21",
        "-o", output_path,
        "--url", as_string(url)
    ];
    let spec = curl_proxy_spec(proxy_address);
    if (spec != "") {
        push(args, "-x");
        push(args, spec);
    }
    return system(command_from_args(args)) == 0 && file_size(output_path) > 0;
}

function proxy_fetch_ready(proxy_address) {
    if (as_string(proxy_address) == "")
        return true;
    let tmp = "/tmp/forkop-list-cache-probe";
    try { fs.unlink(tmp); } catch (e) { }
    let ok = curl_fetch("https://github.com", tmp, proxy_address, 8);
    try { fs.unlink(tmp); } catch (e2) { }
    return ok;
}

function ensure_download_section_up(settings) {
    if (type(settings) != "object")
        settings = settings_section();
    if (!bool_option(settings, "download_lists_via_proxy", false))
        return true;

    let section_name = trim_string(option(settings, "download_lists_via_proxy_section", ""));
    if (section_name == "") {
        log_message("download via section is enabled, but no section is selected", "error");
        return false;
    }

    if (!service_is_running()) {
        if (!start_download_socks(settings))
            return false;
        let address = "socks5h://" + SB_SERVICE_MIXED_INBOUND_ADDRESS + ":" + DOWNLOAD_SOCKS_PORT;
        let attempt = 0;
        while (attempt < DOWNLOAD_WAIT_SECONDS) {
            if (download_port_ready(DOWNLOAD_SOCKS_PORT) && proxy_fetch_ready(address)) {
                log_message("download section '" + section_name + "' can fetch through the temporary socks", "info");
                return true;
            }
            command_success_from_args([ "sleep", "1" ]);
            attempt++;
        }
        if (download_port_ready(DOWNLOAD_SOCKS_PORT)) {
            log_message("download section '" + section_name + "' socks is up, but proxy fetch is not ready yet", "warn");
            return true;
        }
        log_message("download section '" + section_name + "' socks did not start", "error");
        stop_download_socks();
        return false;
    }

    let proxy_address = lists_proxy_address(settings);
    let listen_port = proxy_listen_port(proxy_address);
    if (listen_port <= 0)
        listen_port = SB_SERVICE_MIXED_INBOUND_PORT;

    if (!download_port_ready(listen_port))
        log_message("waiting for section '" + section_name + "' proxy on port " + listen_port, "info");

    let attempt = 0;
    while (attempt < DOWNLOAD_WAIT_SECONDS) {
        if (download_port_ready(listen_port) && proxy_fetch_ready(proxy_address)) {
            log_message("download section '" + section_name + "' can fetch through the proxy", "info");
            return true;
        }
        command_success_from_args([ "sleep", "1" ]);
        attempt++;
    }

    log_message("download section '" + section_name + "' port is up, but proxy fetch is not ready yet", "warn");
    return download_port_ready(listen_port);
}

function install_download(src, filepath) {
    src = as_string(src);
    filepath = as_string(filepath);
    if (file_size(src) == 0)
        return false;
    let size = file_size(src);
    if (!gzip_file(src, filepath + ".gz"))
        return false;
    write_stored_size(filepath, size);
    let ram = cache_ram_path(filepath);
    if (src != ram) {
        let ram_slash = rindex(ram, "/");
        if (ram_slash > 0 && !ensure_dir(substr(ram, 0, ram_slash)))
            return file_size(filepath + ".gz") > 0;
        if (system("mv -f " + shell_quote(src) + " " + shell_quote(ram)) != 0)
            return file_size(filepath + ".gz") > 0;
    }
    bind_ram_alias(filepath, file_size(ram) > 0 ? ram : src);
    return file_size(filepath + ".gz") > 0;
}

function download_to_file(url, filepath, proxy_address) {
    if (!ensure_dir(LIST_RAM_DIR))
        return false;
    let tmp = cache_ram_path(filepath) + ".download";
    let tmp_slash = rindex(tmp, "/");
    if (tmp_slash > 0 && !ensure_dir(substr(tmp, 0, tmp_slash)))
        return false;
    try { fs.unlink(tmp); } catch (e) { }

    let attempt = 1;
    while (attempt <= 3) {
        if (as_string(proxy_address) != "") {
            log_message("fetch " + as_string(url) + " via section proxy", "info");
            if (curl_fetch(url, tmp, proxy_address, 45) && install_download(tmp, filepath))
                return true;
        }

        log_message("fetch " + as_string(url) + " directly", "info");
        if (curl_fetch(url, tmp, "", 45) && install_download(tmp, filepath))
            return true;

        log_message("attempt " + attempt + "/3 to cache " + as_string(url) + " failed", "warn");
        try { fs.unlink(tmp); } catch (e3) { }
        command_success_from_args([ "sleep", "2" ]);
        attempt++;
    }

    return false;
}

function empty_manifest() {
    return {
        version: int(LIST_CACHE_FORMAT),
        enabled: persist_enabled() ? true : false,
        updated_at: 0,
        items: []
    };
}

function read_manifest() {
    let data = object_or_empty(read_json_file(LIST_CACHE_MANIFEST));
    if (type(data.items) != "array")
        data = empty_manifest();
    data.enabled = persist_enabled() ? true : false;
    return data;
}

function write_manifest(items) {
    if (!ensure_dir(LIST_CACHE_DIR))
        return false;

    let manifest = {
        version: int(LIST_CACHE_FORMAT),
        enabled: persist_enabled() ? true : false,
        updated_at: now_seconds(),
        items: array_or_empty(items)
    };
    return write_json_file(LIST_CACHE_MANIFEST, manifest);
}

function item_status(item) {
    item = object_or_empty(item);
    if (item.local == true)
        return file_size(item.path) > 0 ? "ready" : "absent";
    if (stored_list_size(item.path) > 0)
        return "cached";
    return persist_enabled() ? "missing" : "disabled";
}

const PREVIEW_LINE_LIMIT = 500;
const SING_BOX_BIN = getenv("SING_BOX_BIN") || "/usr/bin/sing-box";

function find_selected_item(id) {
    id = trim_string(id);
    if (id == "")
        return null;
    for (let item in collect_selected_lists_from_uci()) {
        if (type(item) != "object")
            continue;
        if (as_string(item.id) == id || as_string(item.name) == id)
            return item;
    }
    return user_lists.selected_item(id);
}

function readable_item_path(path) {
    path = as_string(path);
    let restored = ensure_cached_alias(path);
    if (as_string(restored) != "" && file_size(restored) > 0)
        return restored;
    return file_size(path) > 0 ? path : "";
}

function push_preview_line(lines, seen, value) {
    value = trim_string(value);
    if (value == "" || seen[value])
        return;
    seen[value] = true;
    push(lines, value);
}

function collect_preview_lines(node, lines, seen) {
    if (type(node) == "array") {
        for (let item in node)
            collect_preview_lines(item, lines, seen);
        return;
    }
    if (type(node) != "object")
        return;
    let keys = [ "domain", "domain_suffix", "domain_keyword", "domain_regex", "ip_cidr" ];
    for (let key in keys) {
        let values = node[key];
        if (type(values) == "string")
            push_preview_line(lines, seen, values);
        else
            for (let value in array_or_empty(values))
                push_preview_line(lines, seen, value);
    }
    if (type(node.rules) == "array")
        collect_preview_lines(node.rules, lines, seen);
}

function preview_value(value) {
    value = as_string(value);
    if (length(value) < 3 || length(value) > 253)
        return false;
    if (value == "domain" || value == "domain_suffix" || value == "domain_keyword" ||
        value == "domain_regex" || value == "ip_cidr" || value == "rules" ||
        value == "version" || value == "process_name")
        return false;
    if (match(value, /^[A-Za-z0-9_.:*-]+$/) == null)
        return false;
    return index(value, ".") >= 0 || index(value, ":") >= 0;
}

function collect_preview_tokens(text, lines, seen) {
    text = as_string(text);
    let i = 0;
    let n = length(text);
    while (i < n && length(lines) <= PREVIEW_LINE_LIMIT) {
        if (substr(text, i, 1) != "\"") {
            i++;
            continue;
        }
        i++;
        let start = i;
        while (i < n) {
            let ch = substr(text, i, 1);
            if (ch == "\\") {
                i += 2;
                continue;
            }
            if (ch == "\"")
                break;
            i++;
        }
        if (i >= n || substr(text, i, 1) != "\"")
            break;
        let value = substr(text, start, i - start);
        i++;
        if (preview_value(value))
            push_preview_line(lines, seen, value);
    }
}

function read_file_prefix(path, limit) {
    path = as_string(path);
    limit = int(limit || 262144);
    if (limit < 4096)
        limit = 4096;
    if (!ensure_dir("/tmp/forkop-stage"))
        return "";
    let dest = "/tmp/forkop-stage/list-preview-head.txt";
    try { fs.unlink(dest); } catch (e) { }
    system("dd if=" + shell_quote(path) + " of=" + shell_quote(dest) + " bs=" + as_string(limit) + " count=1 2>/dev/null");
    let data = fs.readfile(dest);
    try { fs.unlink(dest); } catch (e2) { }
    return data == null ? "" : as_string(data);
}

function prefix_preview_lines(path) {
    let lines = [];
    collect_preview_tokens(read_file_prefix(path, 262144), lines, {});
    return lines;
}

function decompiled_preview_lines(path) {
    let lines = [];
    if (file_size(SING_BOX_BIN) == 0 || !ensure_dir("/tmp/forkop-stage"))
        return lines;
    let tmp = "/tmp/forkop-stage/list-preview-" + as_string(clock()[0]) + ".json";
    try { fs.unlink(tmp); } catch (e) { }
    let command = command_from_args([ SING_BOX_BIN, "rule-set", "decompile", path, "-o", tmp ]) + " >/dev/null 2>&1";
    if (file_size("/usr/bin/timeout") > 0)
        command = command_from_args([ "/usr/bin/timeout", "45" ]) + " " + command;
    else if (file_size("/bin/timeout") > 0)
        command = command_from_args([ "/bin/timeout", "45" ]) + " " + command;
    if (system(command) != 0 || file_size(tmp) == 0) {
        try { fs.unlink(tmp); } catch (e2) { }
        return lines;
    }
    if (file_size(tmp) > 262144) {
        lines = prefix_preview_lines(tmp);
        try { fs.unlink(tmp); } catch (e4) { }
        return lines;
    }
    let parsed = json_decode_text(fs.readfile(tmp));
    try { fs.unlink(tmp); } catch (e3) { }
    collect_preview_lines(parsed, lines, {});
    return lines;
}

function text_preview_lines(path) {
    let data = fs.readfile(path);
    if (data == null)
        return null;
    data = as_string(data);
    if (index(data, "\0") >= 0)
        return null;
    let lines = [];
    for (let line in split(data, "\n")) {
        line = trim_string(line);
        if (line != "")
            push(lines, line);
    }
    return lines;
}

function limited_preview(lines) {
    let total = length(lines);
    let shown = [];
    let count = 0;
    for (let line in lines) {
        if (count >= PREVIEW_LINE_LIMIT)
            break;
        push(shown, line);
        count++;
    }
    return {
        text: join("\n", shown),
        total,
        shown: count,
        truncated: total > count
    };
}

const PREVIEW_ROOT = "/tmp/forkop-list-preview";
const PREVIEW_PAGE_SIZE = 500;

function preview_token_ok(token) {
    return match(as_string(token), /^[0-9a-f]{12}$/) != null;
}

function preview_dir(token) {
    if (!preview_token_ok(token))
        return "";
    return PREVIEW_ROOT + "/" + token;
}

function remove_preview_tree(path) {
    path = as_string(path);
    if (path != PREVIEW_ROOT && index(path, PREVIEW_ROOT + "/") != 0)
        return;
    if (index(path, "..") >= 0)
        return;
    system("rm -rf " + shell_quote(path));
}

function clear_previews() {
    remove_preview_tree(PREVIEW_ROOT);
}

function capture_command(command) {
    if (!ensure_dir("/tmp/forkop-stage"))
        return "";
    let dest = "/tmp/forkop-stage/list-preview-capture.txt";
    try { fs.unlink(dest); } catch (e) { }
    system(as_string(command) + " > " + shell_quote(dest) + " 2>/dev/null");
    let data = fs.readfile(dest);
    try { fs.unlink(dest); } catch (e2) { }
    return data == null ? "" : as_string(data);
}

function count_text_lines(path) {
    let data = trim_string(capture_command("wc -l " + shell_quote(path)));
    let parts = split(data, /[ \t]+/);
    return int(parts[0] || 0);
}

function file_has_nul(path) {
    let input = fs.open(as_string(path), "r");
    if (!input)
        return false;
    let head = as_string(input.read(4096));
    input.close();
    return index(head, "\0") >= 0;
}

function drain_preview_strings(text) {
    let values = [];
    let rest = "";
    let i = 0;
    let n = length(text);
    while (i < n) {
        let quote = index(substr(text, i), "\"");
        if (quote < 0)
            break;
        let start = i + quote + 1;
        let end = index(substr(text, start), "\"");
        if (end < 0) {
            rest = substr(text, start - 1);
            break;
        }
        let value = substr(text, start, end);
        i = start + end + 1;
        if (preview_value(value))
            push(values, value);
    }
    return { values, rest };
}

function stream_ruleset_lines(src, dest) {
    let input = fs.open(as_string(src), "r");
    let output = fs.open(as_string(dest), "w");
    if (!input || !output) {
        if (input)
            input.close();
        if (output)
            output.close();
        return false;
    }
    let carry = "";
    let total = 0;
    while (true) {
        let chunk = input.read(65536);
        if (chunk == null || chunk == "")
            break;
        let drained = drain_preview_strings(carry + as_string(chunk));
        carry = drained.rest;
        if (length(carry) > 4096)
            carry = substr(carry, length(carry) - 4096);
        for (let value in drained.values) {
            output.write(value + "\n");
            total++;
        }
    }
    input.close();
    output.close();
    return total > 0;
}

function extract_ruleset_lines(raw, dest) {
    let pattern = "\"[A-Za-z0-9_.:*-]+\"";
    let command = "grep -a -o -E -- " + shell_quote(pattern) + " " + shell_quote(raw) +
        " | sed -e 's/^\"//' -e 's/\"$//' | grep -a -E '[.:]' > " + shell_quote(dest);
    system(command + " 2>/dev/null");
    if (file_size(dest) > 0)
        return true;
    try { fs.unlink(dest); } catch (e) { }
    return stream_ruleset_lines(raw, dest);
}

function decompile_to_lines(path, raw, dest) {
    if (file_size(SING_BOX_BIN) == 0)
        return false;
    try { fs.unlink(raw); } catch (e) { }
    try { fs.unlink(dest); } catch (e2) { }
    let command = command_from_args([ SING_BOX_BIN, "rule-set", "decompile", path, "-o", raw ]) + " >/dev/null 2>&1";
    if (file_size("/usr/bin/timeout") > 0)
        command = command_from_args([ "/usr/bin/timeout", "45" ]) + " " + command;
    else if (file_size("/bin/timeout") > 0)
        command = command_from_args([ "/bin/timeout", "45" ]) + " " + command;
    let ok = system(command) == 0 && file_size(raw) > 0 && extract_ruleset_lines(raw, dest);
    return ok && file_size(dest) > 0;
}

function copy_text_lines(src, dest) {
    if (file_has_nul(src))
        return false;
    system("sed '/^[[:space:]]*$/d' " + shell_quote(src) + " > " + shell_quote(dest) + " 2>/dev/null");
    return file_size(dest) > 0;
}

function community_subnet_names() {
    return {
        twitter: true,
        meta: true,
        telegram: true,
        cloudflare: true,
        hetzner: true,
        ovh: true,
        digitalocean: true,
        cloudfront: true,
        discord: true,
        roblox: true
    };
}

function subnet_source_paths(name) {
    name = trim_string(name);
    if (community_subnet_names()[name] != true)
        return [];
    let rels = [ "Subnets/IPv4/" + name + ".lst" ];
    if (name != "roblox")
        push(rels, "Subnets/IPv6/" + name + ".lst");
    let paths = [];
    for (let rel in rels) {
        let ready = ensure_cached_alias(LIST_CACHE_DIR + "/" + rel);
        if (ready != "")
            push(paths, ready);
    }
    return paths;
}

function write_subnet_preview(sources, dest) {
    let quoted = [];
    for (let path in sources)
        push(quoted, shell_quote(path));
    if (length(quoted) == 0)
        return false;
    try { fs.unlink(dest); } catch (e) { }
    let command = "cat " + join(" ", quoted) +
        " | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -E '^[0-9A-Fa-f:.]+(/[0-9]{1,3})?$' > " +
        shell_quote(dest);
    system(command + " 2>/dev/null");
    return file_size(dest) > 0;
}

function append_cidr_lines(raw, dest) {
    if (file_size(raw) == 0)
        return;
    let pattern = "\"[0-9]{1,3}(\\.[0-9]{1,3}){3}(/[0-9]{1,2})?\"|\"[0-9A-Fa-f:]*:[0-9A-Fa-f:]+(/[0-9]{1,3})?\"";
    system("grep -a -o -E -- " + shell_quote(pattern) + " " + shell_quote(raw) +
        " | sed -e 's/^\"//' -e 's/\"$//' >> " + shell_quote(dest) + " 2>/dev/null");
}

function clean_plain_lines(src, dest) {
    if (file_has_nul(src))
        return false;
    system("sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' " + shell_quote(src) +
        " | grep -v '^$' > " + shell_quote(dest) + " 2>/dev/null");
    return file_size(dest) > 0;
}

function separate_custom_preview(dir, lines) {
    let domains = dir + "/domains.txt";
    let subnets = dir + "/subnets.txt";
    let pattern = "^[0-9]{1,3}(\\.[0-9]{1,3}){3}(/[0-9]{1,2})?$|^[0-9A-Fa-f:]*:[0-9A-Fa-f:]+(/[0-9]{1,3})?$";
    system("grep -E -- " + shell_quote(pattern) + " " + shell_quote(lines) + " > " + shell_quote(subnets) + " 2>/dev/null");
    system("grep -E -v -- " + shell_quote(pattern) + " " + shell_quote(lines) + " > " + shell_quote(domains) + " 2>/dev/null");
    if (file_size(subnets) > 0 && file_size(domains) > 0) {
        system("mv -f " + shell_quote(domains) + " " + shell_quote(lines) + " 2>/dev/null");
        return;
    }
    try { fs.unlink(subnets); } catch (e) { }
    try { fs.unlink(domains); } catch (e2) { }
}

function prepare_preview(item, path) {
    clear_previews();
    if (!ensure_dir(PREVIEW_ROOT))
        return { ok: false, error: "unreadable", name: as_string(item.name) };
    let token = sprintf("%08x%04x", int(clock()[0]) % 4294967296, int(clock()[1] || 0) % 65536);
    let dir = preview_dir(token);
    if (dir == "" || !ensure_dir(dir))
        return { ok: false, error: "unreadable", name: as_string(item.name) };
    let lines = dir + "/lines.txt";
    let raw = dir + "/raw.json";
    let ext = singbox_rulesets.file_extension(item.url);
    let plain = ext == "lst" || ext == "txt" || ext == "list" || ext == "conf";
    let ready = false;
    if (plain)
        ready = clean_plain_lines(path, lines);
    else if (ext == "json" && !file_has_nul(path))
        ready = extract_ruleset_lines(path, lines);
    else
        ready = decompile_to_lines(path, raw, lines);
    if (!ready && !plain)
        ready = extract_ruleset_lines(path, lines);
    if (ready && !plain && item.builtin != true && file_size(raw) > 0)
        append_cidr_lines(raw, lines);
    if (!plain && item.builtin != true && file_size(path) > 0 && ext == "json")
        append_cidr_lines(path, lines);
    try { fs.unlink(raw); } catch (e) { }
    if (ready && item.builtin != true)
        separate_custom_preview(dir, lines);
    let total = ready ? count_text_lines(lines) : 0;
    if (total <= 0) {
        remove_preview_tree(dir);
        return { ok: false, error: "unreadable", name: as_string(item.name) };
    }
    let subnet_sources = item.kind == "community" ? subnet_source_paths(item.name) : [];
    if (length(subnet_sources) > 0)
        write_subnet_preview(subnet_sources, dir + "/subnets.txt");
    write_text_file(dir + "/name", as_string(item.name));
    write_text_file(dir + "/total", sprintf("%d\n", total));
    return { ok: true, token, total, name: as_string(item.name) };
}

function preview_has_subnets(dir) {
    return file_size(dir + "/subnets.txt") > 0;
}

function preview_view_name(view, dir) {
    if (as_string(view) == "subnets" && preview_has_subnets(dir))
        return "subnets";
    return "domains";
}

function preview_query_text(query) {
    query = replace(trim_string(query), /[\r\n]/g, "");
    if (length(query) > 200)
        query = substr(query, 0, 200);
    return query;
}

function preview_page(token, page, view, query) {
    let dir = preview_dir(token);
    if (dir == "" || file_size(dir + "/lines.txt") == 0)
        return { ok: false, error: "missing" };
    let has_subnets = preview_has_subnets(dir);
    view = preview_view_name(view, dir);
    let lines_path = view == "subnets" ? dir + "/subnets.txt" : dir + "/lines.txt";
    if (file_size(lines_path) == 0)
        return { ok: false, error: "missing" };
    query = preview_query_text(query);
    let total = query == "" ? count_text_lines(lines_path) : int(trim_string(capture_command(
        "grep -F -i -c -e " + shell_quote(query) + " " + shell_quote(lines_path)
    )));
    let name = trim_string(fs.readfile(dir + "/name") || "");
    if (query != "" && total <= 0)
        return {
            ok: true,
            token,
            name,
            page: 1,
            pages: 1,
            total: 0,
            page_size: PREVIEW_PAGE_SIZE,
            view,
            has_subnets,
            query,
            text: ""
        };
    if (total <= 0)
        return { ok: false, error: "missing" };
    let pages = int((total + PREVIEW_PAGE_SIZE - 1) / PREVIEW_PAGE_SIZE);
    if (pages < 1)
        pages = 1;
    page = int(page || 1);
    if (page < 1)
        page = 1;
    if (page > pages)
        page = pages;
    let start = (page - 1) * PREVIEW_PAGE_SIZE + 1;
    let end = page * PREVIEW_PAGE_SIZE;
    let text = query == ""
        ? capture_command("sed -n " + shell_quote(sprintf("%d,%dp", start, end)) + " " + shell_quote(lines_path))
        : capture_command(
            "grep -F -i -e " + shell_quote(query) + " " + shell_quote(lines_path) +
            " | sed -n " + shell_quote(sprintf("%d,%dp", start, end))
        );
    return {
        ok: true,
        token,
        name,
        page,
        pages,
        total,
        page_size: PREVIEW_PAGE_SIZE,
        view,
        has_subnets,
        query,
        text
    };
}

function preview_close(token) {
    let dir = preview_dir(token);
    if (dir == "")
        return { ok: false, error: "missing" };
    remove_preview_tree(dir);
    return { ok: true };
}

function preview_selected(id) {
    let item = find_selected_item(id);
    if (item == null)
        return { ok: false, error: "missing" };
    let path = readable_item_path(item.path);
    if (path == "")
        return { ok: false, error: "missing", name: as_string(item.name) };
    let prepared = prepare_preview(item, path);
    if (!prepared.ok)
        return prepared;
    return preview_page(prepared.token, 1);
}

function flash_bytes(path) {
    path = as_string(path);
    if (path == "" || file_stat(path) == null)
        path = "/etc";
    if (file_stat(path) == null)
        path = "/";
    let data = capture_command("df -Pk " + shell_quote(path));
    let available = 0;
    let total = 0;
    for (let line in split(as_string(data), "\n")) {
        let parts = split(trim_string(line), /[ \t]+/);
        if (length(parts) < 4 || parts[0] == "Filesystem")
            continue;
        total = int(parts[1]) * 1024;
        available = int(parts[3]) * 1024;
    }
    return { available, total };
}

function directory_bytes(path) {
    path = as_string(path);
    if (path == "" || file_stat(path) == null)
        return 0;
    let names = fs.lsdir(path);
    if (type(names) != "array")
        return file_size(path);
    let total = 0;
    for (let name in names) {
        name = as_string(name);
        if (name == "." || name == "..")
            continue;
        total += directory_bytes(path + "/" + name);
    }
    return total;
}

function cache_file_base(name) {
    name = as_string(name);
    if (match(name, /\.gz\.size$/) != null)
        return substr(name, 0, length(name) - 8);
    if (match(name, /\.gz$/) != null)
        return substr(name, 0, length(name) - 3);
    return name;
}

function selected_keep_names(selected) {
    let keep = { "manifest.json": true };
    for (let item in array_or_empty(selected))
        keep[cache_basename(item.url)] = true;
    return keep;
}

function selected_community_names(selected) {
    let names = {};
    for (let item in array_or_empty(selected)) {
        if (as_string(object_or_empty(item).kind) != "community")
            continue;
        let name = as_string(item.name);
        if (name != "")
            names[name] = true;
    }
    return names;
}

function itdog_dat_needed(names) {
    for (let name in object_or_empty(names)) {
        if (name != "ads_hagezi_pro" && name != "supercell" && name != "github")
            return true;
    }
    return false;
}

function srs_name_unused(name, keep) {
    name = as_string(name);
    if (name == "." || name == ".." || name == "manifest.json")
        return false;
    if (name == "xray" || name == "sing-box" || name == "Subnets")
        return false;
    let base = cache_file_base(name);
    if (keep[base] || keep[name])
        return false;
    return match(name, /\.tmp$/) != null || match(name, /\.(srs|json)(\.gz|\.gz\.size)?$/) != null;
}

function subnet_service_from_filename(name) {
    let base = cache_file_base(name);
    if (match(base, /\.lst$/) != null)
        return substr(base, 0, length(base) - 4);
    return "";
}

function xray_cache_file_needed(name, names) {
    let base = cache_file_base(name);
    names = object_or_empty(names);
    if (base == "allow-domains.dat")
        return itdog_dat_needed(names);
    if (base == "adlist.dat")
        return names["ads_hagezi_pro"] == true;
    if (base == "supercell.json")
        return names["supercell"] == true;
    if (base == "v2fly-geosite.dat" || base == "geosite.dat" || base == "github.list")
        return names["github"] == true;
    return true;
}

function push_unused_files(paths, dir, predicate) {
    let names = fs.lsdir(dir);
    if (type(names) != "array")
        return;
    for (let name in names) {
        name = as_string(name);
        if (name == "." || name == "..")
            continue;
        let path = as_string(dir) + "/" + name;
        if (type(fs.lsdir(path)) == "array")
            continue;
        if (predicate(name))
            push(paths, path);
    }
}

function unused_cache_paths(selected) {
    if (type(selected) != "array")
        selected = collect_selected_lists_from_uci();
    let keep = selected_keep_names(selected);
    let communities = selected_community_names(selected);
    let subnets = community_subnet_names();
    let paths = [];
    push_unused_files(paths, LIST_CACHE_DIR, function(name) {
        return srs_name_unused(name, keep);
    });
    push_unused_files(paths, singbox_cache_dir(), function(name) {
        return srs_name_unused(name, keep);
    });
    for (let dir in [
        LIST_CACHE_DIR + "/Subnets/IPv4",
        LIST_CACHE_DIR + "/Subnets/IPv6",
        LIST_CACHE_DIR + "/xray/Subnets/IPv4",
        LIST_CACHE_DIR + "/xray/Subnets/IPv6"
    ]) {
        push_unused_files(paths, dir, function(name) {
            let service = subnet_service_from_filename(name);
            if (service == "" || subnets[service] != true)
                return false;
            return communities[service] != true;
        });
    }
    push_unused_files(paths, LIST_CACHE_DIR + "/xray", function(name) {
        return !xray_cache_file_needed(name, communities);
    });
    return paths;
}

function paths_bytes(paths) {
    let total = 0;
    for (let path in array_or_empty(paths))
        total += file_size(path);
    return total;
}

function decorate_item(item) {
    item = object_or_empty(item);
    let owned = user_lists.meta(item);
    let size = stored_list_size(item.path);
    let mtime = file_mtime(item.path + ".gz");
    if (mtime <= 0)
        mtime = file_mtime(item.path);
    return {
        id: as_string(item.id),
        name: owned.name != "" ? owned.name : as_string(item.name),
        kind: owned.kind != "" ? owned.kind : as_string(item.kind),
        builtin: item.builtin == true && owned.edit != "user",
        local: item.local == true || owned.edit == "user",
        url: as_string(item.url),
        path: as_string(item.path),
        edit: as_string(owned.edit),
        user_id: as_string(owned.user_id),
        size,
        mtime,
        status: item_status(item)
    };
}

function srs_reference(reference, assume_binary) {
    reference = trim_string(reference);
    if (reference == "")
        return "";
    let ext = singbox_rulesets.file_extension(reference);
    if (ext != "srs" && !(assume_binary && ext == ""))
        return "";
    let path = reference;
    if (substr(reference, 0, 1) != "/")
        path = usable_local_path(reference);
    if (path == "" || file_size(path) <= 0)
        return "";
    return path;
}

function note_srs_kind(version_names, broken_names, truncated_names, partial_names, label, kind) {
    if (kind == "version")
        push(version_names, label);
    else if (kind == "broken")
        push(broken_names, label);
    else if (kind == "truncated")
        push(truncated_names, label);
    else if (kind == "partial")
        push(partial_names, label);
    else if (kind == "truncated-partial") {
        push(truncated_names, label);
        push(partial_names, label);
    }
}

function push_unread(version_names, broken_names, truncated_names, partial_names, seen, reference, assume_binary, needed) {
    if (!needed)
        return;
    let path = srs_reference(reference, assume_binary);
    if (path == "" || seen[path])
        return;
    seen[path] = true;
    let kind = "";
    try {
        kind = require("xray.srs").problem(path);
    }
    catch (e) {
        kind = "";
    }
    note_srs_kind(version_names, broken_names, truncated_names, partial_names, reference, kind);
}

function push_named_srs(version_names, broken_names, truncated_names, partial_names, seen, label, path) {
    path = as_string(path);
    if (path == "" || seen[path])
        return;
    seen[path] = true;
    let kind = "";
    try {
        kind = require("xray.srs").problem(path);
    }
    catch (e) {
        kind = "";
    }
    note_srs_kind(version_names, broken_names, truncated_names, partial_names, label, kind);
}

function section_list_warnings() {
    let warnings = [];
    let xray = connections.is_xray_primary();
    for (let section in uci_core.section_objects(CONFIG_NAME, "section")) {
        section = object_or_empty(section);
        let name = option(section, ".name", "");
        if (name == "")
            continue;
        let missing = [];
        let empty = [];
        let unread_version = [];
        let unread = [];
        let truncated = [];
        let partial = [];
        let seen = {};
        let seen_srs = {};
        for (let item in section_list_items(section)) {
            if (type(item) != "object")
                continue;
            let label = as_string(item.name);
            if (label == "" || seen[label])
                continue;
            seen[label] = true;
            let status = item_status(item);
            if (status == "missing")
                push(missing, label);
            else if (status == "absent")
                push(empty, label);
        }
        for (let reference in connections.rule_sets(section))
            push_unread(unread_version, unread, truncated, partial, seen_srs, reference, true, xray);
        for (let reference in connections.rule_sets_with_subnets(section))
            push_unread(unread_version, unread, truncated, partial, seen_srs, reference, true, true);
        for (let reference in connections.whitespace_list_value(section, "domain_ip_lists"))
            push_unread(unread_version, unread, truncated, partial, seen_srs, reference, false, xray);
        if (xray) {
            for (let community in connections.community_lists(section)) {
                let path = "";
                try {
                    path = require("xray.geodata").community_srs_path(community);
                }
                catch (e) {
                    path = "";
                }
                push_named_srs(unread_version, unread, truncated, partial, seen_srs, community, path);
            }
        }
        if (length(missing) == 0 && length(empty) == 0 && length(unread_version) == 0 && length(unread) == 0 && length(truncated) == 0 && length(partial) == 0)
            continue;
        push(warnings, {
            section: name,
            missing: missing,
            empty: empty,
            unread_version: unread_version,
            unread: unread,
            truncated: truncated,
            partial: partial
        });
    }
    return warnings;
}

function status_object() {
    let settings = settings_section();
    let selected = collect_selected_lists_from_uci();
    let items = [];
    for (let item in selected)
        push(items, decorate_item(item));
    let seen_paths = {};
    for (let item in items)
        seen_paths[as_string(item.path)] = true;
    for (let extra in user_lists.unattached(seen_paths))
        push(items, decorate_item(extra));

    let flash = flash_bytes(LIST_CACHE_DIR);
    let unused = unused_cache_paths(selected);
    return {
        version: int(LIST_CACHE_FORMAT),
        enabled: persist_enabled(settings) ? true : false,
        dir: LIST_CACHE_DIR,
        download_via_section: bool_option(settings, "download_lists_via_proxy", false),
        download_section: option(settings, "download_lists_via_proxy_section", ""),
        updated_at: int(object_or_empty(read_manifest()).updated_at || 0),
        count: length(items),
        cached: length(filter(items, function(item) { return item.status == "cached"; })),
        cache_bytes: directory_bytes(LIST_CACHE_DIR),
        unused_bytes: paths_bytes(unused),
        flash_free: flash.available,
        flash_total: flash.total,
        items,
        section_warnings: section_list_warnings()
    };
}

function filter(values, predicate) {
    let result = [];
    for (let value in array_or_empty(values))
        if (predicate(value))
            push(result, value);
    return result;
}

function prune_cached_names(dir, keep, skip_engine_dirs) {
    let names = fs.lsdir(dir);
    if (type(names) != "array")
        return;

    for (let name in names) {
        name = as_string(name);
        if (name == "." || name == ".." || name == "manifest.json")
            continue;
        if (skip_engine_dirs && (name == "xray" || name == "sing-box" || name == "Subnets"))
            continue;
        let base = name;
        if (match(base, /\.gz\.size$/) != null)
            base = substr(base, 0, length(base) - 8);
        else if (match(base, /\.gz$/) != null)
            base = substr(base, 0, length(base) - 3);
        if (keep[base] || keep[name])
            continue;
        if (match(name, /\.tmp$/) != null || match(name, /\.(srs|json)(\.gz|\.gz\.size)?$/) != null) {
            try { fs.unlink(dir + "/" + name); } catch (e) { }
        }
    }
}

function prune_unselected(selected) {
    let keep = {
        "manifest.json": true
    };
    for (let item in array_or_empty(selected))
        keep[cache_basename(item.url)] = true;

    prune_cached_names(LIST_CACHE_DIR, keep, true);
    prune_cached_names(singbox_cache_dir(), keep, false);
}

function prune_unused(selected) {
    if (type(selected) != "array")
        selected = collect_selected_lists_from_uci();
    let paths = unused_cache_paths(selected);
    let freed = paths_bytes(paths);
    for (let path in paths) {
        try { fs.unlink(path); } catch (e) { }
    }
    prune_unselected(selected);
    return { ok: true, freed, removed: length(paths) };
}

function persist_selected_lists(settings, proxy_address, refresh) {
    if (type(settings) != "object")
        settings = settings_section();
    if (!persist_enabled(settings))
        return true;

    if (!ensure_dir(LIST_CACHE_DIR)) {
        log_message("unable to create " + LIST_CACHE_DIR, "error");
        return false;
    }

    let refresh_existing = refresh !== false;
    let selected = collect_selected_lists_from_uci();
    if (length(selected) == 0) {
        write_manifest([]);
        prune_unselected([]);
        log_message("no selected lists to cache", "info");
        return true;
    }

    if (!refresh_existing) {
        let missing = false;
        for (let item in selected) {
            if (type(item) != "object" || item.local == true)
                continue;
            adopt_legacy_singbox_cache(item.path, legacy_cache_path(item.url));
            if (stored_list_size(item.path) <= 0)
                missing = true;
        }
        if (!missing) {
            log_message("saved lists are already on flash; GitHub was not contacted", "info");
            return { ok: true, changed: false, items: [] };
        }
    }

    if (!ensure_download_section_up(settings))
        return false;

    let live_proxy = lists_proxy_address(settings);
    if (live_proxy != "")
        proxy_address = live_proxy;
    else if (as_string(proxy_address) == "")
        proxy_address = live_proxy;

    let ok = true;
    let stored = [];
    let changed = false;

    for (let item in selected) {
        if (item.local == true) {
            push(stored, decorate_item(item));
            continue;
        }
        adopt_legacy_singbox_cache(item.path, legacy_cache_path(item.url));
        let previous_size = stored_list_size(item.path);
        if (!refresh_existing && previous_size > 0) {
            push(stored, decorate_item(item));
            continue;
        }
        if (download_to_file(item.url, item.path, proxy_address)) {
            let decorated = decorate_item(item);
            if (decorated.size != previous_size)
                changed = true;
            push(stored, decorated);
            log_message("cached " + item.name + " -> " + item.path, "info");
        }
        else if (previous_size > 0) {
            push(stored, decorate_item(item));
            log_message("keeping previous local copy of " + item.name, "warn");
        }
        else {
            ok = false;
            push(stored, decorate_item(item));
            log_message("failed to cache " + item.name, "error");
        }
    }

    write_manifest(stored);
    prune_unselected(selected);
    return { ok, changed, items: stored };
}

function print_status_json() {
    print(sprintf("%J", status_object()), "\n");
}

function module_exports() {
    return {
        gzip_file,
        gunzip_file,
        persist_enabled,
        cache_dir,
        cache_path_for_url,
        ensure_cached_alias,
        usable_local_path,
        local_entry,
        collect_selected_lists,
        collect_selected_lists_from_uci,
        ensure_download_section_up,
        persist_selected_lists,
        stop_download_socks,
        service_is_running,
        download_port_ready,
        proxy_listen_port,
        preview_selected,
        preview_page,
        preview_close,
        find_selected_item,
        download_to_file,
        lists_proxy_address,
        download_proxy_address,
        xray_socks_proxy_url,
        xray_section_socks_proxy_url,
        curl_proxy_spec,
        status_object,
        section_list_warnings,
        print_status_json,
        prune_unused,
        unused_cache_paths
    };
}

if ((sourcepath(1) != null && sourcepath(1) != "") || ARGV[0] == null)
    return module_exports();

let mode = ARGV[0] || "";

if (mode == "status-json")
    print_status_json();
else if (mode == "section-warnings")
    print(sprintf("%J", section_list_warnings()), "\n");
else if (mode == "persist") {
    let result = persist_selected_lists();
    stop_download_socks();
    if (type(result) == "object")
        exit(result.ok ? 0 : 1);
    exit(result ? 0 : 1);
}
else if (mode == "cache-path")
    print(cache_path_for_url(ARGV[1] || ""), "\n");
else if (mode == "ensure-download-section")
    exit(ensure_download_section_up() ? 0 : 1);
else if (mode == "prune") {
    let result = prune_unused();
    print(sprintf("%J", result), "\n");
    exit(result.ok ? 0 : 1);
}
else {
    warn("Usage: routing/list_cache.uc <status-json|section-warnings|persist|cache-path|ensure-download-section|prune> ...\n");
    exit(1);
}
