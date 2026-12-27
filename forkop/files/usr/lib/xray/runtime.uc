#!/usr/bin/env ucode

let fs = require("fs");
let uci_core = require("core.uci");
let connections = require("config.connections");
let xray_constants = require("xray.constants");
let engine = require("core.engine");
let urltest_step = "init";
let urltest_chosen = {};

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
    let status = int(system(command));
    return status > 255 ? int(status / 256) : status;
}

function command_success(command) {
    return command_status("(" + command + ") >/dev/null 2>&1") == 0;
}

function command_success_from_args(args) {
    return command_success(command_from_args(args));
}

function command_output(command) {
    let pipe = fs.popen(command, "r");
    if (!pipe)
        return "";
    let data = pipe.read("all");
    pipe.close();
    return data == null ? "" : as_string(data);
}

function command_output_from_args(args) {
    return command_output(command_from_args(args));
}

function file_exists(path) {
    return fs.stat(path) != null;
}

function file_executable(path) {
    let st = fs.stat(path);
    return st != null && st.type == "file";
}

function write_file(path, value) {
    return fs.writefile(path, as_string(value));
}

function read_file(path) {
    let data = fs.readfile(path);
    return data == null ? "" : as_string(data);
}

function remove_file(path) {
    fs.unlink(path);
}

function ensure_dir(path) {
    path = as_string(path);
    if (path == "" || path == "/" || path == ".")
        return true;
    if (fs.stat(path) != null)
        return true;
    system("mkdir -p " + shell_quote(path) + " >/dev/null 2>&1");
    return fs.stat(path) != null;
}

function copy_file(src, dest) {
    src = as_string(src);
    dest = as_string(dest);
    if (src == "" || dest == "" || src == dest || !file_exists(src))
        return false;
    let slash = rindex(dest, "/");
    if (slash > 0 && !ensure_dir(substr(dest, 0, slash)))
        return false;
    return command_success("cp -f " + shell_quote(src) + " " + shell_quote(dest));
}

function file_md5(path) {
    if (!file_exists(path))
        return "";
    let fields = split(trim(command_output("md5sum " + shell_quote(path) + " 2>/dev/null")), /[ \t\r\n]+/);
    return length(fields) > 0 ? as_string(fields[0]) : "";
}

function file_content_stamp(path) {
    path = as_string(path);
    if (!file_exists(path))
        return path + ":missing";
    let st = fs.stat(path);
    let size = st == null ? 0 : int(st.size || 0);
    return path + ":" + as_string(size) + ":" + file_md5(path);
}

function subscription_cache_stamp() {
    let dir = getenv("TMP_SUBSCRIPTION_FOLDER") || "/tmp/sing-box/subscriptions";
    let stamps = [];
    for (let path in fs.glob(dir + "/*.json"))
        push(stamps, file_content_stamp(path));
    for (let suffix in [ ".url", ".user_agent", ".hwid" ]) {
        for (let path in fs.glob(dir + "/*" + suffix))
            push(stamps, file_content_stamp(path));
    }
    sort(stamps);
    if (length(stamps) == 0)
        return dir + ":empty";
    return join("\n", stamps);
}

function config_input_fingerprint() {
    let body = join("\n", [
        file_content_stamp((getenv("FORKOP_LIB") || "/usr/lib/forkop") + "/xray/generator.uc"),
        file_content_stamp("/etc/config/forkop"),
        file_content_stamp(xray_constants.XRAY_SELECTED_FILE),
        file_content_stamp(xray_constants.ALLOW_DOMAINS_DAT),
        file_content_stamp(xray_constants.ALLOW_DOMAINS_DAT_ETC),
        file_content_stamp(xray_constants.XRAY_LOCATION_ASSET + "/geosite.dat"),
        file_content_stamp(xray_constants.XRAY_LOCATION_ASSET + "/adlist.dat"),
        subscription_cache_stamp(),
        "balancer-live-switch-3"
    ]);
    let tmp = "/tmp/forkop-xray-fp." + as_string(clock()[0]);
    write_file(tmp, body + "\n");
    let sum = file_md5(tmp);
    remove_file(tmp);
    return sum;
}

function read_config_stamp() {
    let result = { fingerprint: "", config_md5: "", validated: false };
    for (let line in split(read_file(xray_constants.XRAY_CONFIG_STAMP), "\n")) {
        let sep = index(line, "=");
        if (sep <= 0)
            continue;
        let key = substr(line, 0, sep);
        let value = substr(line, sep + 1);
        if (key == "fingerprint")
            result.fingerprint = value;
        else if (key == "config_md5")
            result.config_md5 = value;
        else if (key == "validated")
            result.validated = value == "1";
    }
    return result;
}

function write_config_stamp(stamp) {
    stamp = object_or_empty(stamp);
    ensure_dir("/etc/forkop");
    write_file(xray_constants.XRAY_CONFIG_STAMP,
        "fingerprint=" + as_string(stamp.fingerprint) + "\n" +
        "config_md5=" + as_string(stamp.config_md5) + "\n" +
        "validated=" + (stamp.validated ? "1" : "0") + "\n");
}

function persist_runtime_sidecars() {
    let dir = xray_constants.XRAY_LAST_DIR;
    ensure_dir(dir);
    copy_file(xray_constants.XRAY_PORTS_FILE, dir + "/ports.json");
    copy_file(xray_constants.XRAY_CASCADE_FILE, dir + "/cascade.json");
    copy_file(xray_constants.XRAY_NODES_FILE, dir + "/nodes.json");
}

function restore_runtime_sidecars() {
    let dir = xray_constants.XRAY_LAST_DIR;
    ensure_dir("/var/run/forkop");
    copy_file(dir + "/ports.json", xray_constants.XRAY_PORTS_FILE);
    copy_file(dir + "/cascade.json", xray_constants.XRAY_CASCADE_FILE);
    copy_file(dir + "/nodes.json", xray_constants.XRAY_NODES_FILE);
}

function persist_lists_locally() {
    let settings = object_or_empty(uci_core.get_all("forkop", "settings"));
    let value = settings.persist_lists_locally;
    if (value == null)
        return true;
    return value === true || value == 1 || value == "1" || value == "true" || value == "yes" || value == "on";
}

function can_reuse_generated_config() {
    if (getenv("FORKOP_XRAY_FORCE_GENERATE") == "1")
        return false;
    if (!persist_lists_locally())
        return false;
    if (!file_exists(xray_constants.XRAY_CONFIG))
        return false;
    let stamp = read_config_stamp();
    if (stamp.fingerprint == "")
        return false;
    return stamp.fingerprint == config_input_fingerprint();
}

function write_json(value) {
    print(sprintf("%J", value), "\n");
}

function log_message(message, level) {
    level = as_string(level || "info");
    message = as_string(message);
    command_success_from_args([ "logger", "-t", "forkop", "[" + level + "] " + message ]);
    if (level == "fatal" || level == "error")
        warn(message, "\n");
}

function parse_xray_version(text) {
    let newline = index(as_string(text), "\n");
    let line = trim(newline >= 0 ? substr(text, 0, newline) : text);
    let fields = split(line, /[ \t]+/);
    if (length(fields) >= 2 && lc(fields[0]) == "xray")
        return as_string(fields[1]);
    return length(fields) > 0 ? as_string(fields[length(fields) - 1]) : "";
}

function strip_leading_v(value) {
    value = as_string(value);
    return substr(value, 0, 1) == "v" || substr(value, 0, 1) == "V" ? substr(value, 1) : value;
}

function xray_installed() {
    return file_executable(xray_constants.XRAY_BIN);
}

function xray_version_output() {
    if (!xray_installed())
        return "";
    return command_output_from_args([ xray_constants.XRAY_BIN, "version" ]);
}

function xray_version() {
    let stored = trim(read_file(xray_constants.XRAY_VERSION_STATE_FILE));
    if (stored != "")
        return stored;
    return parse_xray_version(xray_version_output());
}

function write_version_state(version) {
    version = trim(version);
    if (version == "")
        return false;
    let parent = "/etc/forkop";
    if (fs.stat(parent) == null)
        system("mkdir -p " + shell_quote(parent) + " >/dev/null 2>&1");
    return write_file(xray_constants.XRAY_VERSION_STATE_FILE, version + "\n");
}

function read_json_object(path) {
    let data = read_file(path);
    if (data == "")
        return {};
    try {
        let value = json(data);
        return type(value) == "object" ? value : {};
    }
    catch (e) {
        return {};
    }
}

function read_ports() {
    return read_json_object(xray_constants.XRAY_PORTS_FILE);
}

function read_nodes() {
    return read_json_object(xray_constants.XRAY_NODES_FILE);
}

function write_empty_ports() {
    let path = xray_constants.XRAY_PORTS_FILE;
    let slash = rindex(path, "/");
    let parent = slash > 0 ? substr(path, 0, slash) : "";
    if (parent != "" && parent != "." && !ensure_dir(parent))
        return false;
    write_file(xray_constants.XRAY_CASCADE_FILE, "{}\n");
    write_file(xray_constants.XRAY_NODES_FILE, "{}\n");
    return write_file(path, "{}\n");
}

function xray_section_count() {
    return length(keys(read_ports()));
}

function uci_xray_section_count() {
    if (!uci_core.available())
        return 0;
    let count = 0;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        if (!connections.is_connections_action(as_string(section.action || "")))
            continue;
        if (connections.proxy_core(section) == "xray")
            count++;
    }
    return count;
}

function uci_home_access_enabled() {
    if (!uci_core.available())
        return false;
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let enabled = section.enabled == null ? "1" : as_string(section.enabled);
        if (enabled == "0")
            continue;
        if (as_string(section.action || "") == "home_access")
            return true;
    }
    return false;
}

function xray_needed() {
    return engine.is_xray_primary() || xray_section_count() > 0 || uci_xray_section_count() > 0 || uci_home_access_enabled();
}

function as_port(value) {
    if (type(value) == "int" || type(value) == "double") {
        let port = int(value);
        return port > 0 ? port : 0;
    }
    let text = trim(as_string(value));
    if (match(text, /^[0-9]+$/) == null)
        return 0;
    let port = int(text);
    return port > 0 ? port : 0;
}

function collect_listen_ports() {
    let seen = {};
    let result = [];

    function remember(port) {
        port = as_port(port);
        if (port <= 0)
            return;
        let key = as_string(port);
        if (seen[key])
            return;
        seen[key] = true;
        push(result, port);
    }

    if (engine.is_xray_primary()) {
        remember(xray_constants.XRAY_TPROXY_PORT);
        remember(xray_constants.XRAY_TPROXY_FAKEIP_PORT);
        remember(xray_constants.XRAY_DNS_PORT);
        remember(xray_constants.XRAY_DNS_REDIR_PORT);
        if (uci_core.available()) {
            let settings = object_or_empty(uci_core.get_all("forkop", "settings"));
            if (as_string(settings.route_router_traffic || "") == "1" &&
                trim(as_string(settings.route_router_traffic_section || "")) != "")
                remember(xray_constants.XRAY_REDIRECT_PORT);
        }
    }

    let ports = read_ports();
    for (let name in keys(ports))
        remember(ports[name]);

    let nodes = read_nodes();
    for (let name in keys(nodes)) {
        for (let node in array_or_empty(nodes[name]))
            remember(object_or_empty(node).port);
    }

    return result;
}

function listen_table() {
    let data = command_output_from_args([ "netstat", "-ln" ]);
    if (trim(data) == "")
        data = command_output("ss -lntu 2>/dev/null");
    return as_string(data);
}

function port_is_listening(table, port) {
    port = as_string(port);
    if (port == "" || table == "")
        return false;
    return index(table, ":" + port + " ") >= 0 ||
        index(table, ":" + port + "\n") >= 0 ||
        index(table, ":" + port) >= 0;
}

function configured_ports_listening() {
    let ports = collect_listen_ports();
    if (length(ports) == 0)
        return false;
    let table = listen_table();
    if (trim(table) == "")
        return false;
    for (let port in ports) {
        if (!port_is_listening(table, port))
            return false;
    }
    return true;
}

function plane_listen_ready() {
    if (!engine.is_xray_primary())
        return configured_ports_listening();
    let table = listen_table();
    if (trim(table) == "")
        return false;
    let dns = as_string(xray_constants.XRAY_DNS_LISTEN) + ":" + as_string(xray_constants.XRAY_DNS_PORT);
    return index(table, dns) >= 0 && port_is_listening(table, xray_constants.XRAY_TPROXY_PORT);
}

function service_exists() {
    return file_exists(xray_constants.XRAY_SERVICE_INIT);
}

function service_enabled() {
    return service_exists() && command_success_from_args([ xray_constants.XRAY_SERVICE_INIT, "enabled" ]);
}

function procd_instance_running() {
    if (service_exists() && command_success_from_args([ xray_constants.XRAY_SERVICE_INIT, "running" ]))
        return true;
    let ubus = command_output("ubus call service list '{\"name\":\"xray\"}' 2>/dev/null");
    if (match(ubus, /"running"\s*:\s*true/) != null)
        return true;
    if (match(ubus, /"pid"\s*:\s*[1-9]/) != null)
        return true;
    return false;
}

function process_detected() {
    if (!xray_installed())
        return false;

    if (command_success_from_args([ "pidof", "xray" ]) ||
        command_success_from_args([ "pidof", "Xray" ]))
        return true;

    if (command_success_from_args([ "pgrep", "-x", "xray" ]) ||
        command_success_from_args([ "pgrep", "-x", "Xray" ]) ||
        command_success_from_args([ "pgrep", "-f", "^/usr/bin/xray[[:space:]]" ]))
        return true;

    let exes = command_output("ls -l /proc/[0-9]*/exe 2>/dev/null");
    if (index(exes, xray_constants.XRAY_BIN) >= 0)
        return true;

    return procd_instance_running();
}

function process_running() {
    if (!xray_installed())
        return false;
    return process_detected() || configured_ports_listening();
}

