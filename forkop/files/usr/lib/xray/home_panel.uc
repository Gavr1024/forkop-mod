#!/usr/bin/env ucode

let fs = require("fs");

function as_string(value) {
    return value == null ? "" : "" + value;
}

function trim(value) {
    return replace(as_string(value), /^[ \t\r\n]+|[ \t\r\n]+$/g, "");
}

function lower(value) {
    return replace(trim(value), /[A-Z]/g, function(ch) {
        return chr(ord(ch) + 32);
    });
}

function shell_quote(value) {
    return "'" + replace(as_string(value), /'/g, "'\\''") + "'";
}

function write_json(value) {
    print(sprintf("%J\n", value));
}

let setup_mode = false;

function fail(message) {
    write_json({ success: false, message: message });
    exit(setup_mode ? 0 : 1);
}

function error_text(e) {
    if (type(e) == "string")
        return e;
    if (type(e) == "object" && e.message != null)
        return trim(e.message);
    return as_string(e);
}

function urlencode(value) {
    let text = as_string(value);
    let out = "";
    for (let i = 0; i < length(text); i++) {
        let ch = substr(text, i, 1);
        if (match(ch, /^[A-Za-z0-9._~-]$/))
            out += ch;
        else
            out += sprintf("%%%02X", ord(ch));
    }
    return out;
}

function random_hex(nbytes) {
    let raw = fs.readfile("/dev/urandom", nbytes);
    if (raw == null || length(raw) < nbytes)
        return "";
    let out = "";
    for (let i = 0; i < nbytes; i++)
        out += sprintf("%02x", ord(substr(raw, i, 1)));
    return out;
}

function random_uuid() {
    let value = trim(fs.readfile("/proc/sys/kernel/random/uuid"));
    if (value != "")
        return value;
    return random_hex(4) + "-" + random_hex(2) + "-4" + substr(random_hex(2), 1) + "-a" + substr(random_hex(2), 1) + "-" + random_hex(6);
}

function label_ok(label) {
    let n = length(label);
    if (n < 1 || n > 63)
        return false;
    if (substr(label, 0, 1) == "-" || substr(label, n - 1, 1) == "-")
        return false;
    return match(label, /^[A-Za-z0-9-]+$/) != null;
}

function domain_ok(value) {
    value = trim(value);
    if (value == "" || length(value) > 253 || index(value, "..") >= 0)
        return false;
    let labels = split(value, ".");
    if (length(labels) < 1)
        return false;
    for (let label in labels) {
        if (!label_ok(label))
            return false;
    }
    return true;
}

function token_ok(value) {
    value = trim(value);
    let n = length(value);
    if (n < 16 || n > 256)
        return false;
    return match(value, /^[A-Za-z0-9+/=_-]+$/) != null;
}

function port_ok(value) {
    if (match(as_string(value), /^[0-9]+$/) == null)
        return false;
    let port = int(value);
    return port >= 1 && port <= 65535;
}

let work = "";
let jar = "";
let csrf = "";
let panel_error = "";

function cleanup() {
    if (work != "")
        system("rm -rf " + shell_quote(work) + " >/dev/null 2>&1");
}

function read_body() {
    let data = fs.readfile(work + "/body");
    return data == null ? "" : data;
}

function parse_body() {
    try {
        return json(read_body());
    }
    catch (e) {
        return null;
    }
}

function panel_ok(payload) {
    return type(payload) == "object" && payload.success == true;
}

function curl(method, url, kind, data_path) {
    let cmd = "curl -skS --connect-timeout 5 --max-time 15 -D " + shell_quote(work + "/headers") +
        " -o " + shell_quote(work + "/body") +
        " -w '%{http_code}' -b " + shell_quote(jar) + " -c " + shell_quote(jar);
    if (csrf != "")
        cmd += " -H " + shell_quote("X-CSRF-Token: " + csrf);
    cmd += " -X " + shell_quote(method);
    if (kind == "form")
        cmd += " -H 'Content-Type: application/x-www-form-urlencoded' --data-binary @" + shell_quote(data_path);
    else if (kind == "json")
        cmd += " -H 'Content-Type: application/json' --data-binary @" + shell_quote(data_path);
    else if (kind == "setting")
        cmd += " --data-urlencode " + shell_quote("xraySetting@" + data_path);
    cmd += " " + shell_quote(url);
    let fd = fs.popen(cmd + " 2>" + shell_quote(work + "/curl.err"), "r");
    if (!fd)
        return "";
    let code = fd.read("all");
    fd.close();
    return trim(code);
}

function extract_csrf(raw) {
    let payload = null;
    try {
        payload = json(raw);
    }
    catch (e) {
        payload = null;
    }
    if (type(payload) == "object" && type(payload.obj) == "string" && token_ok(payload.obj))
        return trim(payload.obj);
    let found = match(raw, /name=["']csrf-token["'][^>]*content=["']([^"']+)/i);
    if (!found)
        found = match(raw, /content=["']([^"']+)["'][^>]*name=["']csrf-token["']/i);
    if (found && token_ok(found[1]))
        return found[1];
    return "";
}

function parse_json(value) {
    if (type(value) != "string")
        return value;
    let text = trim(value);
    if (text == "" || (substr(text, 0, 1) != "{" && substr(text, 0, 1) != "["))
        return null;
    try {
        return json(text);
    }
    catch (e) {
        return null;
    }
}

function as_object(value) {
    if (type(value) == "object")
        return value;
    let parsed = parse_json(value);
    return type(parsed) == "object" ? parsed : null;
}

function as_list(value) {
    if (type(value) == "array")
        return value;
    let parsed = parse_json(value);
    if (type(parsed) == "array")
        return parsed;
    if (type(value) == "string" && index(value, ",") >= 0 && substr(trim(value), 0, 1) != "{") {
        let out = [];
        for (let part in split(value, ",")) {
            part = trim(part);
            if (part != "")
                push(out, part);
        }
        return out;
    }
    return [];
}

function obj_list(payload) {
    if (type(payload) != "object")
        return [];
    let obj = payload.obj;
    let parsed = parse_json(obj);
    if (parsed != null)
        obj = parsed;
    if (type(obj) == "array")
        return obj;
    if (type(obj) == "object") {
        if (type(obj.inbounds) == "array")
            return obj.inbounds;
        parsed = parse_json(obj.inbounds);
        if (type(parsed) == "array")
            return parsed;
        if (type(obj.list) == "array")
            return obj.list;
    }
    return [];
}

function login(panel, user, pass, otp) {
    let code = curl("GET", panel + "/", "", "");
    if (code == "" || code == "000") {
        cleanup();
        fail("Роутер не открыл панель. Адрес должен открываться с роутера, не только с компьютера. Проверьте IP, порт и секретный путь.");
    }
    csrf = extract_csrf(read_body());
    if (csrf == "") {
        curl("GET", panel + "/csrf-token", "", "");
        csrf = extract_csrf(read_body());
    }
    if (otp == "") {
        curl("POST", panel + "/getTwoFactorEnable", "", "");
        let factor = parse_body();
        if (!panel_ok(factor)) {
            curl("GET", panel + "/getTwoFactorEnable", "", "");
            factor = parse_body();
        }
        if (panel_ok(factor)) {
            let obj = factor.obj;
            if (obj == true || obj == 1 || as_string(obj) == "true") {
                cleanup();
                fail("Панель просит код из приложения. Введите его в поле и нажмите кнопку ещё раз.");
            }
        }
    }
    let fields = { username: user, password: pass };
    if (otp != "")
        fields.twoFactorCode = otp;
    fs.writefile(work + "/login.json", sprintf("%J", fields));
    let form = "username=" + urlencode(user) + "&password=" + urlencode(pass);
    if (otp != "")
        form += "&twoFactorCode=" + urlencode(otp);
    fs.writefile(work + "/login.form", form);
    code = curl("POST", panel + "/login", "form", work + "/login.form");
    if (!panel_ok(parse_body()))
        code = curl("POST", panel + "/login", "json", work + "/login.json");
    if (!panel_ok(parse_body())) {
        let payload = parse_body();
        let reason = type(payload) == "object" ? as_string(payload.msg) : "";
        if (reason == "")
            reason = "панель не пустила";
        cleanup();
        fail("Не удалось войти в панель: " + reason + ". Адрес должен быть тем же, что в браузере, вместе с секретным путём.");
    }
    curl("GET", panel + "/csrf-token", "", "");
    let fresh = extract_csrf(read_body());
    if (fresh != "")
        csrf = fresh;
}

function api_get(panel, paths) {
    for (let path in paths) {
        curl("GET", panel + path, "", "");
        if (panel_ok(parse_body()))
            return parse_body();
        curl("POST", panel + path, "", "");
        if (panel_ok(parse_body()))
            return parse_body();
    }
    remember_error();
    return null;
}

function remember_error() {
    let payload = parse_body();
    if (type(payload) == "object" && trim(payload.msg) != "")
        panel_error = trim(payload.msg);
}

function api_post_json(panel, paths, value) {
    fs.writefile(work + "/post.json", sprintf("%J", value));
    for (let path in paths) {
        curl("POST", panel + path, "json", work + "/post.json");
        if (panel_ok(parse_body()))
            return true;
        remember_error();
    }
    return false;
}

function first_string(obj, names) {
    if (type(obj) != "object")
        return "";
    for (let name in names) {
        let value = trim(obj[name]);
        if (value != "")
            return value;
    }
    return "";
}

function scan_names(panel, host) {
    fs.writefile(work + "/scan.json", sprintf("%J", { target: host + ":443" }));
    fs.writefile(work + "/scan.form", "target=" + urlencode(host + ":443"));
    let paths = [
        "/panel/api/server/scanRealityTarget",
        "/panel/server/scanRealityTarget"
    ];
    for (let path in paths) {
        curl("POST", panel + path, "form", work + "/scan.form");
        let payload = parse_body();
        if (!panel_ok(payload)) {
            curl("POST", panel + path, "json", work + "/scan.json");
            payload = parse_body();
        }
        if (!panel_ok(payload))
            continue;
        let obj = as_object(payload.obj) || {};
        let list = as_list(obj.serverNames);
        if (length(list) == 0)
            list = as_list(obj.names);
        let kept = [];
        let base_parts = split(host, ".");
        let base = length(base_parts) >= 2 ? base_parts[length(base_parts) - 2] + "." + base_parts[length(base_parts) - 1] : host;
        for (let item in list) {
            let name = lower(item);
            if (name == "" || index(name, "*") >= 0)
                continue;
            if (name != base && substr(name, -length(base) - 1) != "." + base)
                continue;
            let seen = false;
            for (let have in kept)
                if (have == name)
                    seen = true;
            if (!seen)
                push(kept, name);
        }
        if (length(kept) > 0) {
            let has_host = false;
            for (let name in kept)
                if (name == host)
                    has_host = true;
            if (!has_host)
                unshift(kept, host);
            return kept;
        }
    }
    return [ host ];
}

function vless_is_x25519_native(value) {
    value = trim(value);
    if (index(lower(value), "mlkem768x25519plus.native.") != 0)
        return false;
    if (index(value, ".xorpub.") >= 0 || index(value, ".random.") >= 0)
        return false;
    let parts = split(value, ".");
    if (length(parts) != 4)
        return false;
    let tail = length(parts[3]);
    return tail >= 40 && tail <= 48;
}

function pick_vless_enc(payload) {
    let raw = payload ? payload.obj : null;
    let obj = as_object(raw) || {};
    let auths = as_list(obj.auths);
    if (length(auths) == 0)
        auths = as_list(raw);
    if (length(auths) == 0 && trim(obj.decryption) != "" && trim(obj.encryption) != "")
        auths = [ obj ];
    let best = null;
    let best_score = 0;
    for (let auth in auths) {
        if (type(auth) != "object")
            continue;
        let decryption = trim(auth.decryption);
        let encryption = trim(auth.encryption);
        if (!vless_is_x25519_native(decryption) || !vless_is_x25519_native(encryption))
            continue;
        let label = lower(auth.label);
        let id = lower(auth.id);
        if (index(id, "mlkem") >= 0 || index(label, "mlkem") >= 0 || index(label, "ml-kem") >= 0)
            continue;
        let score = 1;
        if (id == "x25519" || index(label, "x25519") >= 0 || index(label, "not post") >= 0)
            score = 3;
        if (score > best_score) {
            best_score = score;
            best = { decryption: decryption, encryption: encryption };
        }
    }
    return best;
}

function key_material(panel) {
    let xray = api_get(panel, [
        "/panel/api/server/getNewX25519Cert",
        "/panel/server/getNewX25519Cert"
    ]);
    let enc = pick_vless_enc(api_get(panel, [
        "/panel/api/server/getNewVlessEnc",
        "/panel/server/getNewVlessEnc"
    ]));
    let xobj = xray ? as_object(xray.obj) || {} : {};
    let priv = first_string(xobj, [ "privateKey", "private", "key" ]);
    let pub = first_string(xobj, [ "publicKey", "public", "password" ]);
    if (priv == "" || pub == "") {
        cleanup();
        fail("Панель не выдала ключ Reality. Нужна 3x-ui, где в Reality есть новый ключ.");
    }
    if (enc == null) {
        cleanup();
        let reason = panel_error != "" ? " " + panel_error : "";
        fail("Панель не отдала ключ X25519 (native) для «Расшифрования» и «Шифрования». Поля mldsa65 не заполняйте." + reason);
    }
    return {
        privateKey: priv,
        publicKey: pub,
        decryption: enc.decryption,
        encryption: enc.encryption
    };
}

function private_ranges() {
    return [
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "169.254.0.0/16",
        "fc00::/7",
        "fe80::/10"
    ];
}

function build_inbound(remark, port, reverse_tag, keys, names, spider, short_ids, password, subid) {
    let person = {
        id: random_uuid(),
        security: "",
        password: password,
        flow: "",
        email: remark,
        limitIp: 0,
        totalGB: 0,
        expiryTime: 0,
        enable: true,
        tgId: 0,
        subId: subid,
        comment: "",
        reset: 0
    };
    if (reverse_tag != "")
        person.reverse = { tag: reverse_tag };
    let stream = {
        network: "xhttp",
        security: "reality",
        xhttpSettings: {
            path: "/",
            host: "",
            mode: "stream-up",
            extra: {
                xPaddingBytes: "100-1000",
                noGRPCHeader: false,
                scMaxEachPostBytes: "1000000",
                scMinPostsIntervalMs: "30",
                xmux: {
                    maxConnections: 3,
                    cMaxReuseTimes: 0,
                    hMaxRequestTimes: "600-900",
                    hMaxReusableSecs: "1800-3000",
                    hKeepAlivePeriod: 0
                }
            }
        },
        realitySettings: {
            show: false,
            xver: 0,
            target: "",
            dest: "",
            serverNames: names,
            privateKey: keys.privateKey,
            shortIds: short_ids,
            settings: {
                publicKey: keys.publicKey,
                fingerprint: "chrome",
                serverName: "",
                spiderX: spider
            }
        }
    };
    return {
        inbound: {
            remark: remark,
            enable: true,
            expiryTime: 0,
            listen: "0.0.0.0",
            port: int(port),
            protocol: "vless",
            settings: sprintf("%J", {
                clients: [ person ],
                decryption: keys.decryption,
                encryption: keys.encryption
            }),
            streamSettings: sprintf("%J", stream),
            sniffing: sprintf("%J", {
                enabled: true,
                destOverride: [ "http", "tls", "quic" ],
                metadataOnly: false,
                routeOnly: true
            })
        },
        client: person.id
    };
}

function with_target(built, target) {
    let stream = as_object(built.inbound.streamSettings);
    stream.realitySettings.target = target;
    stream.realitySettings.dest = target;
    built.inbound.streamSettings = sprintf("%J", stream);
    return built;
}

function find_remark(list, remark) {
    for (let item in list)
        if (type(item) == "object" && as_string(item.remark) == remark)
            return item;
    return null;
}

function client_of(item) {
    let person = person_of(item);
    return as_string(person.id);
}

function person_of(item) {
    if (type(item) != "object")
        return {};
    let settings = as_object(item.settings) || {};
    let clients = as_list(settings.clients);
    if (length(clients) == 0 || type(clients[0]) != "object")
        return {};
    return clients[0];
}

function reverse_tag_of(person) {
    if (type(person) != "object")
        return "";
    let reverse = as_object(person.reverse) || person.reverse;
    if (type(reverse) != "object")
        return "";
    return trim(reverse.tag);
}

function link_fields(item) {
    let empty = {
        ready: false,
        client: "",
        password: "",
        pbk: "",
        sid: "",
        sni: "",
        names: [],
        spx: "/",
        pqv: "",
        encryption: "",
        network: "",
        reverse: ""
    };
    if (type(item) != "object")
        return empty;
    let stream = as_object(item.streamSettings) || {};
    let reality = as_object(stream.realitySettings) || {};
    let nested = as_object(reality.settings) || {};
    let shorts = as_list(reality.shortIds);
    let names = as_list(reality.serverNames);
    let person = person_of(item);
    let sid = length(shorts) > 0 ? trim(shorts[0]) : "";
    empty.client = trim(person.id);
    empty.password = trim(person.password);
    empty.pbk = trim(nested.publicKey);
    empty.sid = sid;
    empty.sni = length(names) > 0 ? trim(names[0]) : "";
    empty.names = names;
    if (trim(nested.spiderX) != "")
        empty.spx = trim(nested.spiderX);
    empty.pqv = trim(nested.mldsa65Verify);
    empty.encryption = trim((as_object(item.settings) || {}).encryption);
    empty.network = trim(stream.network);
    empty.reverse = reverse_tag_of(person);
    empty.ready = trim(reality.privateKey) != "" && empty.client != "" && empty.network == "xhttp" && empty.pbk != "" && sid != "";
    return empty;
}

function choose_sni(names, reality) {
    for (let name in names)
        if (lower(name) == reality)
            return reality;
    if (length(names) > 0 && trim(names[0]) != "")
        return trim(names[0]);
    return reality;
}

function inbound_needs_write(old, port, reverse_tag, reality) {
    if (type(old) != "object")
        return true;
    if (int(old.port) != int(port))
        return true;
    let fields = link_fields(old);
    if (!fields.ready || fields.password == "")
        return true;
    let settings_obj = as_object(old.settings) || {};
    if (!vless_is_x25519_native(settings_obj.decryption) || !vless_is_x25519_native(settings_obj.encryption))
        return true;
    let stream = as_object(old.streamSettings) || {};
    let reality_settings = as_object(stream.realitySettings) || {};
    if (reverse_tag != "" && fields.reverse != reverse_tag)
        return true;
    reality = lower(reality);
    if (reality != "") {
        let target = lower(reality_settings.target || reality_settings.dest || "");
        target = split(split(target, "/")[0], ":")[0];
        if (target != "" && target != reality)
            return true;
    }
    return false;
}

function tag_of(item, port) {
    let tag = trim(item.tag);
    if (tag != "")
        return tag;
    return "inbound-" + port;
}

function share_link(client, host, port, keys, sni, sid, spider) {
    if (index(host, ":") >= 0 && substr(host, 0, 1) != "[")
        host = "[" + host + "]";
    let extra = sprintf("%J", {
        xmux: {
            maxConnections: 3,
            cMaxReuseTimes: 0,
            hMaxRequestTimes: "600-900",
            hMaxReusableSecs: "1800-3000",
            hKeepAlivePeriod: 0
        }
    });
    let query = [
        "encryption=" + urlencode(keys.encryption || "none"),
        "security=reality",
        "pbk=" + urlencode(keys.publicKey),
        "fp=chrome",
        "sni=" + urlencode(sni),
        "sid=" + urlencode(sid),
        "spx=" + urlencode(spider),
        "type=xhttp",
        "mode=stream-up",
        "path=" + urlencode("/"),
        "extra=" + urlencode(extra)
    ];
    return "vless://" + client + "@" + host + ":" + port + "?" + join("&", query);
}

function rule_inbound_tags(rule) {
    let tags = as_list(rule.inboundTag);
    if (length(tags) == 0 && trim(rule.inboundTag) != "")
        return [ trim(rule.inboundTag) ];
    return tags;
}

function our_phone_rule(rule, phone_tag, channel) {
    if (type(rule) != "object")
        return false;
    if (rule.domain != null || rule.port != null || rule.source != null)
        return false;
    let tags = rule_inbound_tags(rule);
    if (length(tags) != 1 || as_string(tags[0]) != phone_tag)
        return false;
    return as_string(rule.outboundTag) == channel;
}

function route_phone(panel, channel, phone_tag, exit_mode) {
    let payload = api_get(panel, [ "/panel/api/xray/", "/panel/xray/" ]);
    if (payload == null) {
        cleanup();
        fail("Подключения созданы, но шаблон Xray не прочитан. Откройте панель и проверьте правило вручную.");
    }
    let setting = payload.obj;
    setting = as_object(setting) || setting;
    if (type(setting) == "object" && setting.xraySetting != null)
        setting = as_object(setting.xraySetting) || setting.xraySetting;
    if (type(setting) != "object") {
        cleanup();
        fail("Шаблон Xray панели не разобран. Подключения оставлены.");
    }
    if (type(setting.reverse) == "object" && setting.reverse.portals != null)
        delete setting.reverse;
    if (type(setting.routing) != "object")
        setting.routing = {};
    let rules = setting.routing.rules;
    let parsed_rules = parse_json(rules);
    if (type(parsed_rules) == "array")
        rules = parsed_rules;
    if (type(rules) != "array")
        rules = [];
    let kept = [];
    for (let rule in rules) {
        if (our_phone_rule(rule, phone_tag, channel))
            continue;
        push(kept, rule);
    }
    let rule = {
        type: "field",
        inboundTag: [ phone_tag ],
        outboundTag: channel
    };
    if (exit_mode != "all")
        rule.ip = private_ranges();
    unshift(kept, rule);
    setting.routing.rules = kept;
    if (type(setting.outbounds) != "array")
        setting.outbounds = [];
    let has_direct = false;
    for (let item in setting.outbounds)
        if (type(item) == "object" && item.protocol == "freedom")
            has_direct = true;
    if (!has_direct)
        push(setting.outbounds, { protocol: "freedom", tag: "direct" });
    fs.writefile(work + "/template.json", sprintf("%J", setting));
    let saved = false;
    for (let path in [ "/panel/api/xray/update", "/panel/xray/update" ]) {
        curl("POST", panel + path, "setting", work + "/template.json");
        if (panel_ok(parse_body())) {
            saved = true;
            break;
        }
    }
    if (!saved) {
        cleanup();
        fail("Подключения созданы, но правило маршрута не сохранилось. В панели его можно поставить вручную.");
    }
}

function panel_host(url) {
    let host = lower(url);
    host = replace(host, /^[a-z][a-z0-9+.-]*:\/\//, "");
    host = split(host, "/")[0];
    host = split(host, "?")[0];
    if (substr(host, 0, 1) == "[") {
        let end = index(host, "]");
        if (end > 1)
            return substr(host, 1, end - 1);
    }
    if (match(host, /:[0-9]+$/) && index(host, ":") == rindex(host, ":"))
        return substr(host, 0, rindex(host, ":"));
    return host;
}

function panel_listen_port(url) {
    let raw = lower(url);
    let scheme = match(raw, /^http:\/\//) != null ? "http" : "https";
    let host = replace(raw, /^[a-z][a-z0-9+.-]*:\/\//, "");
    host = split(host, "/")[0];
    host = split(host, "?")[0];
    let port = "";
    let bracket = match(host, /^\[.*\]:([0-9]+)$/);
    if (bracket)
        port = bracket[1];
    else if (substr(host, 0, 1) != "[") {
        let plain = match(host, /:([0-9]+)$/);
        if (plain && index(host, ":") == rindex(host, ":"))
            port = plain[1];
    }
    if (!port_ok(port))
        port = scheme == "http" ? "80" : "443";
    return port;
}

function setup(request) {
    if (type(request) != "object")
        fail("Пустой запрос.");
    let panel = trim(request.panel);
    panel = replace(panel, /\/+$/, "");
    if (match(panel, /^https?:\/\//) == null)
        fail("Адрес панели должен начинаться с http:// или https://.");
    let user = trim(request.user);
    let pass = as_string(request.pass);
    if (user == "" || pass == "")
        fail("Нужны имя и пароль панели.");
    let channel = trim(request.channel || "home.lan");
    if (!domain_ok(channel))
        fail("Имя канала должно быть похоже на home.lan.");
    let reality = lower(request.reality);
    reality = replace(reality, /^https?:\/\//, "");
    reality = split(split(reality, "/")[0], ":")[0];
    if (!domain_ok(reality))
        fail("Домен Reality пустой или неверный.");
    let router_port = trim(request.router_port || "443");
    let phone_port = trim(request.phone_port || "8443");
    if (!port_ok(router_port) || !port_ok(phone_port))
        fail("Порты должны быть от 1 до 65535.");
    if (router_port == phone_port)
        fail("У роутера и телефона должны быть разные порты.");
    let listen = panel_listen_port(panel);
    if (int(router_port) == int(listen) || int(phone_port) == int(listen))
        fail("Этот порт занят панелью. Выберите другой, иначе панель может перестать открываться.");
    let exit_mode = lower(request.exit || "all") == "all" ? "all" : "lan";
    let public_host = trim(request.host);
    if (public_host == "")
        public_host = panel;
    public_host = panel_host(public_host);
    if (public_host == "")
        fail("Не удалось понять адрес, который увидит телефон.");

    work = "/tmp/forkop-panel-" + random_hex(6);
    system("mkdir -p " + shell_quote(work));
    jar = work + "/cookies";
    login(panel, user, pass, trim(request.otp));
    let list_payload = api_get(panel, [ "/panel/api/inbounds/list", "/panel/inbound/list" ]);
    if (list_payload == null) {
        cleanup();
        fail("Вход есть, но список подключений не прочитан. Ничего больше не изменено.");
    }
    let existing = obj_list(list_payload);
    let specs = [
        [ "forkop-home-router", router_port, channel ],
        [ "forkop-home-phone", phone_port, "" ]
    ];
    let pending = [];
    for (let spec in specs) {
        if (inbound_needs_write(find_remark(existing, spec[0]), spec[1], spec[2], reality))
            push(pending, spec);
    }
    let names = [ reality ];
    let target = reality + ":443";
    let spider = "/" + random_hex(4);
    let short_ids = [ random_hex(4), random_hex(8) ];
    if (length(pending) > 0) {
        let keys = key_material(panel);
        names = scan_names(panel, reality);
        for (let spec in pending) {
            let remark = spec[0];
            let port = spec[1];
            let reverse_tag = spec[2];
            let old = find_remark(existing, remark);
            let built = with_target(build_inbound(
                remark, port, reverse_tag, keys, names, spider, short_ids,
                random_hex(9), random_hex(8)
            ), target);
            let ok = false;
            if (old == null) {
                ok = api_post_json(panel, [ "/panel/api/inbounds/add", "/panel/inbound/add" ], built.inbound);
            }
            else if (old.id == null) {
                cleanup();
                fail("Подключение " + remark + " есть в панели, но без номера. Откройте его в панели и сохраните ещё раз.");
            }
            else {
                built.inbound.id = old.id;
                ok = api_post_json(panel, [
                    "/panel/api/inbounds/update/" + old.id,
                    "/panel/inbound/update/" + old.id
                ], built.inbound);
            }
            if (!ok) {
                let reason = panel_error != "" ? " " + panel_error : "";
                cleanup();
                fail("Не удалось записать подключение " + remark + " в панели." + reason);
            }
        }
    }

    let fresh = api_get(panel, [ "/panel/api/inbounds/list", "/panel/inbound/list" ]);
    if (fresh == null) {
        cleanup();
        fail("Подключения записаны, но список панели не прочитан снова.");
    }
    let router_item = find_remark(obj_list(fresh), "forkop-home-router");
    let phone_item = find_remark(obj_list(fresh), "forkop-home-phone");
    if (router_item == null || phone_item == null) {
        cleanup();
        fail("Панель не показала подключения forkop-home-router и forkop-home-phone.");
    }
    let router_fields = link_fields(router_item);
    let phone_fields = link_fields(phone_item);
    if (router_fields.reverse != channel) {
        cleanup();
        fail("У клиента роутера в панели нет метки reverse для канала " + channel + ".");
    }
    if (!router_fields.ready || !phone_fields.ready) {
        cleanup();
        fail("Панель сохранила подключение без ключей Reality. Откройте его в панели и проверьте ссылку.");
    }
    let router_settings = as_object(router_item.settings) || {};
    let phone_settings = as_object(phone_item.settings) || {};
    if (!vless_is_x25519_native(router_settings.decryption) || !vless_is_x25519_native(router_settings.encryption) || !vless_is_x25519_native(phone_settings.decryption) || !vless_is_x25519_native(phone_settings.encryption)) {
        cleanup();
        fail("Подключение записано без ключа X25519 (native). В «Расшифровании» и «Шифровании» должна быть строка с .native., не none. Поля mldsa65 оставьте пустыми.");
    }
    router_fields.sni = choose_sni(router_fields.names, reality);
    phone_fields.sni = choose_sni(phone_fields.names, reality);
    route_phone(panel, channel, tag_of(phone_item, phone_port), exit_mode);
    let router_link = share_link(router_fields.client, public_host, as_string(router_item.port || router_port), { publicKey: router_fields.pbk, encryption: router_fields.encryption || router_settings.encryption }, router_fields.sni, router_fields.sid, router_fields.spx) + "#forkop-home-router";
    let phone_link = share_link(phone_fields.client, public_host, as_string(phone_item.port || phone_port), { publicKey: phone_fields.pbk, encryption: phone_fields.encryption || phone_settings.encryption }, phone_fields.sni, phone_fields.sid, phone_fields.spx) + "#forkop-home-phone";
    cleanup();
    write_json({
        success: true,
        message: exit_mode == "all"
            ? "Панель настроена. Весь трафик телефона пойдёт через роутер. Сохраните секцию. Порты " + router_port + " и " + phone_port + " должны быть открыты на VPS."
            : "Панель настроена. Домашние адреса идут на роутер, остальной интернет телефона выходит с VPS. Сохраните секцию. Порты " + router_port + " и " + phone_port + " должны быть открыты на VPS.",
        router_link: router_link,
        phone_link: phone_link,
        sni: names,
        exit: exit_mode
    });
    exit(0);
}

function try_login(panel, user, pass, otp) {
    let code = curl("GET", panel + "/", "", "");
    if (code == "" || code == "000")
        return false;
    csrf = extract_csrf(read_body());
    if (csrf == "") {
        curl("GET", panel + "/csrf-token", "", "");
        csrf = extract_csrf(read_body());
    }
    if (otp == "") {
        curl("POST", panel + "/getTwoFactorEnable", "", "");
        let factor = parse_body();
        if (!panel_ok(factor)) {
            curl("GET", panel + "/getTwoFactorEnable", "", "");
            factor = parse_body();
        }
        if (panel_ok(factor)) {
            let obj = factor.obj;
            if (obj == true || obj == 1 || as_string(obj) == "true")
                return false;
        }
    }
    let fields = { username: user, password: pass };
    if (otp != "")
        fields.twoFactorCode = otp;
    fs.writefile(work + "/login.json", sprintf("%J", fields));
    let form = "username=" + urlencode(user) + "&password=" + urlencode(pass);
    if (otp != "")
        form += "&twoFactorCode=" + urlencode(otp);
    fs.writefile(work + "/login.form", form);
    curl("POST", panel + "/login", "form", work + "/login.form");
    if (!panel_ok(parse_body()))
        curl("POST", panel + "/login", "json", work + "/login.json");
    if (!panel_ok(parse_body()))
        return false;
    curl("GET", panel + "/csrf-token", "", "");
    let fresh = extract_csrf(read_body());
    if (fresh != "")
        csrf = fresh;
    return true;
}

function selftest() {
    let xkey = "ccccccccccccccccccccccccccccccccccccccccccc";
    let keys = {
        privateKey: "priv",
        publicKey: "pub",
        decryption: "mlkem768x25519plus.native.600s." + xkey,
        encryption: "mlkem768x25519plus.native.0rtt." + xkey
    };
    let names = [ "example.com", "www.example.com" ];
    let built = with_target(build_inbound(
        "forkop-home-router", "443", "home.lan", keys, names, "/abcd", [ "aabbccdd" ], "secret", "sub"
    ), "example.com:443");
    let stream = as_object(built.inbound.streamSettings);
    let settings = as_object(built.inbound.settings);
    let person = settings.clients[0];
    if (stream.network != "xhttp" || stream.realitySettings.target != "example.com:443")
        fail("inbound");
    if (stream.xhttpSettings.mode != "stream-up")
        fail("mode");
    if (stream.xhttpSettings.extra.xmux.maxConnections != 3 || stream.xhttpSettings.extra.xmux.hMaxRequestTimes != "600-900")
        fail("xmux");
    if (stream.xhttpSettings.extra.scMaxEachPostBytes != "1000000")
        fail("xhttp-extra");
    let sniff = as_object(built.inbound.sniffing);
    if (sniff == null || sniff.routeOnly != true || sniff.enabled != true)
        fail("sniff");
    if (person.reverse.tag != "home.lan" || person.password != "secret" || person.flow != "")
        fail("client");
    if (trim(stream.realitySettings.mldsa65Seed) != "" || trim(stream.realitySettings.settings.mldsa65Verify) != "" || stream.realitySettings.settings.spiderX != "/abcd")
        fail("reality");
    if (settings.decryption != keys.decryption || settings.encryption != keys.encryption || settings.fallbacks != null)
        fail("enc");
    let link = share_link(person.id, "203.0.113.1", "8443", keys, "example.com", "aabbccdd", "/abcd");
    if (index(link, "type=xhttp") < 0 || index(link, "mode=stream-up") < 0 || index(link, "extra=") < 0 || index(link, "pqv=") >= 0 || index(link, "encryption=none") >= 0 || index(link, "mlkem768x25519plus") < 0 || index(link, "security=reality") < 0)
        fail("link");
    let seed = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    let client_key = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    let picked = pick_vless_enc({
        obj: {
            auths: [
                { id: "mlkem768", label: "ML-KEM-768, Post-Quantum", decryption: "mlkem768x25519plus.native.600s." + seed, encryption: "mlkem768x25519plus.native.0rtt." + client_key },
                { id: "x25519", label: "X25519 (native)", decryption: keys.decryption, encryption: keys.encryption },
                { id: "x25519xorpub", label: "X25519 (xorpub)", decryption: "mlkem768x25519plus.xorpub.600s." + xkey, encryption: "mlkem768x25519plus.xorpub.0rtt." + xkey }
            ]
        }
    });
    if (picked == null || picked.decryption != keys.decryption)
        fail("pick");
    if (!vless_is_x25519_native(keys.decryption) || vless_is_x25519_native("mlkem768x25519plus.native.600s." + seed) || vless_is_x25519_native("mlkem768x25519plus.xorpub.600s." + xkey))
        fail("shape");
    let listed = obj_list({ success: true, obj: "[{\"remark\":\"forkop-home-phone\"}]" });
    if (length(listed) != 1 || listed[0].remark != "forkop-home-phone")
        fail("list");
    if (!our_phone_rule({ type: "field", inboundTag: "inbound-8443", outboundTag: "home.lan" }, "inbound-8443", "home.lan"))
        fail("rule-string");
    if (our_phone_rule({ type: "field", inboundTag: [ "inbound-8443" ], outboundTag: "home.lan", domain: [ "x" ] }, "inbound-8443", "home.lan"))
        fail("rule-domain");
    let parsed = link_fields({
        port: 443,
        settings: "{\"clients\":[{\"id\":\"abc\",\"password\":\"pw\",\"reverse\":{\"tag\":\"home.lan\"}}]}",
        streamSettings: "{\"network\":\"xhttp\",\"realitySettings\":{\"privateKey\":\"k\",\"shortIds\":[\"aa\"],\"serverNames\":[\"example.com\"],\"settings\":{\"publicKey\":\"pub\",\"spiderX\":\"/abcd\",\"mldsa65Verify\":\"verify\"}}}"
    });
    if (!parsed.ready || parsed.reverse != "home.lan" || parsed.pbk != "pub" || parsed.client != "abc")
        fail("fields");
    if (inbound_needs_write({
        port: 443,
        settings: "{\"clients\":[{\"id\":\"abc\",\"password\":\"pw\",\"reverse\":{\"tag\":\"home.lan\"}}],\"decryption\":\"mlkem768x25519plus.native.600s.ccccccccccccccccccccccccccccccccccccccccccc\",\"encryption\":\"mlkem768x25519plus.native.0rtt.ccccccccccccccccccccccccccccccccccccccccccc\"}",
        streamSettings: "{\"network\":\"xhttp\",\"realitySettings\":{\"privateKey\":\"k\",\"shortIds\":[\"aa\"],\"serverNames\":[\"example.com\"],\"settings\":{\"publicKey\":\"pub\",\"spiderX\":\"/abcd\"}}}"
    }, "443", "home.lan", "example.com"))
        fail("keep");
    if (!inbound_needs_write({
        port: 443,
        settings: "{\"clients\":[{\"id\":\"abc\",\"password\":\"pw\",\"reverse\":{\"tag\":\"home.lan\"}}],\"decryption\":\"none\"}",
        streamSettings: "{\"network\":\"xhttp\",\"realitySettings\":{\"privateKey\":\"k\",\"shortIds\":[\"aa\"],\"serverNames\":[\"example.com\"],\"settings\":{\"publicKey\":\"pub\",\"spiderX\":\"/abcd\"}}}"
    }, "443", "home.lan", "example.com"))
        fail("pq");
    if (!inbound_needs_write({
        port: 443,
        settings: "{\"clients\":[{\"id\":\"abc\",\"password\":\"pw\",\"reverse\":{\"tag\":\"home.lan\"}}],\"decryption\":\"mlkem768x25519plus.native.600s.server.seed\"}",
        streamSettings: "{\"network\":\"xhttp\",\"realitySettings\":{\"privateKey\":\"k\",\"shortIds\":[\"aa\"],\"serverNames\":[\"example.com\"],\"settings\":{\"publicKey\":\"pub\",\"spiderX\":\"/abcd\"}}}"
    }, "443", "home.lan", "example.com"))
        fail("enc-only");
    if (!inbound_needs_write({
        port: 443,
        settings: "{\"clients\":[{\"id\":\"abc\",\"password\":\"pw\",\"reverse\":{\"tag\":\"home.lan\"}}],\"decryption\":\"mlkem768x25519plus.native.600s.server.seed\"}",
        streamSettings: "{\"network\":\"xhttp\",\"realitySettings\":{\"target\":\"other.com:443\",\"privateKey\":\"k\",\"shortIds\":[\"aa\"],\"serverNames\":[\"example.com\"],\"settings\":{\"publicKey\":\"pub\"}}}"
    }, "443", "home.lan", "example.com"))
        fail("target");
    if (!inbound_needs_write({ port: 8443, settings: "{}", streamSettings: "{}" }, "443", "home.lan"))
        fail("rewrite");
    if (!domain_ok("home.lan") || !domain_ok("example.com") || !domain_ok("a"))
        fail("domain");
    if (domain_ok("") || domain_ok(".bad") || domain_ok("bad.") || domain_ok("*.example.com"))
        fail("domain-bad");
    if (panel_host("https://203.0.113.10:2053/secret") != "203.0.113.10" || panel_host("HTTPS://203.0.113.10") != "203.0.113.10" || panel_host("203.0.113.10:8443") != "203.0.113.10" || panel_host("https://[2001:db8::1]:443/x") != "2001:db8::1")
        fail("host");
    if (panel_listen_port("https://203.0.113.10:2053/secret") != "2053" || panel_listen_port("https://203.0.113.10/secret") != "443" || panel_listen_port("http://203.0.113.10") != "80" || panel_listen_port("https://[2001:db8::1]:8443/x") != "8443")
        fail("listen");
    write_json({ success: true, link: link });
    exit(0);
}

let mode = ARGV[0] || "";
if (mode == "selftest")
    selftest();
if (mode == "setup") {
    setup_mode = true;
    let request = null;
    try {
        request = json(ARGV[1] || "");
        setup(request);
    }
    catch (e) {
        write_json({ success: false, message: "Сбой настройки: " + error_text(e) });
        exit(0);
    }
}
fail("Usage: home_panel.uc <setup|selftest>");