function urltest_pid_running(pid) {
    pid = trim(as_string(pid));
    return match(pid, /^[0-9]+$/) != null && command_success_from_args([ "kill", "-0", pid ]);
}

function stop_urltest_worker() {
    let pid = trim(read_file(xray_constants.XRAY_URLTEST_PID_FILE));
    let newline = index(pid, "\n");
    if (newline >= 0)
        pid = trim(substr(pid, 0, newline));
    if (urltest_pid_running(pid))
        command_success_from_args([ "kill", pid ]);
    remove_file(xray_constants.XRAY_URLTEST_PID_FILE);
}

function start_urltest_worker() {
    stop_urltest_worker();
    if (!engine.is_xray_primary())
        return 0;
    let parent = "/var/run/forkop";
    if (!ensure_dir(parent))
        return 1;
    let lib_dir = getenv("FORKOP_LIB") || "/usr/lib/forkop";
    let command = command_from_args([
        "ucode", "-L", lib_dir, lib_dir + "/xray/runtime.uc", "urltest-worker"
    ]) + " >/dev/null 2>&1 1000>&- & echo $! >" + shell_quote(xray_constants.XRAY_URLTEST_PID_FILE);
    return command_status(command);
}

function ports_listening() {
    if (!xray_installed())
        return false;
    if (!xray_needed())
        return false;
    let listening = configured_ports_listening();
    if (listening)
        return listening;
    // Home access dials out. It does not open a local proxy port.
    if (engine.is_xray_primary() || length(collect_listen_ports()) > 0 || !uci_home_access_enabled())
        return false;
    return process_detected();
}

function check_config(path) {
    path = as_string(path || xray_constants.XRAY_CONFIG);
    if (!xray_installed())
        return { status: 1, reason: "xray is not installed" };
    if (!file_exists(path))
        return { status: 1, reason: "xray config is missing" };
    let output = "/tmp/xray-check." + as_string(clock()[0]);
    let test_cmd = command_from_args([ xray_constants.XRAY_BIN, "run", "-test", "-c", path ]);
    if (file_exists("/usr/bin/timeout"))
        test_cmd = command_from_args([ "/usr/bin/timeout", "20" ]) + " " + test_cmd;
    else if (file_exists("/bin/timeout"))
        test_cmd = command_from_args([ "/bin/timeout", "20" ]) + " " + test_cmd;
    test_cmd = "XRAY_LOCATION_ASSET=" + shell_quote(xray_constants.XRAY_LOCATION_ASSET) + " " + test_cmd;
    let status = command_status(test_cmd + " >" + shell_quote(output) + " 2>&1");
    let reason = trim(read_file(output));
    remove_file(output);
    if (status != 0 && reason == "")
        reason = "exit status " + status;
    return { status, reason };
}

function ensure_asset_env() {
    if (!file_exists(xray_constants.XRAY_SERVICE_INIT))
        return false;
    let text = read_file(xray_constants.XRAY_SERVICE_INIT);
    if (index(text, "XRAY_LOCATION_ASSET") >= 0)
        return true;
    let needle = "    procd_set_param command";
    if (index(text, needle) < 0)
        needle = "procd_set_param command";
    if (index(text, needle) < 0)
        return false;
    text = replace(text, needle,
        "    procd_set_param env XRAY_LOCATION_ASSET=\"" + xray_constants.XRAY_LOCATION_ASSET + "\"\n" + needle);
    return write_file(xray_constants.XRAY_SERVICE_INIT, text) != null;
}

function init_config() {
    if (uci_xray_section_count() == 0 && !engine.is_xray_primary() && !uci_home_access_enabled()) {
        write_empty_ports();
        return;
    }

    if (engine.is_xray_primary()) {
        log_message("Xray plane: staging community lists from cache", "debug");
        ensure_asset_env();
        try {
            let xray_geodata = require("xray.geodata");
            xray_geodata.stage_geosite_dat();
            xray_geodata.ensure_from_uci();
        }
        catch (e) {
            log_message("Xray list conversion failed; continuing without converted lists: " + e, "warn");
        }
    }

    let LIB_DIR = getenv("FORKOP_LIB") || "/usr/lib/forkop";
    let generator = LIB_DIR + "/xray/generator.uc";
    if (!file_exists(generator)) {
        log_message("Xray generator is missing. Aborted.", "fatal");
        exit(1);
    }

    let fingerprint = engine.is_xray_primary() ? config_input_fingerprint() : "";
    if (engine.is_xray_primary() && can_reuse_generated_config()) {
        restore_runtime_sidecars();
        log_message("Xray plane: reusing existing configuration", "info");
    }
    else {
        log_message("Xray plane: generating configuration", "debug");
        let log_path = "/tmp/forkop-xray-generate." + as_string(clock()[0]);
        let status = command_status(
            command_from_args([
                "ucode", "-L", LIB_DIR, generator,
                "generate-config",
                xray_constants.XRAY_CONFIG,
                xray_constants.XRAY_PORTS_FILE
            ]) + " >" + shell_quote(log_path) + " 2>&1"
        );
        let output = trim(read_file(log_path));
        remove_file(log_path);
        if (status != 0) {
            log_message(
                "Failed to generate xray configuration" + (output != "" ? ": " + output : "") + ". Aborted.",
                "fatal"
            );
            exit(1);
        }
        persist_runtime_sidecars();
    }

    if (!xray_needed())
        return;

    if (!xray_installed()) {
        log_message("Xray is the routing plane or sections are enabled, but /usr/bin/xray is not installed. Install Xray from Components. Aborted.", "fatal");
        exit(1);
    }

    let stamp = read_config_stamp();
    let md5 = file_md5(xray_constants.XRAY_CONFIG);
    if (persist_lists_locally() && stamp.validated && stamp.config_md5 == md5) {
        log_message("Xray plane: skipping validation, config unchanged", "info");
        if (fingerprint != "" && stamp.fingerprint != fingerprint) {
            stamp.fingerprint = fingerprint;
            write_config_stamp(stamp);
        }
        return;
    }

    log_message("Xray plane: validating configuration", "debug");
    let check = check_config(xray_constants.XRAY_CONFIG);
    if (check.status != 0) {
        log_message("Generated xray configuration is invalid: " + check.reason + ". Aborted.", "fatal");
        exit(1);
    }
    write_config_stamp({
        fingerprint: fingerprint,
        config_md5: md5,
        validated: true
    });
}

function override_balancer_tag(balancer_tag, target, remove) {
    let args = [
        xray_constants.XRAY_BIN, "api", "bo",
        "-s", "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT),
        "-b", as_string(balancer_tag)
    ];
    if (remove)
        push(args, "-r");
    else
        push(args, as_string(target));
    return command_success_from_args(args);
}

function node_tags_of(section_name) {
    let result = [];
    for (let node in array_or_empty(read_nodes()[section_name])) {
        let tag = as_string(object_or_empty(node).tag || "");
        if (tag != "")
            push(result, tag);
    }
    return result;
}

function retarget_section_rules(config, section_name, tag) {
    section_name = as_string(section_name);
    let inbound = "socks-in-" + section_name;
    let balancer = "balancer-" + section_name;
    let probe_prefix = inbound + "-";
    let nodes = node_tags_of(section_name);
    for (let rule in array_or_empty(object_or_empty(config.routing).rules)) {
        rule = object_or_empty(rule);
        let probe_rule = false;
        for (let item in array_or_empty(rule.inboundTag)) {
            if (index(as_string(item), probe_prefix) == 0)
                probe_rule = true;
        }
        if (probe_rule)
            continue;
        let current = as_string(rule.outboundTag || "");
        let current_balancer = as_string(rule.balancerTag || "");
        let match = current_balancer == balancer;
        if (!match) {
            for (let item in array_or_empty(rule.inboundTag))
                if (as_string(item) == inbound)
                    match = true;
        }
        if (!match) {
            for (let node_tag in nodes)
                if (current == node_tag)
                    match = true;
        }
        if (!match)
            continue;
        delete rule.balancerTag;
        rule.outboundTag = tag;
    }
    return config;
}

function lower_text(value) {
    let text = as_string(value);
    let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    let lower = "abcdefghijklmnopqrstuvwxyz";
    let result = "";
    let i = 0;
    while (i < length(text)) {
        let ch = substr(text, i, 1);
        let pos = index(upper, ch);
        result += pos >= 0 ? substr(lower, pos, 1) : ch;
        i++;
    }
    return result;
}

function restartable_xray_protocol(protocol) {
    protocol = lower_text(trim(as_string(protocol)));
    return protocol == "vless" || protocol == "vmess" || protocol == "trojan" ||
        protocol == "shadowsocks" || protocol == "wireguard" || protocol == "socks" ||
        protocol == "hysteria" || protocol == "hysteria2";
}

function outbound_by_tag(config, tag) {
    for (let outbound in array_or_empty(object_or_empty(config).outbounds)) {
        outbound = object_or_empty(outbound);
        if (as_string(outbound.tag || "") == tag)
            return outbound;
    }
    return null;
}

function xray_api_status(args, output_path) {
    return command_status(command_from_args(args) + " >" + shell_quote(output_path) + " 2>&1");
}

function stopped_outbounds_path() {
    return "/var/run/forkop/xray-stopped.json";
}

function read_stopped_tags() {
    let data = read_json_object(stopped_outbounds_path());
    let tags = [];
    let seen = {};
    for (let tag in array_or_empty(data.tags)) {
        tag = trim(as_string(tag));
        if (tag == "" || seen[tag])
            continue;
        seen[tag] = true;
        push(tags, tag);
    }
    return tags;
}

function tag_is_stopped(tag) {
    for (let item in read_stopped_tags())
        if (item == tag)
            return true;
    return false;
}

function write_stopped_tags(tags) {
    let path = stopped_outbounds_path();
    let slash = rindex(path, "/");
    let parent = slash > 0 ? substr(path, 0, slash) : "";
    if (parent != "" && !ensure_dir(parent))
        return false;
    return write_file(path, sprintf("%J\n", { tags: tags })) != null;
}

function remember_stopped_tag(tag, stopped) {
    let tags = [];
    for (let item in read_stopped_tags())
        if (item != tag)
            push(tags, item);
    if (stopped)
        push(tags, tag);
    return write_stopped_tags(tags);
}

function clear_stopped_outbounds() {
    remove_file(stopped_outbounds_path());
}

function stopped_outbounds_json() {
    write_json({ success: true, tags: read_stopped_tags() });
    return 0;
}

function enable_outbound_tag(tag, outbound) {
    let path = "/tmp/forkop-xray-outbound.json";
    let add_log = "/tmp/forkop-xray-ado.out";
    let server = "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT);
    // Current Xray reads ado files as a config document and takes the
    // outbounds array. A bare outbound object is reported as empty.
    let documents = [
        { outbounds: [ outbound ] },
        outbound
    ];
    let reason = "";
    let added = 1;
    for (let document in documents) {
        if (write_file(path, sprintf("%J\n", document)) == null) {
            remove_file(path);
            return { ok: false, error: "failed to write outbound" };
        }
        added = xray_api_status([
            xray_constants.XRAY_BIN, "api", "ado", "-s", server, "-t", "10", path
        ], add_log);
        reason = trim(read_file(add_log));
        let folded = lower_text(reason);
        if (added == 0 || index(folded, "already") >= 0 || index(folded, "exist") >= 0)
            break;
    }
    remove_file(path);
    if (added != 0 && index(lower_text(reason), "already") < 0 && index(lower_text(reason), "exist") < 0)
        return { ok: false, error: reason != "" ? reason : "failed to add outbound" };
    return { ok: true, error: "" };
}

function disable_outbound_tag(tag) {
    let remove_log = "/tmp/forkop-xray-rmo.out";
    let server = "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT);
    let removed = xray_api_status([
        xray_constants.XRAY_BIN, "api", "rmo", "-s", server, tag
    ], remove_log);
    if (removed != 0) {
        let reason = trim(read_file(remove_log));
        return { ok: false, error: reason != "" ? reason : "failed to remove outbound" };
    }
    return { ok: true, error: "" };
}

function restart_outbound_json(tag) {
    tag = trim(as_string(tag));
    if (tag == "" || length(tag) > 180 || index(tag, "\n") >= 0 || index(tag, "\r") >= 0 || index(tag, "\0") >= 0) {
        write_json({ success: false, error: "invalid outbound tag" });
        return 1;
    }
    if (!process_running()) {
        write_json({ success: false, error: "xray is not running" });
        return 1;
    }

    let config = read_json_object(xray_constants.XRAY_CONFIG);
    let outbound = outbound_by_tag(config, tag);
    if (outbound == null) {
        write_json({ success: false, error: "outbound was not found" });
        return 1;
    }
    if (!restartable_xray_protocol(outbound.protocol) && lower_text(as_string(outbound.protocol || "")) != "loopback") {
        write_json({ success: false, error: "this outbound cannot be restarted" });
        return 1;
    }

    let turning_on = tag_is_stopped(tag);
    if (turning_on) {
        let added = enable_outbound_tag(tag, outbound);
        if (!added.ok) {
            log_message("Failed to enable Xray outbound '" + tag + "'" + (added.error != "" ? ": " + added.error : ""), "error");
            write_json({ success: false, error: added.error, enabled: false, tag: tag });
            return 1;
        }
        remember_stopped_tag(tag, false);
        log_message("Enabled Xray outbound '" + tag + "'", "info");
        write_json({ success: true, tag: tag, enabled: true });
        return 0;
    }

    let removed = disable_outbound_tag(tag);
    if (!removed.ok) {
        write_json({ success: false, error: removed.error, enabled: true, tag: tag });
        return 1;
    }
    remember_stopped_tag(tag, true);
    log_message("Disabled Xray outbound '" + tag + "'", "info");
    write_json({ success: true, tag: tag, enabled: false });
    return 0;
}

function safe_dashboard_section_name(name) {
    name = trim(as_string(name));
    return name != "" && length(name) <= 64 && match(name, /^[A-Za-z0-9_]+$/) != null;
}

function set_section_outbounds_json(section_name, mode) {
    section_name = trim(as_string(section_name));
    mode = lower_text(trim(as_string(mode)));
    if (!safe_dashboard_section_name(section_name) || (mode != "on" && mode != "off")) {
        write_json({ success: false, error: "invalid section" });
        return 1;
    }
    if (!process_running()) {
        write_json({ success: false, error: "xray is not running" });
        return 1;
    }

    let nodes = array_or_empty(object_or_empty(read_nodes())[section_name]);
    let config = read_json_object(xray_constants.XRAY_CONFIG);
    let stopped = {};
    for (let tag in read_stopped_tags())
        stopped[tag] = true;
    let changed = [];
    let failed = [];
    let enable = mode == "on";
    for (let node in nodes) {
        node = object_or_empty(node);
        let tag = trim(as_string(node.tag || ""));
        if (tag == "" || tag == xray_constants.XRAY_URLTEST_TAG)
            continue;
        if (!restartable_xray_protocol(node.protocol))
            continue;
        if (enable) {
            if (!stopped[tag])
                continue;
            let outbound = outbound_by_tag(config, tag);
            if (outbound == null || !restartable_xray_protocol(outbound.protocol))
                continue;
            let added = enable_outbound_tag(tag, outbound);
            if (!added.ok) {
                push(failed, tag);
                log_message("Failed to enable Xray outbound '" + tag + "'" + (added.error != "" ? ": " + added.error : ""), "error");
                continue;
            }
            delete stopped[tag];
            push(changed, tag);
            continue;
        }
        if (stopped[tag])
            continue;
        let outbound = outbound_by_tag(config, tag);
        if (outbound == null || !restartable_xray_protocol(outbound.protocol))
            continue;
        let removed = disable_outbound_tag(tag);
        if (!removed.ok) {
            push(failed, tag);
            log_message("Failed to disable Xray outbound '" + tag + "'" + (removed.error != "" ? ": " + removed.error : ""), "error");
            continue;
        }
        stopped[tag] = true;
        push(changed, tag);
    }
    let tags = [];
    for (let tag, present in stopped)
        if (present)
            push(tags, tag);
    write_stopped_tags(tags);
    if (length(changed) > 0)
        log_message((enable ? "Enabled" : "Disabled") + " " + length(changed) + " Xray outbound(s) in section '" + section_name + "'", "info");
    write_json({
        success: length(failed) == 0,
        section: section_name,
        enabled: enable,
        tags: changed,
        failed: failed,
        stopped: tags,
        error: length(failed) > 0 ? "some outbounds were not changed" : ""
    });
    return length(failed) == 0 ? 0 : 1;
}

function replace_routing_live(config) {
    if (type(object_or_empty(config).routing) != "object")
        return false;
    let path = "/tmp/forkop-xray-routing.json";
    if (write_file(path, sprintf("%J\n", { routing: config.routing })) == null)
        return false;
    let server = "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT);
    // Default adrules timeout is 3s. A full routing object with community
    // lists does not apply in that window, so the call always failed.
    let ok = command_success_from_args([
        xray_constants.XRAY_BIN, "api", "adrules",
        "-s", server,
        "-t", "60",
        path
    ]);
    if (!ok)
        ok = command_success_from_args([
            xray_constants.XRAY_BIN, "api", "adrules",
            "-s", server,
            path
        ]);
    remove_file(path);
    return ok;
}

function section_main_inbound_rule(config, section_name) {
    let inbound = "socks-in-" + as_string(section_name);
    let probe_prefix = inbound + "-";
    for (let rule in array_or_empty(object_or_empty(config.routing).rules)) {
        rule = object_or_empty(rule);
        let probe_rule = false;
        let matches_inbound = false;
        for (let item in array_or_empty(rule.inboundTag)) {
            item = as_string(item);
            if (index(item, probe_prefix) == 0)
                probe_rule = true;
            if (item == inbound)
                matches_inbound = true;
        }
        if (probe_rule || !matches_inbound)
            continue;
        return rule;
    }
    return null;
}

function section_rule_already_pinned(config, section_name, tag) {
    let rule = section_main_inbound_rule(config, section_name);
    if (type(rule) != "object")
        return false;
    return as_string(rule.outboundTag || "") == as_string(tag) && as_string(rule.balancerTag || "") == "";
}

function pin_targets_live_node(section_name, tag) {
    tag = as_string(tag);
    if (tag == "")
        return false;
    for (let node_tag in node_tags_of(section_name))
        if (as_string(node_tag) == tag)
            return true;
    return false;
}

function override_balancer_ready(balancer_tag, target) {
    let tries = 0;
    while (tries < 5) {
        if (override_balancer_tag(balancer_tag, target, false))
            return true;
        if (!process_running())
            return false;
        command_status("sleep 1");
        tries++;
    }
    return false;
}

function apply_saved_balancer_overrides() {
    let selected = read_json_object(xray_constants.XRAY_SELECTED_FILE);
    let config = read_json_object(xray_constants.XRAY_CONFIG);
    let dirty = false;
    let seen = {};
    for (let balancer in array_or_empty(object_or_empty(config.routing).balancers)) {
        balancer = object_or_empty(balancer);
        let btag = as_string(balancer.tag || "");
        if (index(btag, "balancer-") != 0)
            continue;
        let section_name = substr(btag, length("balancer-"));
        seen[section_name] = true;
        let pin = as_string(selected[section_name] || "");
        if (pin == "" || pin == xray_constants.XRAY_URLTEST_TAG)
            continue;
        if (!pin_targets_live_node(section_name, pin))
            continue;
        if (section_rule_already_pinned(config, section_name, pin))
            continue;
        if (override_balancer_ready(btag, pin))
            continue;
        log_message("Xray balancer override failed for " + section_name + "; updating rules", "warn");
        retarget_section_rules(config, section_name, pin);
        dirty = true;
    }
    for (let section_name in selected) {
        if (seen[section_name])
            continue;
        let pin = as_string(selected[section_name] || "");
        if (pin == "" || pin == xray_constants.XRAY_URLTEST_TAG)
            continue;
        if (!pin_targets_live_node(section_name, pin))
            continue;
        if (section_rule_already_pinned(config, section_name, pin))
            continue;
        if (section_main_inbound_rule(config, section_name) == null)
            continue;
        retarget_section_rules(config, section_name, pin);
        dirty = true;
    }
    if (!dirty)
        return;
    if (write_file(xray_constants.XRAY_CONFIG, sprintf("%J\n", config)) == null)
        log_message("failed to store the pinned Xray outbound", "warn");
    if (process_running() && !replace_routing_live(config))
        log_message("Xray routing API switch failed while restoring the selected servers", "warn");
}

function file_size(path) {
    let st = fs.stat(path);
    if (st == null)
        return 0;
    let size = int(st.size || 0);
    return size > 0 ? size : 0;
}

function read_last_state() {
    let raw = read_json_object(xray_constants.XRAY_LAST_OUTBOUND_FILE);
    if (type(raw.servers) == "object")
        return { since: int(raw.since || 0), servers: raw.servers };
    let servers = {};
    for (let key in raw) {
        let tag = as_string(raw[key] || "");
        if (tag != "")
            servers[as_string(key)] = tag;
    }
    return { since: 0, servers: servers };
}

function write_last_state(state) {
    state = object_or_empty(state);
    let path = xray_constants.XRAY_LAST_OUTBOUND_FILE;
    let slash = rindex(path, "/");
    let parent = slash > 0 ? substr(path, 0, slash) : "";
    if (parent != "" && parent != "." && !ensure_dir(parent))
        return false;
    return write_file(path, sprintf("%J\n", {
        since: int(state.since || 0),
        servers: object_or_empty(state.servers)
    })) != null;
}

function read_last_outbounds() {
    return object_or_empty(read_last_state().servers);
}

function clear_last_outbounds() {
    return write_last_state({
        since: file_size(xray_constants.XRAY_ACCESS_LOG),
        servers: {}
    });
}

function start_runtime() {
    if (!xray_needed())
        return 0;
    if (!xray_installed()) {
        log_message("Xray is required by enabled sections but is not installed", "fatal");
        return 1;
    }
    if (!service_exists()) {
        log_message("Xray service script is missing; install Xray from Components", "fatal");
        return 1;
    }
    let primary = engine.is_xray_primary();
    let running = process_detected();
    let holds_plane = port_is_listening(listen_table(), xray_constants.XRAY_TPROXY_PORT);
    if (running && ((primary && !plane_listen_ready()) || (!primary && holds_plane))) {
        log_message("Restarting Xray after the routing engine change", "info");
        let stop_cmd = command_from_args([ xray_constants.XRAY_SERVICE_INIT, "stop" ]);
        command_status(
            stop_cmd + " >/dev/null 2>&1 & child=$!; " +
            "(sleep 15; kill -KILL $child >/dev/null 2>&1) & watchdog=$!; " +
            "wait $child >/dev/null 2>&1; kill -KILL $watchdog >/dev/null 2>&1"
        );
        command_success("killall xray >/dev/null 2>&1");
        command_success("killall -9 xray >/dev/null 2>&1");
        running = false;
    }
    if (running && (primary ? plane_listen_ready() : configured_ports_listening())) {
        apply_saved_balancer_overrides();
        start_urltest_worker();
        return 0;
    }
    ensure_asset_env();
    let log_path = "/tmp/forkop-xray-start." + as_string(clock()[0]);
    let status = command_status(
        command_from_args([ xray_constants.XRAY_SERVICE_INIT, "start" ]) +
        " >" + shell_quote(log_path) + " 2>&1"
    );
    let output = trim(read_file(log_path));
    remove_file(log_path);
    if (status != 0) {
        let detail = trim(output);
        if (length(detail) > 400)
            detail = substr(detail, 0, 400);
        log_message(
            "Failed to start xray" + (detail != "" ? ": " + detail : "") + ". Aborted.",
            "fatal"
        );
        return 1;
    }
    try {
        clear_last_outbounds();
    }
    catch (e) {
        log_message("Could not mark the Xray access log: " + e, "warn");
    }

    let limit = engine.is_xray_primary() ? int(getenv("FORKOP_XRAY_START_VERIFY_TIMEOUT") || "60") : 8;
    let tries = 0;
    if (engine.is_xray_primary())
        log_message(
            "Starting Xray; waiting up to " + as_string(limit) +
            "s for DNS " + as_string(xray_constants.XRAY_DNS_LISTEN) +
            ":" + as_string(xray_constants.XRAY_DNS_PORT) +
            " and TPROXY :" + as_string(xray_constants.XRAY_TPROXY_PORT),
            "info"
        );
    while (tries < limit) {
        if (engine.is_xray_primary()) {
            if (process_detected() && plane_listen_ready()) {
                clear_stopped_outbounds();
                apply_saved_balancer_overrides();
                start_urltest_worker();
                return 0;
            }
        }
        else if (process_detected() || configured_ports_listening()) {
            clear_stopped_outbounds();
            apply_saved_balancer_overrides();
            start_urltest_worker();
            return 0;
        }
        command_status("sleep 1");
        tries++;
    }

    if (engine.is_xray_primary() && process_detected()) {
        log_message(
            "Xray started but DNS " + as_string(xray_constants.XRAY_DNS_LISTEN) +
            ":" + as_string(xray_constants.XRAY_DNS_PORT) +
            " / TPROXY :" + as_string(xray_constants.XRAY_TPROXY_PORT) +
            " are not listening. Check /etc/xray/config.json and logread -e xray.",
            "fatal"
        );
        return 1;
    }

    log_message(
        "Xray start returned success but the process is not running. Check /etc/xray/config.json and logread -e xray.",
        "fatal"
    );
    return 1;
}

function stop_runtime() {
    stop_urltest_worker();
    if (service_exists()) {
        let stop_cmd = command_from_args([ xray_constants.XRAY_SERVICE_INIT, "stop" ]);
        // procd can wait forever for Xray TPROXY sockets to drain.
        command_status(
            stop_cmd + " >/dev/null 2>&1 & child=$!; " +
            "(sleep 15; kill -KILL $child >/dev/null 2>&1) & watchdog=$!; " +
            "wait $child >/dev/null 2>&1; kill -KILL $watchdog >/dev/null 2>&1"
        );
    }
    command_success("killall xray >/dev/null 2>&1");
    command_success("killall -9 xray >/dev/null 2>&1");
    return 0;
}

function reload_runtime(force) {
    if (!xray_needed()) {
        stop_runtime();
        return 0;
    }
    if (force === true || force == "1" || force == "true") {
        log_message("Restarting Xray so it uses the current network", "info");
        stop_runtime();
        return start_runtime();
    }
    let primary = engine.is_xray_primary();
    let running = process_detected();
    let holds_plane = port_is_listening(listen_table(), xray_constants.XRAY_TPROXY_PORT);
    if (running && ((primary && !plane_listen_ready()) || (!primary && holds_plane))) {
        log_message("Restarting Xray after the routing engine change", "info");
        stop_runtime();
        return start_runtime();
    }
    if (process_running()) {
        if (command_success_from_args([ xray_constants.XRAY_SERVICE_INIT, "reload" ])) {
            clear_stopped_outbounds();
            apply_saved_balancer_overrides();
            return 0;
        }
        command_success_from_args([ xray_constants.XRAY_SERVICE_INIT, "restart" ]);
        clear_last_outbounds();
        clear_stopped_outbounds();
        apply_saved_balancer_overrides();
        return 0;
    }
    return start_runtime();
}

function status_json() {
    let installed = xray_installed() ? 1 : 0;
    let version = installed ? (xray_version() || "unknown") : "not installed";
    write_json({
        installed,
        version,
        configured: xray_needed() ? 1 : 0,
        section_count: xray_section_count(),
        service_exist: service_exists() ? 1 : 0,
        autostart_disabled: service_enabled() ? 0 : 1,
        process_running: process_running() ? 1 : 0,
        ports_listening: ports_listening() ? 1 : 0,
        config_path: xray_constants.XRAY_CONFIG,
        ready: installed && (!xray_needed() || (process_running() && ports_listening())) ? 1 : 0,
        status_message: installed ? version : "not installed"
    });
    return 0;
}

function check_json() {
    let installed = xray_installed() ? 1 : 0;
    let version = installed ? strip_leading_v(xray_version()) : "";
    let version_ok = 0;
    if (installed && version != "") {
        let LIB_DIR = getenv("FORKOP_LIB") || "/usr/lib/forkop";
        version_ok = command_success(command_from_args([
            "ucode", "-L", LIB_DIR, LIB_DIR + "/core/helpers.uc",
            "version-at-least", version, xray_constants.XRAY_REQUIRED_VERSION
        ])) ? 1 : 0;
    }
    write_json({
        xray_installed: installed,
        xray_version_ok: version_ok,
        xray_service_exist: service_exists() ? 1 : 0,
        xray_autostart_disabled: service_enabled() ? 0 : 1,
        xray_process_running: process_running() ? 1 : 0,
        xray_ports_listening: ports_listening() ? 1 : 0,
        xray_sections_configured: xray_needed() ? 1 : 0
    });
    return 0;
}

function show_config() {
    print(read_file(xray_constants.XRAY_CONFIG));
    return 0;
}

function parse_json_object(text) {
    text = trim(as_string(text));
    if (text == "")
        return null;
    let start = index(text, "{");
    if (start < 0)
        return null;
    try {
        let value = json(substr(text, start));
        return type(value) == "object" ? value : null;
    }
    catch (e) {
        return null;
    }
}

function stat_value(stat) {
    if (type(stat) != "object")
        return 0;
    let value = stat.value;
    if (value == null)
        value = stat.Value;
    if (type(value) == "object")
        value = value.value || value.Value || 0;
    return int(value || 0);
}

function stats_entries(parsed) {
    if (parsed == null)
        return [];
    if (type(parsed.stat) == "array")
        return parsed.stat;
    if (type(parsed.Stat) == "array")
        return parsed.Stat;
    if (type(parsed.stats) == "array")
        return parsed.stats;
    if (type(parsed.stat) == "object")
        return [ parsed.stat ];
    return [];
}

function xray_api_server() {
    return "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT);
}

function xray_api_output(subcommand) {
    return command_output(command_from_args([
        xray_constants.XRAY_BIN, "api", as_string(subcommand),
        "-s", xray_api_server()
    ]) + " 2>/dev/null");
}

function xray_inbound_stats() {
    let parsed = parse_json_object(xray_api_output("statsquery"));
    let uplink = 0;
    let downlink = 0;
    for (let stat in stats_entries(parsed)) {
        let name = as_string(object_or_empty(stat).name || object_or_empty(stat).Name || "");
        if (index(name, ">>>traffic>>>") < 0)
            continue;
        if (index(name, "inbound>>>api>>>") >= 0 || index(name, "outbound>>>api>>>") >= 0)
            continue;
        if (index(name, "inbound>>>") != 0)
            continue;
        if (index(name, ">>>uplink") >= 0)
            uplink += stat_value(stat);
        else if (index(name, ">>>downlink") >= 0)
            downlink += stat_value(stat);
    }
    return { uplink, downlink };
}

function nft_table_name() {
    let value = trim(getenv("NFT_TABLE_NAME") || "");
    return value != "" ? value : "ForkopTable";
}

function nft_chain_bytes(chain) {
    let parsed = parse_json_object(command_output_from_args([
        "nft", "-j", "list", "chain", "inet", nft_table_name(), as_string(chain)
    ]));
    if (parsed == null || type(parsed.nftables) != "array")
        return 0;
    let bytes = 0;
    for (let item in parsed.nftables) {
        let rule = object_or_empty(object_or_empty(item).rule);
        for (let expr in array_or_empty(rule.expr)) {
            let counter = object_or_empty(expr).counter;
            if (type(counter) == "object")
                bytes += int(counter.bytes || 0);
        }
    }
    return bytes;
}

function xray_sys_alloc() {
    let parsed = parse_json_object(xray_api_output("statssys"));
    if (parsed != null) {
        let alloc = int(parsed.Alloc || parsed.alloc || 0);
        if (alloc > 0)
            return alloc;
    }
    let pids = trim(command_output_from_args([ "pidof", "xray" ]));
    if (pids == "")
        pids = trim(command_output_from_args([ "pidof", "Xray" ]));
    if (pids == "")
        return 0;
    let pid = split(pids, " ")[0];
    let status = read_file("/proc/" + as_string(pid) + "/status");
    for (let line in split(status, "\n")) {
        if (index(line, "VmRSS:") != 0)
            continue;
        let parts = split(replace(line, /[\t ]+/g, " "), " ");
        return int(parts[1] || 0) * 1024;
    }
    return 0;
}

function xray_established_count() {
    let table = command_output("ss -Htn state established 2>/dev/null");
    if (trim(table) == "")
        table = command_output_from_args([ "netstat", "-tn" ]);
    let count = 0;
    let needle = ":" + as_string(xray_constants.XRAY_TPROXY_PORT);
    let fakeip_needle = ":" + as_string(xray_constants.XRAY_TPROXY_FAKEIP_PORT);
    for (let line in split(as_string(table), "\n")) {
        if (index(line, needle) >= 0 || index(line, fakeip_needle) >= 0)
            count++;
    }
    return count;
}

function outbound_traffic_map(parsed) {
    let result = {};
    for (let stat in stats_entries(parsed)) {
        let name = as_string(object_or_empty(stat).name || object_or_empty(stat).Name || "");
        if (index(name, "outbound>>>") != 0 || index(name, ">>>traffic>>>") < 0)
            continue;
        if (index(name, "outbound>>>api>>>") == 0)
            continue;
        let parts = split(name, ">>>");
        if (length(parts) < 4)
            continue;
        let tag = as_string(parts[1]);
        if (tag == "")
            continue;
        if (type(result[tag]) != "object")
            result[tag] = { uplink: 0, downlink: 0 };
        if (index(name, ">>>uplink") >= 0)
            result[tag].uplink += stat_value(stat);
        else if (index(name, ">>>downlink") >= 0)
            result[tag].downlink += stat_value(stat);
    }
    return result;
}

function section_traffic_map(by_tag) {
    let sections = {};
    let nodes = read_nodes();
    for (let section_name in nodes) {
        let uplink = 0;
        let downlink = 0;
        for (let node in array_or_empty(nodes[section_name])) {
            let tag = as_string(object_or_empty(node).tag || "");
            if (tag == "" || tag == xray_constants.XRAY_URLTEST_TAG)
                continue;
            let item = object_or_empty(by_tag[tag]);
            uplink += int(item.uplink || 0);
            downlink += int(item.downlink || 0);
        }
        sections[section_name] = { uplink, downlink };
    }
    if (uci_core.available()) {
        for (let section in uci_core.section_objects("forkop", "section")) {
            section = object_or_empty(section);
            if (as_string(section.enabled || "1") == "0")
                continue;
            if (as_string(section.action || "") != "byedpi" &&
                as_string(section.action || "") != "zapret" &&
                as_string(section.action || "") != "zapret2")
                continue;
            let name = as_string(section[".name"] || "");
            if (name == "")
                continue;
            let item = object_or_empty(by_tag["xray-" + name]);
            sections[name] = {
                uplink: int(item.uplink || 0),
                downlink: int(item.downlink || 0)
            };
        }
    }
    return sections;
}

function stats_json() {
    if (!engine.is_xray_primary() || !process_running()) {
        write_json({
            success: false,
            uplink: 0,
            downlink: 0,
            connections: 0,
            memory: 0
        });
        return 0;
    }
    let parsed_stats = parse_json_object(xray_api_output("statsquery"));
    let by_tag = outbound_traffic_map(parsed_stats);
    let traffic = xray_inbound_stats();
    let uplink = traffic.uplink;
    let downlink = traffic.downlink;
    let sections = section_traffic_map(by_tag);
    for (let spec in engine.fullroute_sidecar_specs()) {
        let name = as_string(spec.name || "");
        let tag = as_string(spec.outbound_tag || "");
        if (name == "" || tag == "")
            continue;
        let item = object_or_empty(by_tag[tag]);
        let bucket = object_or_empty(sections[name]);
        bucket.uplink = int(bucket.uplink || 0) + int(item.uplink || 0);
        bucket.downlink = int(bucket.downlink || 0) + int(item.downlink || 0);
        sections[name] = bucket;
    }
    if (uplink <= 0 && downlink <= 0) {
        let nft_bytes = nft_chain_bytes("proxy");
        if (nft_bytes <= 0)
            nft_bytes = nft_chain_bytes("mangle");
        uplink = nft_bytes;
    }
    write_json({
        success: true,
        uplink,
        downlink,
        sections,
        connections: xray_established_count(),
        memory: xray_sys_alloc()
    });
    return 0;
}

function fakeip_mark_bit() {
    return 67108864;
}

function is_local_or_dns_dest(ip, port) {
    ip = as_string(ip);
    port = as_string(port);
    if (port == as_string(xray_constants.XRAY_TPROXY_PORT) ||
        port == as_string(xray_constants.XRAY_TPROXY_FAKEIP_PORT) ||
        port == as_string(xray_constants.XRAY_HOME_TPROXY_PORT) ||
        port == as_string(xray_constants.XRAY_DNS_REDIR_PORT))
        return false;
    if (ip == "" || ip == "127.0.0.1" || ip == "::1" || ip == "0.0.0.0")
        return true;
    if (index(ip, "127.") == 0)
        return true;
    if (port == "53" && (ip == xray_constants.XRAY_DNS_LISTEN || ip == "127.0.0.42"))
        return true;
    return false;
}

function is_fakeip_dest(ip) {
    ip = as_string(ip);
    return index(ip, "198.18.") == 0 || index(ip, "198.19.") == 0 ||
        index(ip, "fc00:") == 0 || index(ip, "fc0") == 0 ||
        index(ip, "2001:2:") == 0;
}

function line_mark_value(line) {
    let m = match(as_string(line), /mark=([0-9]+)/);
    if (m != null)
        return int(m[1]);
    return 0;
}

function is_loopback_dest(ip) {
    ip = as_string(ip);
    return ip == "127.0.0.1" || ip == "::1" || index(ip, "127.") == 0;
}

function kv_values(line, key) {
    let result = [];
    let prefix = as_string(key) + "=";
    let rest = as_string(line);
    while (true) {
        let pos = index(rest, prefix);
        if (pos < 0)
            break;
        rest = substr(rest, pos + length(prefix));
        let end = index(rest, " ");
        push(result, end < 0 ? rest : substr(rest, 0, end));
        if (end < 0)
            break;
        rest = substr(rest, end + 1);
    }
    return result;
}

function first_local_dport(line, port) {
    let dsts = kv_values(line, "dst");
    let dports = kv_values(line, "dport");
    if (length(dsts) < 1 || length(dports) < 1)
        return false;
    return is_loopback_dest(dsts[0]) && as_string(dports[0]) == as_string(port);
}

function conntrack_is_forkop(line) {
    line = as_string(line);
    if ((int(line_mark_value(line)) & fakeip_mark_bit()) == fakeip_mark_bit())
        return true;
    if (index(line, "dst=198.18.") >= 0 || index(line, "dst=198.19.") >= 0)
        return true;
    return first_local_dport(line, xray_constants.XRAY_TPROXY_PORT) ||
        first_local_dport(line, xray_constants.XRAY_TPROXY_FAKEIP_PORT) ||
        first_local_dport(line, xray_constants.XRAY_HOME_TPROXY_PORT) ||
        first_local_dport(line, xray_constants.XRAY_DNS_REDIR_PORT);
}

function access_time_iso(line) {
    let m = match(as_string(line), /^([0-9]{4})\/([0-9]{2})\/([0-9]{2})[ T]([0-9]{2}):([0-9]{2}):([0-9]{2})/);
    if (m == null)
        return "";
    return m[1] + "-" + m[2] + "-" + m[3] + "T" + m[4] + ":" + m[5] + ":" + m[6];
}

function split_hostport(value) {
    value = trim(as_string(value));
    if (value == "")
        return { host: "", port: "" };
    if (substr(value, 0, 1) == "[") {
        let close = index(value, "]");
        if (close > 0) {
            let host = substr(value, 1, close - 1);
            let rest = substr(value, close + 1);
            let port = substr(rest, 0, 1) == ":" ? substr(rest, 1) : "";
            return { host, port };
        }
    }
    let colon = rindex(value, ":");
    if (colon < 0)
        return { host: value, port: "" };
    return { host: substr(value, 0, colon), port: substr(value, colon + 1) };
}

function outbound_section_name(tag) {
    tag = as_string(tag);
    if (tag == "" || tag == xray_constants.FREEDOM_TAG || tag == xray_constants.BLACKHOLE_TAG ||
        tag == xray_constants.SINGBOX_SIDECAR_TAG)
        return "";
    let nodes = read_nodes();
    for (let name in keys(nodes)) {
        if (tag == xray_constants.outbound_tag(name) ||
            tag == xray_constants.balancer_tag(name))
            return name;
        for (let node in array_or_empty(nodes[name])) {
            if (as_string(object_or_empty(node).tag || "") == tag)
                return name;
        }
        if (index(tag, name + "-") == 0)
            return name;
    }
    if (!uci_core.available())
        return "";
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let name = as_string(section[".name"] || "");
        if (name == "")
            continue;
        if (tag == xray_constants.outbound_tag(name) ||
            tag == xray_constants.balancer_tag(name) ||
            index(tag, xray_constants.outbound_tag(name) + "-") == 0)
            return name;
    }
    return "";
}

function clash_section_tag(section_name) {
    section_name = as_string(section_name);
    return section_name != "" ? section_name + "-out" : "";
}

function section_inbound_tag(section_name) {
    return "socks-in-" + as_string(section_name);
}

function section_balancer_tag(section_name) {
    return "balancer-" + as_string(section_name);
}

function parse_access_log_map() {
    let map = {};
    let data = command_output("tail -n 2500 " + shell_quote(xray_constants.XRAY_ACCESS_LOG) + " 2>/dev/null");
    for (let line in split(as_string(data), "\n")) {
        if (index(line, "accepted") < 0)
            continue;
        let from_pos = index(line, "from ");
        let acc_pos = index(line, " accepted ");
        if (from_pos < 0 || acc_pos < 0 || acc_pos <= from_pos)
            continue;
        let src_raw = trim(substr(line, from_pos + 5, acc_pos - from_pos - 5));
        let src = split_hostport(src_raw);
        let dest_start = acc_pos + 10;
        let dest_raw = trim(substr(line, dest_start));
        let proto = "tcp";
        if (index(dest_raw, "tcp:") == 0) {
            proto = "tcp";
            dest_raw = substr(dest_raw, 4);
        } else if (index(dest_raw, "udp:") == 0) {
            proto = "udp";
            dest_raw = substr(dest_raw, 4);
        }
        let space = index(dest_raw, " ");
        if (space >= 0)
            dest_raw = substr(dest_raw, 0, space);
        let dest = split_hostport(dest_raw);
        let detour = "";
        let detour_pos = index(line, "detour: ");
        if (detour_pos >= 0) {
            detour = trim(substr(line, detour_pos + 8));
            space = index(detour, " ");
            if (space >= 0)
                detour = substr(detour, 0, space);
        } else {
            let bracket = index(line, "[");
            let close = rindex(line, "]");
            if (bracket >= 0 && close > bracket) {
                let inside = substr(line, bracket + 1, close - bracket - 1);
                let arrow = index(inside, "->");
                if (arrow < 0)
                    arrow = index(inside, ">>");
                if (arrow >= 0)
                    detour = trim(substr(inside, arrow + 2));
            }
        }
        let key = proto + "|" + src.host + "|" + src.port;
        map[key] = {
            host: dest.host,
            port: dest.port,
            detour,
            start: access_time_iso(line)
        };
    }
    return map;
}

function conntrack_filter_script() {
    return join("\n", [
        "FNR == NR { srcport[$1 \" \" $2] = 1; next }",
        "{",
        "  gsub(/\\t/, \" \")",
        "  keep = 0",
        "  if (index($0, \"dport=1602\") > 0 || index($0, \"dport=1605\") > 0 || index($0, \"dport=1606\") > 0 || index($0, \"dport=1603\") > 0)",
        "    keep = 1",
        "  if (index($0, \"dst=198.18.\") > 0 || index($0, \"dst=198.19.\") > 0 || index($0, \"dst=2001:2:\") > 0)",
        "    keep = 1",
        "  n = split($0, f, \" \")",
        "  src = \"\"",
        "  sport = \"\"",
        "  for (i = 1; i <= n; i++) {",
        "    if (index(f[i], \"mark=\") == 1) {",
        "      m = substr(f[i], 6) + 0",
        "      if (int(m / 67108864) % 2 == 1)",
        "        keep = 1",
        "    }",
        "    if (src == \"\" && index(f[i], \"src=\") == 1)",
        "      src = substr(f[i], 5)",
        "    if (sport == \"\" && index(f[i], \"sport=\") == 1)",
        "      sport = substr(f[i], 7)",
        "  }",
        "  if (src != \"\" && ((src \" \" sport) in srcport))",
        "    keep = 1",
        "  if (keep)",
        "    print",
        "}"
    ]);
}

function filter_conntrack(path, access) {
    path = as_string(path);
    if (!command_success("command -v awk >/dev/null 2>&1")) {
        if (file_exists(path))
            return read_file(path);
        return command_output("conntrack -L 2>/dev/null");
    }
    let pairs_path = "/tmp/forkop-xray-ct-src.txt";
    let script_path = "/tmp/forkop-xray-ct.awk";
    let body = "0 0\n";
    let count = 0;
    for (let key in access) {
        let parts = split(as_string(key), "|");
        if (length(parts) < 3)
            continue;
        let ip = as_string(parts[1] || "");
        let port = as_string(parts[2] || "");
        if (ip == "" || port == "")
            continue;
        body = body + ip + " " + port + "\n";
        count++;
        if (count >= 2500)
            break;
    }
    if (write_file(script_path, conntrack_filter_script() + "\n") == null) {
        if (file_exists(path))
            return read_file(path);
        return command_output("conntrack -L 2>/dev/null");
    }
    write_file(pairs_path, body);
    let raw = "";
    if (file_exists(path))
        raw = command_output("awk -f " + shell_quote(script_path) + " " + shell_quote(pairs_path) + " " + shell_quote(path) + " 2>/dev/null");
    else
        raw = command_output("conntrack -L 2>/dev/null | awk -f " + shell_quote(script_path) + " " + shell_quote(pairs_path) + " -");
    remove_file(pairs_path);
    remove_file(script_path);
    return raw;
}

function civil_unix(year, month, day, hour, minute, second) {
    year = int(year);
    month = int(month);
    day = int(day);
    year -= month <= 2 ? 1 : 0;
    let era = int((year >= 0 ? year : year - 399) / 400);
    let yoe = year - era * 400;
    let moy = month + (month > 2 ? -3 : 9);
    let doy = int((153 * moy + 2) / 5) + day - 1;
    let doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy;
    return (era * 146097 + doe - 719468) * 86400 +
        int(hour) * 3600 + int(minute) * 60 + int(second);
}

function local_unix_offset() {
    let now = time();
    let local = localtime(now);
    if (local == null)
        return 0;
    return civil_unix(local.year, local.mon, local.mday, local.hour, local.min, local.sec) - now;
}

function access_unix(iso) {
    let m = match(as_string(iso), /^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})/);
    if (m == null)
        return 0;
    let unix = civil_unix(m[1], m[2], m[3], m[4], m[5], m[6]) - local_unix_offset();
    return unix > 0 ? unix : 0;
}

function monitoring_shares_conntrack() {
    return engine.need_singbox() && engine.need_xray();
}

function xray_private_conntrack(dst, dport) {
    if (!engine.is_xray_primary())
        return false;
    if (!is_loopback_dest(dst))
        return false;
    dport = as_string(dport);
    return dport == as_string(xray_constants.XRAY_TPROXY_FAKEIP_PORT) ||
        dport == as_string(xray_constants.XRAY_DNS_REDIR_PORT);
}

function access_handed_to_singbox(access, key) {
    let hit = access[key];
    if (hit == null)
        return false;
    let detour = as_string(object_or_empty(hit).detour || "");
    return detour == xray_constants.SINGBOX_SIDECAR_TAG || index(detour, "sb-full-") == 0;
}

function access_owned_by_xray(access, key) {
    let hit = access[key];
    if (hit == null)
        return false;
    return !access_handed_to_singbox(access, key);
}

function monitored_connections() {
    let access = parse_access_log_map();
    let raw = filter_conntrack("/proc/net/nf_conntrack", access);
    if (trim(raw) == "" && !file_exists("/proc/net/nf_conntrack"))
        raw = command_output("conntrack -L 2>/dev/null");
    let connections = [];
    let seen = {};
    let seen_src = {};
    let shared = monitoring_shares_conntrack();
    for (let line in split(as_string(raw), "\n")) {
        let proto = index(line, " tcp ") >= 0 || index(line, "\ttcp\t") >= 0 ? "tcp" :
            (index(line, " udp ") >= 0 || index(line, "\tudp\t") >= 0 ? "udp" : "");
        if (proto == "")
            continue;
        let srcs = kv_values(line, "src");
        let dsts = kv_values(line, "dst");
        let sports = kv_values(line, "sport");
        let dports = kv_values(line, "dport");
        let packets = kv_values(line, "packets");
        let bytes = kv_values(line, "bytes");
        if (length(srcs) < 1 || length(dsts) < 1 || length(sports) < 1 || length(dports) < 1)
            continue;
        let src = srcs[0];
        let dst = dsts[0];
        let sport = sports[0];
        let dport = dports[0];
        let access_key = proto + "|" + src + "|" + sport;
        if (shared) {
            if (access_handed_to_singbox(access, access_key))
                continue;
            if (!access_owned_by_xray(access, access_key) && !xray_private_conntrack(dst, dport))
                continue;
        } else if (!conntrack_is_forkop(line) && object_or_empty(access[access_key]).host == null)
            continue;
        if (is_local_or_dns_dest(dst, dport) || is_local_or_dns_dest(src, sport))
            continue;
        if (src == xray_constants.XRAY_DNS_LISTEN)
            continue;
        let id = proto + "|" + src + "|" + sport + "|" + dst + "|" + dport;
        if (seen[id])
            continue;
        seen[id] = true;
        seen_src[access_key] = true;
        let access_hit = object_or_empty(access[access_key]);
        let host = as_string(access_hit.host || "");
        if (host == "" || is_fakeip_dest(host))
            host = is_fakeip_dest(dst) ? "" : dst;
        if (dst == "127.0.0.1" || dst == "::1") {
            if (as_string(access_hit.host || "") != "") {
                host = as_string(access_hit.host);
                dst = host;
            }
            if (as_string(access_hit.port || "") != "")
                dport = as_string(access_hit.port);
        }
        let section = outbound_section_name(access_hit.detour || "");
        let route = clash_section_tag(section);
        let chains = [];
        if (route != "")
            push(chains, route);
        else if (as_string(access_hit.detour || "") != "")
            push(chains, as_string(access_hit.detour));
        else
            push(chains, "tproxy-in");
        let upload = length(bytes) > 0 ? int(bytes[0]) : 0;
        let download = length(bytes) > 1 ? int(bytes[1]) : 0;
        push(connections, {
            id,
            upload,
            download,
            start: as_string(access_hit.start || ""),
            started_unix: access_unix(access_hit.start || ""),
            chains,
            rule: route != "" ? "=> route(" + route + ")" : "=> route(" + as_string(chains[0]) + ")",
            metadata: {
                network: proto,
                type: "TProxy",
                sourceIP: src,
                sourcePort: sport,
                destinationIP: is_fakeip_dest(dst) && host != "" ? host : dst,
                destinationPort: as_string(access_hit.port || dport),
                host
            }
        });
    }
    return connections;
}

function connections_json() {
    write_json({ connections: monitored_connections() });
    return 0;
}

function close_tracked_connection(id) {
    let parts = split(as_string(id), "|");
    if (length(parts) < 5)
        return false;
    let proto = parts[0];
    let src = parts[1];
    let sport = parts[2];
    let dst = parts[3];
    let dport = parts[4];
    command_success("conntrack -D -p " + proto +
        " -s " + shell_quote(src) + " --sport " + sport +
        " -d " + shell_quote(dst) + " --dport " + dport +
        " >/dev/null 2>&1");
    command_success("ss -K src " + shell_quote(src) + " sport = :" + sport +
        " dst " + shell_quote(dst) + " dport = :" + dport +
        " >/dev/null 2>&1");
    return true;
}

function close_connection_json(id) {
    write_json({ success: close_tracked_connection(id) ? true : false });
    return 0;
}

function close_all_connections_json() {
    if (monitoring_shares_conntrack()) {
        for (let connection in monitored_connections())
            close_tracked_connection(object_or_empty(connection).id);
    } else {
        command_success("conntrack -D --mark " + as_string(fakeip_mark_bit()) +
            "/" + as_string(fakeip_mark_bit()) + " >/dev/null 2>&1");
    }
    write_json({ success: true });
    return 0;
}

function read_selected_outbounds() {
    return read_json_object(xray_constants.XRAY_SELECTED_FILE);
}

function write_selected_outbounds(value) {
    let parent = "/etc/forkop";
    if (fs.stat(parent) == null)
        system("mkdir -p " + shell_quote(parent) + " >/dev/null 2>&1");
    return write_file(xray_constants.XRAY_SELECTED_FILE, sprintf("%J\n", value));
}

function uci_section_by_name(section_name) {
    section_name = as_string(section_name);
    if (!uci_core.available() || section_name == "")
        return {};
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        if (as_string(section[".name"] || "") == section_name)
            return section;
    }
    return {};
}

function uci_section_uses_urltest(section_name) {
    let section = uci_section_by_name(section_name);
    return length(connections.urltests(section)) > 0;
}

function section_balancer_active(section_name) {
    let section = uci_section_by_name(section_name);
    if (length(section) == 0)
        return false;
    let raw = trim(as_string(section.xray_balancer_strategy || ""));
    return raw != "off" && raw != "disabled" && raw != "none";
}

function prepend_auto_node(list, name) {
    for (let node in list)
        if (as_string(object_or_empty(node).tag || "") == xray_constants.XRAY_URLTEST_TAG)
            return list;
    let auto_node = {
        tag: xray_constants.XRAY_URLTEST_TAG,
        name: name,
        kind: "auto",
        protocol: "auto",
        delay: 0
    };
    let prefixed = [ auto_node ];
    for (let node in list)
        push(prefixed, node);
    return prefixed;
}

function section_node_tags(section_name) {
    let result = [];
    for (let node in array_or_empty(read_nodes()[section_name])) {
        let tag = as_string(object_or_empty(node).tag || "");
        if (tag != "")
            push(result, tag);
    }
    return result;
}

function rule_has_inbound(rule, tag) {
    for (let inbound in array_or_empty(object_or_empty(rule).inboundTag))
        if (as_string(inbound) == tag)
            return true;
    return false;
}

function apply_selected_tag_to_config(config, section_name, tag) {
    return retarget_section_rules(config, section_name, tag);
}

function write_latency_delays(updates) {
    let delays = read_json_object(xray_constants.XRAY_LATENCY_FILE);
    if (type(delays) != "object")
        delays = {};
    updates = object_or_empty(updates);
    for (let tag in updates)
        delays[as_string(tag)] = int(updates[tag] || 0);
    let path = xray_constants.XRAY_LATENCY_FILE;
    let slash = rindex(path, "/");
    let parent = slash > 0 ? substr(path, 0, slash) : "";
    if (parent != "" && parent != "." && !ensure_dir(parent))
        return false;
    return write_file(path, sprintf("%J\n", delays)) != null;
}

function strategy_tile_name(raw) {
    raw = lc(trim(as_string(raw)));
    if (raw == "roundrobin" || raw == "round_robin")
        return "roundRobin";
    if (raw == "leastping" || raw == "least_ping")
        return "leastPing";
    if (raw == "leastload" || raw == "least_load")
        return "leastLoad";
    if (raw == "random")
        return "random";
    if (raw == "off" || raw == "disabled" || raw == "none")
        return "off";
    return "auto";
}

function lowest_delay_tag(list) {
    let best = "";
    let best_delay = 0;
    let saved = read_json_object(xray_constants.XRAY_LATENCY_FILE);
    if (type(saved) != "object")
        saved = {};
    for (let node in list) {
        node = object_or_empty(node);
        let tag = as_string(node.tag || "");
        if (tag == "" || tag == xray_constants.XRAY_URLTEST_TAG || tag_is_stopped(tag))
            continue;
        let delay = int(node.delay || 0);
        if (delay <= 0)
            delay = int(saved[tag] || 0);
        if (delay <= 0)
            continue;
        if (best == "" || delay < best_delay) {
            best = tag;
            best_delay = delay;
        }
    }
    return best;
}

function access_token(value) {
    value = trim(as_string(value));
    let space = index(value, " ");
    if (space >= 0)
        value = substr(value, 0, space);
    return trim(value);
}

function access_line_route(line) {
    line = as_string(line);
    let detour_pos = index(line, "detour: ");
    if (detour_pos >= 0)
        return { inbound: "", outbound: access_token(substr(line, detour_pos + 8)) };
    if (index(line, "accepted") < 0)
        return { inbound: "", outbound: "" };
    let arrow = index(line, " ==> ");
    let width = 5;
    if (arrow < 0) {
        arrow = index(line, " -> ");
        width = 4;
    }
    if (arrow < 0) {
        arrow = index(line, " >> ");
        width = 4;
    }
    if (arrow < 0) {
        arrow = index(line, "->");
        width = 2;
    }
    if (arrow < 0) {
        arrow = index(line, ">>");
        width = 2;
    }
    if (arrow < 0)
        return { inbound: "", outbound: "" };
    let open = -1;
    let cursor = arrow;
    while (cursor >= 0) {
        if (substr(line, cursor, 1) == "[") {
            open = cursor;
            break;
        }
        cursor--;
    }
    if (open < 0)
        return { inbound: "", outbound: "" };
    let tail = substr(line, arrow);
    let close_rel = index(tail, "]");
    if (close_rel < 0)
        return { inbound: "", outbound: "" };
    let inbound = trim(substr(line, open + 1, arrow - open - 1));
    if (inbound == "")
        return { inbound: "", outbound: "" };
    let outbound = trim(substr(tail, width, close_rel - width));
    if (index(outbound, "balancer-") == 0)
        outbound = "";
    return { inbound: inbound, outbound: outbound };
}

function access_line_outbound(line) {
    let route = access_line_route(line);
    return as_string(route.outbound || "");
}

function is_node_probe_inbound(inbound) {
    return match(as_string(inbound), /^socks-in-[A-Za-z0-9_]+-[0-9]+$/) != null;
}

function remember_section_outbound(section_name, tag) {
    section_name = as_string(section_name);
    tag = as_string(tag);
    if (section_name == "" || tag == "")
        return false;
    let state = read_last_state();
    let servers = object_or_empty(state.servers);
    if (as_string(servers[section_name] || "") == tag)
        return true;
    servers[section_name] = tag;
    state.servers = servers;
    return write_last_state(state);
}

function remembered_section_outbound(section_name, list) {
    let tag = as_string(object_or_empty(read_last_outbounds())[section_name] || "");
    if (tag == "" || tag_is_stopped(tag))
        return "";
    for (let node in list)
        if (as_string(object_or_empty(node).tag || "") == tag)
            return tag;
    return "";
}

function access_log_read_command(path, since) {
    path = as_string(path);
    since = int(since || 0);
    if (since <= 0)
        return "tail -n 2000 " + shell_quote(path) + " 2>/dev/null";
    return "tail -c +" + as_string(since + 1) + " " + shell_quote(path) + " 2>/dev/null | tail -n 2000";
}

function access_log_since() {
    let state = read_last_state();
    let since = int(state.since || 0);
    let size = file_size(xray_constants.XRAY_ACCESS_LOG);
    if (since > size) {
        since = 0;
        state.since = 0;
        write_last_state(state);
    }
    return since;
}

function latest_detour_index() {
    let index_by_tag = {};
    let next = 0;
    let data = command_output(access_log_read_command(xray_constants.XRAY_ACCESS_LOG, access_log_since()));
    for (let line in split(as_string(data), "\n")) {
        let route = access_line_route(line);
        let detour = as_string(route.outbound || "");
        if (detour == "" || is_node_probe_inbound(route.inbound))
            continue;
        next++;
        index_by_tag[detour] = next;
    }
    return index_by_tag;
}

function active_node_tag(section_name, list, strategy_name, detours) {
    let pin = as_string(object_or_empty(read_selected_outbounds())[section_name] || "");
    if (pin != "" && pin != xray_constants.XRAY_URLTEST_TAG)
        return pin;
    let best = "";
    let best_i = 0;
    detours = object_or_empty(detours);
    for (let node in list) {
        let tag = as_string(object_or_empty(node).tag || "");
        if (tag == "" || tag == xray_constants.XRAY_URLTEST_TAG || tag_is_stopped(tag))
            continue;
        let seen = int(detours[tag] || 0);
        if (seen > best_i) {
            best = tag;
            best_i = seen;
        }
    }
    if (strategy_name == "leastPing" || strategy_name == "leastLoad") {
        if (best != "") {
            remember_section_outbound(section_name, best);
            return best;
        }
        return remembered_section_outbound(section_name, list);
    }
    if (best != "")
        return best;
    return as_string(urltest_chosen[section_name] || "");
}

function read_varint(data, offset) {
    let result = 0;
    let shift = 0;
    let i = int(offset || 0);
    let size = length(data);
    while (i < size && shift <= 28) {
        let byte = ord(substr(data, i, 1));
        i++;
        result += (byte & 127) * (1 << shift);
        shift += 7;
        if ((byte & 128) == 0)
            return [ result, i ];
    }
    return null;
}

function parse_outbound_status(data) {
    let tag = "";
    let alive = false;
    let delay = 0;
    let seen = false;
    let i = 0;
    let size = length(data);
    while (i < size) {
        let key = read_varint(data, i);
        if (key == null)
            return null;
        i = key[1];
        let field = int(key[0] / 8);
        let wire = key[0] % 8;
        if (wire == 2) {
            let len = read_varint(data, i);
            if (len == null || i + len[0] > size)
                return null;
            i = len[1];
            let chunk = substr(data, i, len[0]);
            i += len[0];
            if (field == 4) {
                tag = chunk;
                seen = true;
            }
        }
        else if (wire == 0) {
            let value = read_varint(data, i);
            if (value == null)
                return null;
            i = value[1];
            if (field == 1) {
                alive = value[0] != 0;
                seen = true;
            }
            else if (field == 2) {
                delay = int(value[0] || 0);
                seen = true;
            }
        }
        else if (wire == 5) {
            i += 4;
        }
        else if (wire == 1) {
            i += 8;
        }
        else
            return null;
        if (i > size)
            return null;
    }
    if (!seen || tag == "")
        return null;
    return { tag: tag, alive: alive, delay: delay > 0 ? delay : 0 };
}

function parse_observatory_message(data) {
    let result = {};
    let i = 0;
    let size = length(data);
    while (i < size) {
        let key = read_varint(data, i);
        if (key == null)
            break;
        i = key[1];
        let field = int(key[0] / 8);
        let wire = key[0] % 8;
        if (wire == 2) {
            let len = read_varint(data, i);
            if (len == null || len[1] + len[0] > size)
                break;
            i = len[1];
            let chunk = substr(data, i, len[0]);
            i += len[0];
            if (field == 1) {
                let status = parse_outbound_status(chunk);
                if (status != null)
                    result[status.tag] = status;
            }
        }
        else if (wire == 0) {
            let value = read_varint(data, i);
            if (value == null)
                break;
            i = value[1];
        }
        else if (wire == 5)
            i += 4;
        else if (wire == 1)
            i += 8;
        else
            break;
    }
    return result;
}

function parse_observatory_body(data) {
    data = as_string(data);
    let result = {};
    let i = 0;
    let size = length(data);
    while (i + 5 <= size) {
        let flags = ord(substr(data, i, 1));
        if (flags != 0 && flags != 1)
            break;
        let len = (ord(substr(data, i + 1, 1)) << 24) + (ord(substr(data, i + 2, 1)) << 16) + (ord(substr(data, i + 3, 1)) << 8) + ord(substr(data, i + 4, 1));
        i += 5;
        if (len < 0 || i + len > size)
            break;
        if ((flags & 1) == 0) {
            let parsed = parse_observatory_message(substr(data, i, len));
            for (let tag in parsed)
                result[tag] = parsed[tag];
        }
        i += len;
    }
    if (length(keys(result)) == 0 && size > 0 && ord(substr(data, 0, 1)) != 0)
        return parse_observatory_message(data);
    return result;
}

function parse_balancer_selection(text) {
    let override_tag = "";
    let selected = "";
    let section = "";
    for (let line in split(as_string(text), "\n")) {
        let raw = trim(line);
        if (raw == "- Selecting Override:") {
            section = "override";
            continue;
        }
        if (raw == "- Selects:") {
            section = "selects";
            continue;
        }
        let found = match(raw, /^[0-9]+[ \t]+(.+)$/);
        if (found == null)
            continue;
        let tag = trim(found[1]);
        if (tag == "")
            continue;
        if (section == "override" && override_tag == "")
            override_tag = tag;
        if (section == "selects" && selected == "")
            selected = tag;
    }
    return override_tag != "" ? override_tag : selected;
}

function read_observatory_status() {
    if (!process_running())
        return {};
    let request = "/tmp/forkop-xray-observatory.req";
    let body = "/tmp/forkop-xray-observatory.grpc";
    if (write_file(request, "\0\0\0\0\0") == null)
        return {};
    let endpoint = "http://127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT) + "/xray.core.app.observatory.command.ObservatoryService/GetOutboundStatus";
    let status = command_status(
        "curl -sS --http2-prior-knowledge --max-time 3 " +
        "-H " + shell_quote("content-type: application/grpc") + " " +
        "-H " + shell_quote("te: trailers") + " " +
        "--data-binary @" + shell_quote(request) + " " +
        "-o " + shell_quote(body) + " " + shell_quote(endpoint) + " >/dev/null 2>&1"
    );
    if (status != 0)
        return {};
    return parse_observatory_body(read_file(body));
}

function read_balancer_selection(balancer) {
    balancer = trim(as_string(balancer));
    if (balancer == "" || !process_running())
        return "";
    let output = command_output_from_args([
        xray_constants.XRAY_BIN, "api", "bi",
        "-s", "127.0.0.1:" + as_string(xray_constants.XRAY_API_PORT),
        "-t", "2",
        balancer
    ]);
    return parse_balancer_selection(output);
}

function profile_probe_cache_path() {
    return "/tmp/forkop-xray-profile-probes.json";
}

function read_profile_probe_cache(balancers) {
    let now = int(time());
    let cached = read_json_object(profile_probe_cache_path());
    if (type(cached) == "object" && int(cached.fetched || 0) + 15 >= now && type(cached.status) == "object" && type(cached.selected) == "object") {
        let complete = true;
        for (let balancer in array_or_empty(balancers))
            if (cached.selected[as_string(balancer)] == null)
                complete = false;
        if (complete)
            return cached;
    }
    let selected = {};
    for (let balancer in array_or_empty(balancers)) {
        balancer = as_string(balancer);
        if (balancer == "")
            continue;
        let tag = read_balancer_selection(balancer);
        selected[balancer] = tag;
    }
    let value = {
        fetched: now,
        status: read_observatory_status(),
        selected: selected
    };
    write_file(profile_probe_cache_path(), sprintf("%J\n", value));
    return value;
}

function annotate_urltest_members(node, probe, delays) {
    let members = array_or_empty(object_or_empty(node).urlTestMembers);
    if (length(members) == 0)
        return;
    probe = object_or_empty(probe);
    delays = object_or_empty(delays);
    let status = object_or_empty(probe.status);
    let selected = object_or_empty(probe.selected);
    let chosen = as_string(selected[as_string(object_or_empty(node).urlTestBalancer || "")] || "");
    for (let member in members) {
        if (type(member) != "object")
            continue;
        let tag = as_string(member.tag || "");
        let sample = object_or_empty(status[tag]);
        let known = sample.tag != null || sample.alive != null || status[tag] != null;
        let observed = known && sample.alive == true ? int(sample.delay || 0) : 0;
        let measured = delays[tag] != null ? int(delays[tag] || 0) : 0;
        member.delay = measured > 0 ? measured : observed;
        member.selected = chosen != "" && tag == chosen;
    }
}

function nodes_with_latency() {
    let nodes = read_nodes();
    let delays = read_json_object(xray_constants.XRAY_LATENCY_FILE);
    let detours = latest_detour_index();
    let profile_balancers = [];
    for (let section_name in nodes) {
        for (let node in array_or_empty(nodes[section_name])) {
            let balancer = as_string(object_or_empty(node).urlTestBalancer || "");
            if (balancer != "")
                push(profile_balancers, balancer);
        }
    }
    let profile_probe = length(profile_balancers) > 0 ? read_profile_probe_cache(profile_balancers) : {};
    for (let section_name in nodes) {
        let list = array_or_empty(nodes[section_name]);
        let strategy_name = "auto";
        if (length(list) > 1 && (uci_section_uses_urltest(section_name) || section_balancer_active(section_name))) {
            let section = uci_section_by_name(section_name);
            strategy_name = strategy_tile_name(section.xray_balancer_strategy);
            list = prepend_auto_node(list, strategy_name);
        }
        for (let node in list) {
            if (type(node) != "object")
                continue;
            let tag = as_string(node.tag || "");
            let delay = int(delays[tag] || 0);
            node.delay = delay;
            if (delays[tag] != null)
                node.probed = true;
            annotate_urltest_members(node, profile_probe, delays);
        }
        let tile = null;
        let active = null;
        let active_tag = active_node_tag(section_name, list, strategy_name, detours);
        for (let node in list) {
            if (type(node) != "object")
                continue;
            let tag = as_string(node.tag || "");
            if (tag == xray_constants.XRAY_URLTEST_TAG)
                tile = node;
            if (active_tag != "" && tag == active_tag)
                active = node;
        }
        if (tile != null) {
            tile.protocol = strategy_name;
            if (active_tag != "" && active_tag != xray_constants.XRAY_URLTEST_TAG)
                tile.active = active_tag;
            if (active != null && int(active.delay || 0) > 0) {
                tile.delay = int(active.delay || 0);
                tile.probed = true;
            } else if (active != null) {
                tile.delay = 0;
                tile.probed = active.probed == true;
            } else if (strategy_name == "leastPing" || strategy_name == "leastLoad") {
                let fastest = lowest_delay_tag(list);
                let fastest_delay = fastest == "" ? 0 : int(delays[fastest] || 0);
                if (fastest_delay > 0) {
                    tile.delay = fastest_delay;
                    tile.probed = true;
                }
            } else if (strategy_name == "random" || strategy_name == "roundRobin") {
                tile.delay = 0;
                tile.probed = false;
            }
        }
        nodes[section_name] = list;
    }
    return nodes;
}

function nodes_json() {
    let selected = read_selected_outbounds();
    let nodes = nodes_with_latency();
    for (let section_name in nodes) {
        let has_auto = false;
        for (let node in array_or_empty(nodes[section_name]))
            if (as_string(object_or_empty(node).tag || "") == xray_constants.XRAY_URLTEST_TAG)
                has_auto = true;
        if (!has_auto)
            continue;
        let current = as_string(selected[section_name] || "");
        if (current == "")
            selected[section_name] = xray_constants.XRAY_URLTEST_TAG;
    }
    write_json({
        success: true,
        nodes,
        selected,
        delays: read_json_object(xray_constants.XRAY_LATENCY_FILE)
    });
    return 0;
}

function select_outbound_json(section_name, tag) {
    section_name = trim(as_string(section_name));
    tag = trim(as_string(tag));
    let auto = tag == xray_constants.XRAY_URLTEST_TAG;
    let nodes = section_node_tags(section_name);
    let found = auto;
    for (let node_tag in nodes)
        if (node_tag == tag)
            found = true;
    if (section_name == "" || tag == "" || !found) {
        write_json({ success: false, error: "unknown xray outbound" });
        return 1;
    }

    let selected = read_selected_outbounds();
    if (auto) {
        delete selected[section_name];
    }
    else
        selected[section_name] = tag;
    if (!write_selected_outbounds(selected)) {
        write_json({ success: false, error: "failed to persist xray selection" });
        return 1;
    }

    let balancer_tag = section_balancer_tag(section_name);
    let config = read_json_object(xray_constants.XRAY_CONFIG);
    let has_balancer = false;
    for (let balancer in array_or_empty(object_or_empty(config.routing).balancers)) {
        if (as_string(object_or_empty(balancer).tag || "") == balancer_tag)
            has_balancer = true;
    }
    if (auto) {
        if (has_balancer && process_running())
            override_balancer_tag(balancer_tag, "", true);
        init_config();
        if (reload_runtime() != 0) {
            write_json({ success: false, error: "xray reload failed" });
            return 1;
        }
        start_urltest_worker();
        write_json({ success: true, section: section_name, tag: tag });
        return 0;
    }

    if (type(config.routing) != "object") {
        write_json({ success: false, error: "xray config is missing" });
        return 1;
    }
    apply_selected_tag_to_config(config, section_name, tag);
    if (write_file(xray_constants.XRAY_CONFIG, sprintf("%J\n", config)) == null) {
        write_json({ success: false, error: "failed to write xray config" });
        return 1;
    }
    if (process_running() && replace_routing_live(config)) {
        delete urltest_chosen[section_name];
        write_json({ success: true, section: section_name, tag: tag });
        return 0;
    }
    let check = check_config(xray_constants.XRAY_CONFIG);
    if (check.status != 0) {
        write_json({ success: false, error: check.reason });
        return 1;
    }
    if (reload_runtime() != 0) {
        write_json({ success: false, error: "xray reload failed" });
        return 1;
    }
    delete urltest_chosen[section_name];
    write_json({ success: true, section: section_name, tag: tag });
    return 0;
}

function latency_test_url() {
    if (!uci_core.available())
        return "https://www.gstatic.com/generate_204";
    let settings = object_or_empty(uci_core.get_all("forkop", "settings"));
    let value = trim(as_string(settings.latency_test_url || ""));
    return value != "" ? value : "https://www.gstatic.com/generate_204";
}

function latency_tags(latency_type, tag) {
    tag = trim(as_string(tag));
    if (as_string(latency_type) == "proxy_list") {
        try {
            let parsed = json(tag);
            if (type(parsed) == "array") {
                let tags = [];
                for (let item in parsed) {
                    item = trim(as_string(item));
                    if (item != "")
                        push(tags, item);
                }
                return tags;
            }
        }
        catch (e) {
        }
    }
    return tag != "" ? [ tag ] : [];
}

function node_port_by_tag(tag) {
    tag = as_string(tag);
    let nodes = read_nodes();
    for (let section_name in nodes) {
        for (let node in array_or_empty(nodes[section_name])) {
            if (type(node) == "object" && as_string(node.tag || "") == tag)
                return int(node.port || 0);
        }
    }
    return 0;
}

function seconds_to_ms(value) {
    value = trim(as_string(value));
    let parts = split(value, ".");
    let sec = int(parts[0] || 0);
    let frac = as_string(parts[1] || "0");
    while (length(frac) < 3)
        frac += "0";
    return sec * 1000 + int(substr(frac, 0, 3));
}

function probe_socks_delay(port, url, timeout_ms) {
    port = int(port || 0);
    timeout_ms = int(timeout_ms || 5000);
    if (port <= 0)
        return 0;
    let seconds = int(timeout_ms / 1000);
    if (seconds < 1)
        seconds = 1;
    let cmd = "curl -sS -o /dev/null -w '%{http_code} %{time_total}' --connect-timeout " +
        as_string(seconds) + " --max-time " + as_string(seconds) +
        " -x socks5h://127.0.0.1:" + as_string(port) + " " + shell_quote(url);
    let out = trim(command_output(cmd + " 2>/dev/null"));
    let parts = split(replace(out, /[ \t]+/g, " "), " ");
    if (length(parts) < 2)
        return 0;
    let code = as_string(parts[0]);
    if (code == "" || code == "000")
        return 0;
    let delay = seconds_to_ms(parts[1]);
    return delay > 0 ? delay : 1;
}

function report_latency_progress(path, completed, total, failed, current) {
    path = trim(as_string(path));
    if (path == "")
        return;
    let lib = getenv("FORKOP_LIB") || "/usr/lib/forkop";
    command_success_from_args([
        "ucode", "-L", lib, lib + "/service/ui.uc",
        "latency-progress-state", path,
        as_string(completed), as_string(total), as_string(failed), as_string(current)
    ]);
}

function latency_job_running(path) {
    path = trim(as_string(path));
    if (path == "")
        return true;
    let data = fs.readfile(path);
    if (data == null)
        return true;
    try {
        let value = json(data);
        if (type(value) != "object" || value == null)
            return true;
        return value.running === true;
    }
    catch (e) {
        return true;
    }
}

function latency_test_json(latency_type, tag, timeout, progress_path) {
    let tags = latency_tags(latency_type, tag);
    let url = latency_test_url();
    let timeout_ms = int(timeout || 5000);
    let delays = read_json_object(xray_constants.XRAY_LATENCY_FILE);
    if (type(delays) != "object")
        delays = {};
    let total = length(tags);
    let count = 0;
    let failed = 0;
    report_latency_progress(progress_path, count, total, failed, "");
    for (let item in tags) {
        if (!latency_job_running(progress_path))
            break;
        report_latency_progress(progress_path, count, total, failed, item);
        let port = node_port_by_tag(item);
        let delay = probe_socks_delay(port, url, timeout_ms);
        delays[item] = delay;
        let one = {};
        one[item] = delay;
        write_latency_delays(one);
        if (delay <= 0)
            failed++;
        count++;
    }
    report_latency_progress(progress_path, count, total, failed, "");
    if (!write_latency_delays(delays))
        return 1;
    return 0;
}

function resolve_probe_port(tag) {
    tag = trim(as_string(tag));
    if (tag == "")
        return 0;
    let ports = read_ports();
    let port = int(ports[tag] || 0);
    if (port > 0)
        return port;
    return node_port_by_tag(tag);
}

function strategy_section_from_tag(tag) {
    tag = trim(as_string(tag));
    let prefix = xray_constants.XRAY_URLTEST_TAG + "@";
    if (index(tag, prefix) == 0)
        return substr(tag, length(prefix));
    return "";
}

function current_strategy_server(section_name, strategy_name) {
    section_name = trim(as_string(section_name));
    if (section_name == "")
        return "";
    if (strategy_name != "leastPing" && strategy_name != "leastLoad")
        return "";
    let list = array_or_empty(read_nodes()[section_name]);
    let pin = as_string(object_or_empty(read_selected_outbounds())[section_name] || "");
    if (pin != "" && pin != xray_constants.XRAY_URLTEST_TAG && !tag_is_stopped(pin))
        return pin;
    let detours = latest_detour_index();
    let best = "";
    let best_i = 0;
    for (let node in list) {
        let node_tag = as_string(object_or_empty(node).tag || "");
        if (node_tag == "" || node_tag == xray_constants.XRAY_URLTEST_TAG || tag_is_stopped(node_tag))
            continue;
        let seen = int(object_or_empty(detours)[node_tag] || 0);
        if (seen > best_i) {
            best = node_tag;
            best_i = seen;
        }
    }
    if (best != "")
        return best;
    let remembered = remembered_section_outbound(section_name, list);
    if (remembered != "")
        return remembered;
    let fallback = lowest_delay_tag(list);
    if (fallback != "" && !tag_is_stopped(fallback))
        return fallback;
    return "";
}

function proxy_latency_json(tag, timeout) {
    tag = trim(as_string(tag));
    let probe_tag = tag;
    let section_name = strategy_section_from_tag(tag);
    if (section_name != "" || tag == xray_constants.XRAY_URLTEST_TAG) {
        if (section_name == "") {
            write_json({ message: "timeout" });
            return 0;
        }
        let section = uci_section_by_name(section_name);
        let strategy_name = strategy_tile_name(section.xray_balancer_strategy);
        probe_tag = current_strategy_server(section_name, strategy_name);
        if (probe_tag == "") {
            write_json({ message: "timeout" });
            return 0;
        }
    }
    let port = resolve_probe_port(probe_tag);
    if (port <= 0) {
        write_json({ message: "timeout" });
        return 0;
    }
    let delay = probe_socks_delay(port, latency_test_url(), int(timeout || 5000));
    let updates = {};
    updates[probe_tag] = delay;
    if (probe_tag != tag)
        updates[xray_constants.XRAY_URLTEST_TAG] = delay;
    write_latency_delays(updates);
    if (delay > 0) {
        write_json({ delay: delay, server: probe_tag });
        return 0;
    }
    write_json({ message: "timeout", server: probe_tag });
    return 0;
}

function group_latency_json(section_name, timeout) {
    section_name = trim(as_string(section_name));
    let timeout_ms = int(timeout || 5000);
    let url = latency_test_url();
    let result = {};
    let nodes = array_or_empty(read_nodes()[section_name]);
    for (let node in nodes) {
        if (type(node) != "object")
            continue;
        let tag = as_string(node.tag || "");
        if (tag == "")
            continue;
        let port = int(node.port || 0);
        if (port <= 0)
            port = node_port_by_tag(tag);
        let delay = probe_socks_delay(port, url, timeout_ms);
        result[tag] = delay;
    }
    let section_delay = probe_socks_delay(int(read_ports()[section_name] || 0), url, timeout_ms);
    if (section_delay > 0)
        result[section_name] = section_delay;
    write_latency_delays(result);
    write_json(result);
    return 0;
}

function duration_to_seconds(value, fallback_seconds) {
    value = trim(as_string(value));
    if (value == "")
        return fallback_seconds;
    let matched = match(value, /^([0-9]+)(ms|s|m|h)?$/);
    if (matched == null)
        return fallback_seconds;
    let amount = int(matched[1] || 0);
    let unit = as_string(matched[2] || "s");
    if (unit == "ms")
        amount = int((amount + 999) / 1000);
    else if (unit == "m")
        amount *= 60;
    else if (unit == "h")
        amount *= 3600;
    return amount > 0 ? amount : fallback_seconds;
}

function urltest_first_id(section) {
    let parent = as_string(section[".name"] || "");
    if (parent == "" || !uci_core.available())
        return as_string(section.urltest_enabled || "") == "1" ? "urltest" : "";
    try {
        for (let child in uci_core.section_objects("forkop", "urltest")) {
            child = object_or_empty(child);
            if (as_string(child.section || "") != parent)
                continue;
            let id = as_string(child[".name"] || child.id || "");
            if (id != "")
                return id;
        }
    }
    catch (e) {
    }
    return as_string(section.urltest_enabled || "") == "1" ? "urltest" : "";
}

function current_rule_outbound(config, section_name) {
    let inbound = section_inbound_tag(section_name);
    for (let rule in array_or_empty(object_or_empty(config.routing).rules)) {
        rule = object_or_empty(rule);
        if (!rule_has_inbound(rule, inbound))
            continue;
        let tag = as_string(rule.outboundTag || "");
        if (tag != "")
            return tag;
        return as_string(rule.balancerTag || "");
    }
    return "";
}

function section_is_connection(section) {
    let action = as_string(section.action || "");
    return action == "" || action == "connection" || action == "proxy" ||
        action == "outbound" || action == "vpn";
}

function section_core_name(section) {
    let raw = lc(as_string(section.proxy_core || ""));
    if (raw == "xray" || raw == "xray-core")
        return "xray";
    if (raw == "sing-box" || raw == "singbox")
        return "sing-box";
    return engine.is_xray_primary() ? "xray" : "sing-box";
}

function section_status_probe_url(section) {
    section = object_or_empty(section);
    let url = trim(as_string(section.xray_probe_url || ""));
    if (url != "")
        return url;
    url = trim(as_string(section.urltest_testing_url || ""));
    if (url != "")
        return url;
    return "https://www.gstatic.com/generate_204";
}

function probe_hidden_urltest_members(section_name, delays, url) {
    let seen = {};
    for (let node in array_or_empty(read_nodes()[section_name])) {
        for (let member in array_or_empty(object_or_empty(node).urlTestMembers)) {
            member = object_or_empty(member);
            let tag = as_string(member.tag || "");
            let port = int(member.port || 0);
            if (tag == "" || port <= 0 || seen[tag] || node_port_by_tag(tag) > 0)
                continue;
            seen[tag] = true;
            delays[tag] = probe_socks_delay(port, url, 5000);
        }
    }
}

function record_node_delays(section, delays) {
    section = object_or_empty(section);
    let name = as_string(section[".name"] || "");
    if (name == "")
        return;
    let url = section_status_probe_url(section);
    for (let tag in section_node_tags(name)) {
        tag = as_string(tag);
        if (tag == "" || tag == xray_constants.XRAY_URLTEST_TAG)
            continue;
        delays[tag] = probe_socks_delay(node_port_by_tag(tag), url, 5000);
    }
}

function probe_hidden_urltest_member_delays(delays) {
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let name = as_string(section[".name"] || "");
        if (name == "" || as_string(section.enabled || "1") == "0")
            continue;
        if (!section_is_connection(section) || section_core_name(section) != "xray")
            continue;
        probe_hidden_urltest_members(name, delays, section_status_probe_url(section));
    }
}

function urltest_tick() {
    urltest_step = "plane";
    if (!engine.is_xray_primary() || !process_running())
        return 0;
    urltest_step = "selected";
    let selected = read_selected_outbounds();
    urltest_step = "config";
    let config = read_json_object(xray_constants.XRAY_CONFIG);
    if (type(config.routing) != "object")
        return 0;
    urltest_step = "latency";
    let delays = read_json_object(xray_constants.XRAY_LATENCY_FILE);
    if (type(delays) != "object")
        delays = {};
    let changed = false;
    urltest_step = "sections";
    for (let section in uci_core.section_objects("forkop", "section")) {
        section = object_or_empty(section);
        let name = as_string(section[".name"] || "");
        if (name == "" || as_string(section.enabled || "1") == "0")
            continue;
        if (!section_is_connection(section))
            continue;
        urltest_step = "core:" + name;
        if (section_core_name(section) != "xray")
            continue;
        let raw_strategy = lc(trim(as_string(section.xray_balancer_strategy || "")));
        if (raw_strategy != "" && raw_strategy != "auto") {
            record_node_delays(section, delays);
            continue;
        }
        urltest_step = "urltests:" + name;
        let urltest_id = urltest_first_id(section);
        if (urltest_id == "") {
            record_node_delays(section, delays);
            continue;
        }
        let pin = as_string(selected[name] || "");
        if (pin != "" && pin != xray_constants.XRAY_URLTEST_TAG) {
            record_node_delays(section, delays);
            continue;
        }
        urltest_step = "nodes:" + name;
        let tags = section_node_tags(name);
        if (length(tags) < 2) {
            record_node_delays(section, delays);
            continue;
        }
        urltest_step = "url:" + name;
        let url = as_string(section.urltest_testing_url || "") || "https://www.gstatic.com/generate_204";
        let tolerance = int(section.urltest_tolerance || 50);
        if (uci_core.available() && urltest_id != "" && urltest_id != "urltest") {
            try {
                let child = object_or_empty(uci_core.get_all("forkop", urltest_id));
                let child_url = as_string(child.testing_url || child.urltest_testing_url || "");
                if (child_url != "")
                    url = child_url;
                let child_tol = int(child.tolerance || child.urltest_tolerance || 0);
                if (child_tol > 0)
                    tolerance = child_tol;
            }
            catch (e) {
            }
        }
        if (tolerance <= 0)
            tolerance = 50;
        let best_tag = "";
        let best_delay = 0;
        for (let tag in tags) {
            urltest_step = "probe:" + name + ":" + as_string(tag);
            let delay = probe_socks_delay(node_port_by_tag(tag), url, 5000);
            delays[tag] = delay;
            if (delay <= 0)
                continue;
            if (best_tag == "" || delay < best_delay) {
                best_tag = as_string(tag);
                best_delay = delay;
            }
        }
        if (best_tag == "")
            continue;
        urltest_step = "current:" + name;
        let current = as_string(urltest_chosen[name] || "");
        if (current == "")
            current = current_rule_outbound(config, name);
        if (index(current, "balancer-") == 0)
            current = "";
        let current_delay = int(delays[current] || 0);
        if (current == best_tag)
            continue;
        if (current_delay > 0 && current_delay <= best_delay + tolerance)
            continue;
        urltest_step = "apply:" + name;
        let balancer_tag = section_balancer_tag(name);
        let has_balancer = false;
        for (let balancer in array_or_empty(object_or_empty(config.routing).balancers)) {
            if (as_string(object_or_empty(balancer).tag || "") == balancer_tag)
                has_balancer = true;
        }
        if (has_balancer) {
            if (override_balancer_tag(balancer_tag, best_tag, false)) {
                urltest_chosen[name] = best_tag;
                log_message("Xray URLTest: " + name + " -> " + best_tag + " (" + as_string(best_delay) + "ms)", "info");
                continue;
            }
            log_message("Xray URLTest balancer switch failed for " + name + "; updating rules", "warn");
            apply_selected_tag_to_config(config, name, best_tag);
            if (replace_routing_live(config)) {
                urltest_chosen[name] = best_tag;
                log_message("Xray URLTest: " + name + " -> " + best_tag + " (" + as_string(best_delay) + "ms)", "info");
                continue;
            }
            log_message("Xray URLTest routing API failed for " + name + "; reloading", "warn");
            changed = true;
            continue;
        }
        apply_selected_tag_to_config(config, name, best_tag);
        changed = true;
        log_message("Xray URLTest: " + name + " -> " + best_tag + " (" + as_string(best_delay) + "ms)", "info");
    }
    urltest_step = "groups";
    probe_hidden_urltest_member_delays(delays);
    urltest_step = "write";
    write_latency_delays(delays);
    if (!changed)
        return 0;
    if (!write_file(xray_constants.XRAY_CONFIG, sprintf("%J\n", config)))
        return 1;
    urltest_step = "validate";
    let check = check_config(xray_constants.XRAY_CONFIG);
    if (check.status != 0) {
        log_message("Xray URLTest skipped invalid config: " + check.reason, "warn");
        return 1;
    }
    urltest_step = "reload";
    return reload_runtime();
}

function urltest_worker() {
    if (!engine.is_xray_primary())
        return 0;
    command_status("sleep 8");
    while (engine.is_xray_primary() && process_running()) {
        urltest_step = "tick";
        try {
            urltest_tick();
        }
        catch (e) {
            log_message("Xray URLTest worker at " + urltest_step + ": " + e, "warn");
        }
        let wait_seconds = 180;
        for (let section in uci_core.section_objects("forkop", "section")) {
            section = object_or_empty(section);
            if (as_string(section.enabled || "1") == "0")
                continue;
            if (!section_is_connection(section))
                continue;
            if (section_core_name(section) != "xray")
                continue;
            let urltest_id = urltest_first_id(section);
            if (urltest_id != "") {
                let interval = 180;
                let raw_interval = as_string(section.urltest_check_interval || "");
                if (uci_core.available() && urltest_id != "urltest") {
                    try {
                        let child = object_or_empty(uci_core.get_all("forkop", urltest_id));
                        let child_interval = as_string(child.check_interval || child.urltest_check_interval || "");
                        if (child_interval != "")
                            raw_interval = child_interval;
                    }
                    catch (e) {
                    }
                }
                if (raw_interval != "")
                    interval = duration_to_seconds(raw_interval, 180);
                if (interval < wait_seconds)
                    wait_seconds = interval;
            }
        }
        if (wait_seconds < 15)
            wait_seconds = 15;
        command_status("sleep " + as_string(wait_seconds));
    }
    return 0;
}

function home_access_rule_inbound(rule, tag) {
    for (let item in array_or_empty(object_or_empty(rule).inboundTag))
        if (as_string(item) == tag)
            return true;
    return false;
}

function home_access_reverse_outbound(config, domain) {
    if (domain == "")
        return null;
    for (let outbound in array_or_empty(object_or_empty(config).outbounds)) {
        outbound = object_or_empty(outbound);
        let reverse = object_or_empty(object_or_empty(outbound.settings).reverse);
        if (as_string(reverse.tag || "") == domain)
            return outbound;
    }
    return null;
}

function home_access_status_json() {
    let running = process_running();
    let by_tag = {};
    if (running) {
        let parsed = parse_json_object(xray_api_output("statsquery"));
        by_tag = outbound_traffic_map(parsed);
    }
    let config = parse_json_object(read_file(xray_constants.XRAY_CONFIG));
    let rules = array_or_empty(object_or_empty(config.routing).rules);
    let rows = [];
    if (uci_core.available()) {
        for (let section in uci_core.section_objects("forkop", "section")) {
            section = object_or_empty(section);
            let enabled = section.enabled == null ? "1" : as_string(section.enabled);
            if (enabled == "0")
                continue;
            if (as_string(section.action || "") != "home_access")
                continue;
            let name = as_string(section[".name"] || "");
            let domain = trim(as_string(section.home_access_domain || ""));
            let exit_mode = lc(trim(as_string(section.home_access_exit || "all"))) == "all" ? "all" : "lan";
            let outbound = home_access_reverse_outbound(config, domain);
            let tunnel_tag = outbound == null ? "" : as_string(outbound.tag || "");
            let routed = false;
            if (domain != "") {
                for (let rule in rules) {
                    rule = object_or_empty(rule);
                    if (home_access_rule_inbound(rule, domain))
                        routed = true;
                }
            }
            let state = "bad";
            if (!running)
                state = "down";
            else if (tunnel_tag != "" && routed) {
                let item = object_or_empty(by_tag[tunnel_tag]);
                let bytes = int(item.uplink || 0) + int(item.downlink || 0);
                state = bytes > 0 ? "up" : "wait";
            }
            push(rows, {
                name: name,
                domain: domain,
                exit: exit_mode,
                state: state,
                tunnel: tunnel_tag
            });
        }
    }
    write_json({ success: true, sections: rows });
    return 0;
}

function show_version() {
    print(xray_version(), "\n");
    return 0;
}

let mode = ARGV[0] || "";

if (mode == "init-config")
    init_config();
else if (mode == "start-runtime")
    exit(start_runtime());
else if (mode == "stop-runtime")
    exit(stop_runtime());
else if (mode == "reload-runtime")
    exit(reload_runtime(ARGV[1]));
else if (mode == "status")
    exit(status_json());
else if (mode == "running")
    exit(process_running() ? 0 : 1);
else if (mode == "check")
    exit(check_json());
else if (mode == "installed")
    exit(xray_installed() ? 0 : 1);
else if (mode == "version")
    exit(show_version());
else if (mode == "version-from-output") {
    print(parse_xray_version(fs.readfile("/dev/stdin") || ""), "\n");
}
else if (mode == "write-version-state")
    exit(write_version_state(ARGV[1] || "") ? 0 : 1);
else if (mode == "read-version-state")
    print(trim(read_file(xray_constants.XRAY_VERSION_STATE_FILE)), "\n");
else if (mode == "show-config")
    exit(show_config());
else if (mode == "ports")
    write_json(read_ports());
else if (mode == "stats")
    exit(stats_json());
else if (mode == "connections")
    exit(connections_json());
else if (mode == "nodes")
    exit(nodes_json());
else if (mode == "latency-test")
    exit(latency_test_json(ARGV[1] || "", ARGV[2] || "", ARGV[3] || "", ARGV[4] || ""));
else if (mode == "proxy-latency")
    exit(proxy_latency_json(ARGV[1] || "", ARGV[2] || ""));
else if (mode == "group-latency")
    exit(group_latency_json(ARGV[1] || "", ARGV[2] || ""));
else if (mode == "urltest-worker")
    exit(urltest_worker());
else if (mode == "select-outbound")
    exit(select_outbound_json(ARGV[1] || "", ARGV[2] || ""));
else if (mode == "restart-outbound")
    exit(restart_outbound_json(ARGV[1] || ""));
else if (mode == "set-section-outbounds")
    exit(set_section_outbounds_json(ARGV[1] || "", ARGV[2] || ""));
else if (mode == "stopped-outbounds")
    exit(stopped_outbounds_json());
else if (mode == "home-access")
    exit(home_access_status_json());
else if (mode == "close-connection")
    exit(close_connection_json(ARGV[1] || ""));
else if (mode == "close-all-connections")
    exit(close_all_connections_json());
else if (mode == "parse-observatory")
    write_json(parse_observatory_body(read_file(ARGV[1] || "")));
else if (mode == "parse-balancer")
    write_json({ selected: parse_balancer_selection(read_file(ARGV[1] || "")) });
else if (mode == "needed")
    exit(xray_needed() ? 0 : 1);
else {
    warn("Usage: xray/runtime.uc <init-config|start-runtime|stop-runtime|status|running|check|...> ...\n");
    exit(1);
}
