#!/bin/sh
# Настраивает 3x-ui на VPS для «Доступа домой» в Forkop.
# Запускать на VPS, не на роутере. Пароль панели не печатает.
# Достаточно /bin/sh: на VPS часто dash, а не bash.
# Вопросы читаются с терминала, поэтому ссылку можно запустить так:
#   curl -fsSL https://АДРЕС/forkop-3xui-home.sh | sh
set -eu

C_RESET=''
C_BOLD=''
C_DIM=''
C_RED=''
C_GREEN=''
C_YELLOW=''
C_CYAN=''
C_LINK=''

die() {
	printf '%sОшибка.%s %s\n' "$C_RED" "$C_RESET" "$1" >&2
	exit 1
}

reality_domain() {
	local value="$1"
	value="$(printf '%s' "$1" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]')"
	value="${value#http://}"
	value="${value#https://}"
	value="${value%%/*}"
	value="${value%%\?*}"
	value="${value%%:*}"
	printf '%s' "$value"
}

exit_mode_of() {
	local choice
	choice="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
	case "$choice" in
		all|весь|все) printf '%s' all ;;
		home|дом|lan) printf '%s' home ;;
		*) return 1 ;;
	esac
}

if [ "${FORKOP_3XUI_SELFTEST:-}" = "1" ]; then
	[ "$(reality_domain 'https://kastrulka24.ru')" = "kastrulka24.ru" ]
	[ "$(reality_domain 'HTTPS://Kastrulka24.ru/path')" = "kastrulka24.ru" ]
	[ "$(reality_domain 'http://kastrulka24.ru:8443')" = "kastrulka24.ru" ]
	[ "$(reality_domain 'kastrulka24.ru:443')" = "kastrulka24.ru" ]
	[ "$(reality_domain ' www.microsoft.com ')" = "www.microsoft.com" ]
	[ "$(exit_mode_of ' all ')" = all ]
	[ "$(exit_mode_of 'HOME')" = home ]
	if exit_mode_of 'maybe'; then
		exit 1
	fi
	python3 - selftest <<'PY'
import json, re, sys

def domain_ok(value):
    value = (value or "").strip()
    if not value or len(value) > 253:
        return False
    return re.fullmatch(
        r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*",
        value,
    ) is not None

def as_rules(value):
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except json.JSONDecodeError:
            value = None
    return value if isinstance(value, list) else []

def rule_tags(rule):
    raw = rule.get("inboundTag") if isinstance(rule, dict) else None
    if isinstance(raw, list):
        return [str(item) for item in raw]
    if isinstance(raw, str) and raw.strip():
        return [raw.strip()]
    return []

def merge(template, domain, phone_tag, exit_mode):
    if not isinstance(template, dict):
        raise ValueError("template")
    reverse = template.get("reverse")
    if isinstance(reverse, dict) and reverse.get("portals") is not None:
        del template["reverse"]
    routing = template.get("routing")
    if not isinstance(routing, dict):
        routing = {}
        template["routing"] = routing
    rules = as_rules(routing.get("rules"))
    private = [
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "169.254.0.0/16",
        "fc00::/7",
        "fe80::/10",
    ]
    rule = {
        "type": "field",
        "inboundTag": [phone_tag],
        "outboundTag": domain,
    }
    if exit_mode != "all":
        rule["ip"] = private
    def ours(left):
        return (
            isinstance(left, dict)
            and left.get("type") == "field"
            and rule_tags(left) == [phone_tag]
            and left.get("outboundTag") == domain
            and "domain" not in left
            and "port" not in left
            and "source" not in left
        )
    rules = [old for old in rules if not ours(old)]
    rules.insert(0, rule)
    routing["rules"] = rules
    template["routing"] = routing
    outbounds = template.get("outbounds")
    if not isinstance(outbounds, list):
        outbounds = []
        template["outbounds"] = outbounds
    if not any(isinstance(item, dict) and item.get("protocol") == "freedom" for item in outbounds):
        outbounds.append({"protocol": "freedom", "tag": "direct"})
    return template

def unwrap_template(payload):
    obj = payload.get("obj") if isinstance(payload, dict) else None
    if isinstance(obj, str):
        try:
            obj = json.loads(obj)
        except json.JSONDecodeError:
            return None
    if isinstance(obj, dict) and "xraySetting" in obj:
        setting = obj["xraySetting"]
        if isinstance(setting, str):
            setting = json.loads(setting)
        return setting if isinstance(setting, dict) else None
    if isinstance(obj, dict) and (
        "routing" in obj or "outbounds" in obj or "inbounds" in obj
    ):
        return obj
    return None

assert domain_ok("home.lan")
assert not domain_ok("home.lan.")
assert not domain_ok("-bad.lan")

base = {
    "reverse": {"portals": [{"tag": "portal", "domain": "old.lan"}]},
    "routing": {"rules": [{"type": "field", "port": "53", "outboundTag": "direct"}]},
}
merged = merge(json.loads(json.dumps(base)), "home.lan", "inbound-8443", "home")
assert "reverse" not in merged
assert merged["routing"]["rules"][0]["inboundTag"] == ["inbound-8443"]
assert merged["routing"]["rules"][0]["outboundTag"] == "home.lan"
assert "192.168.0.0/16" in merged["routing"]["rules"][0]["ip"]
assert merged["routing"]["rules"][1]["port"] == "53"
assert any(item.get("protocol") == "freedom" for item in merged["outbounds"])
again = merge(merged, "home.lan", "inbound-8443", "home")
assert len(again["routing"]["rules"]) == 2
wide = {
    "outbounds": [{"protocol": "freedom", "tag": "direct"}],
    "routing": {"rules": [
        {"type": "field", "inboundTag": ["inbound-8443"], "outboundTag": "home.lan"},
        {"type": "field", "port": "53", "outboundTag": "direct"},
    ]},
}
fixed = merge(wide, "home.lan", "inbound-8443", "home")
assert len(fixed["routing"]["rules"]) == 2
assert fixed["routing"]["rules"][0]["ip"]
assert fixed["routing"]["rules"][1]["port"] == "53"
kept = merge({"outbounds": [{"protocol": "freedom", "tag": "direct"}], "routing": {"rules": []}}, "home.lan", "inbound-1", "home")
assert len(kept["outbounds"]) == 1
wrapped = {"success": True, "obj": {"xraySetting": json.dumps({"outbounds": []}), "inboundTags": []}}
assert unwrap_template(wrapped) == {"outbounds": []}
opened = merge(json.loads(json.dumps(base)), "home.lan", "inbound-8443", "all")
assert "ip" not in opened["routing"]["rules"][0]
assert "reverse" not in opened
packed = {
    "routing": {"rules": json.dumps([
        {"type": "field", "port": "53", "outboundTag": "direct"},
        {"type": "field", "inboundTag": "inbound-8443", "outboundTag": "home.lan"},
    ])},
}
unpacked = merge(packed, "home.lan", "inbound-8443", "home")
assert len(unpacked["routing"]["rules"]) == 2
assert unpacked["routing"]["rules"][0]["ip"]
assert unpacked["routing"]["rules"][1]["port"] == "53"
broken = merge({"routing": {"rules": "not-json"}}, "home.lan", "inbound-1", "all")
assert len(broken["routing"]["rules"]) == 1
assert "ip" not in broken["routing"]["rules"][0]
print("ok")
PY
	exit 0
fi

if [ -t 1 ] && [ -t 2 ] && [ -z "${NO_COLOR:-}" ]; then
	C_RESET="$(printf '\033[0m')"
	C_BOLD="$(printf '\033[1m')"
	C_DIM="$(printf '\033[2m')"
	C_RED="$(printf '\033[1;31m')"
	C_GREEN="$(printf '\033[1;32m')"
	C_YELLOW="$(printf '\033[1;33m')"
	C_CYAN="$(printf '\033[1;36m')"
	C_LINK="$(printf '\033[1;97;44m')"
fi
export C_RESET C_BOLD C_DIM C_RED C_GREEN C_YELLOW C_CYAN C_LINK

if [ -f /etc/openwrt_release ]; then
	die "Этот скрипт настраивает 3x-ui на VPS. Возьмите forkop-3xui-home.sh из исходников, рядом с install.sh, и запустите его на VPS."
fi

command -v python3 >/dev/null 2>&1 || die "На VPS нужен python3."
command -v curl >/dev/null 2>&1 || die "На VPS нужен curl."

umask 077
workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
jar="$workdir/cookies"
body="$workdir/body"

prompt() {
	local label="$1"
	local default="${2:-}"
	local value
	if [ ! -r /dev/tty ]; then
		die "Нужен терминал. Сохраните файл и запустите: sh forkop-3xui-home.sh"
	fi
	if [ -n "$default" ]; then
		printf '%s>%s %s%s%s %s[%s]%s ' "$C_GREEN" "$C_RESET" "$C_CYAN" "$label" "$C_RESET" "$C_DIM" "$default" "$C_RESET" >&2
	else
		printf '%s>%s %s%s%s ' "$C_GREEN" "$C_RESET" "$C_CYAN" "$label" "$C_RESET" >&2
	fi
	IFS= read -r value </dev/tty || die "Ввод прерван."
	if [ -z "$value" ]; then
		value="$default"
	fi
	printf '%s' "$value"
}

prompt_secret() {
	local value saved
	if [ ! -r /dev/tty ]; then
		die "Нужен терминал. Сохраните файл и запустите: sh forkop-3xui-home.sh"
	fi
	printf '%s>%s %s%s%s ' "$C_GREEN" "$C_RESET" "$C_CYAN" "$1" "$C_RESET" >&2
	if [ -n "${BASH_VERSION:-}" ]; then
		IFS= read -r -s value </dev/tty || die "Ввод прерван."
	else
		saved="$(stty -g </dev/tty 2>/dev/null || true)"
		stty -echo </dev/tty 2>/dev/null || true
		IFS= read -r value </dev/tty || {
			[ -n "$saved" ] && stty $saved </dev/tty 2>/dev/null || stty echo </dev/tty 2>/dev/null || true
			printf '\n' >&2
			die "Ввод прерван."
		}
		[ -n "$saved" ] && stty $saved </dev/tty 2>/dev/null || stty echo </dev/tty 2>/dev/null || true
	fi
	printf '\n' >&2
	[ -n "$value" ] || die "Пароль панели пустой."
	printf '%s' "$value"
}

printf '\n%sДоступ домой%s\n' "$C_GREEN" "$C_RESET" >&2
printf '%sСкрипт настраивает 3x-ui на этом VPS. Пароль панели на экран не выводится.%s\n\n' "$C_DIM" "$C_RESET" >&2

panel="$(prompt "Адрес панели, например https://203.0.113.10:2053/secret")"
panel="${panel%/}"
case "$panel" in
	http://*|https://*) ;;
	*) die "Адрес панели должен начинаться с http:// или https://." ;;
esac
user="$(prompt "Имя пользователя панели")"
[ -n "$user" ] || die "Имя пользователя панели пустое."
pass="$(prompt_secret "Пароль панели")"
channel="$(prompt "Имя канала" "home.lan")"
public_host="$(prompt "IP-адрес или домен VPS. Enter — из адреса панели" "")"
router_port="$(prompt "Порт подключения роутера" "443")"
phone_port="$(prompt "Порт подключения телефона" "8443")"
reality_host="$(prompt "Домен для Reality, например kastrulka24.ru" "www.microsoft.com")"
reality_host="$(reality_domain "$reality_host")"
[ -n "$reality_host" ] || die "Домен Reality пустой."
exit_choice="$(prompt "Куда пускать телефон: all — весь трафик через роутер, home — только домашние адреса" "all")"
exit_mode="$(exit_mode_of "$exit_choice")" || die "Напишите all или home. Ничего не изменено."

if [ -z "$public_host" ]; then
	public_host="$panel"
fi
public_host="${public_host#*://}"
public_host="${public_host%%/*}"
public_host="${public_host%%\?*}"
case "$public_host" in
	\[*\]:*)
		public_host="${public_host#\[}"
		public_host="${public_host%%\]:*}"
		;;
	\[*\])
		public_host="${public_host#\[}"
		public_host="${public_host%\]}"
		;;
	*:*)
		case "${public_host##*:}" in
			''|*[!0-9]*) ;;
			*)
				case "$public_host" in
					*:*:*) ;;
					*) public_host="${public_host%:*}" ;;
				esac
				;;
		esac
		;;
esac
[ -n "$public_host" ] || die "Не удалось понять IP-адрес или домен VPS."

python3 - domain "$channel" <<'PY' >/dev/null || die "Имя канала должно быть похоже на home.lan."
import re, sys
value = sys.argv[2].strip()
ok = value and len(value) <= 253 and re.fullmatch(
    r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*",
    value,
)
sys.exit(0 if ok else 1)
PY

router_port="$(printf '%s' "$router_port" | sed 's/^0*//;s/^$/0/')"
phone_port="$(printf '%s' "$phone_port" | sed 's/^0*//;s/^$/0/')"
case "$router_port" in
	''|*[!0-9]*) die "Порт роутера должен быть числом." ;;
esac
case "$phone_port" in
	''|*[!0-9]*) die "Порт телефона должен быть числом." ;;
esac
if [ "$router_port" = "$phone_port" ]; then
	die "У роутера и телефона должны быть разные порты."
fi
if [ "$router_port" -lt 1 ] || [ "$router_port" -gt 65535 ] || [ "$phone_port" -lt 1 ] || [ "$phone_port" -gt 65535 ]; then
	die "Порты должны быть от 1 до 65535."
fi
panel_hostport="$(printf '%s' "$panel" | sed -e 's#^[a-z][a-z0-9+.-]*://##' -e 's#/.*##')"
case "$panel_hostport" in
	\[*\]:*)
		panel_listen="${panel_hostport##*:}"
		;;
	\[*\])
		panel_listen=""
		;;
	*:*)
		panel_listen="${panel_hostport##*:}"
		;;
	*)
		panel_listen=""
		;;
esac
if [ -n "$panel_listen" ] && { [ "$router_port" = "$panel_listen" ] || [ "$phone_port" = "$panel_listen" ]; }; then
	die "Этот порт занят панелью. Выберите другой, иначе панель может перестать открываться."
fi

find_xray() {
	local candidate
	for candidate in \
		/usr/local/x-ui/bin/xray-linux-amd64 \
		/usr/local/x-ui/bin/xray-linux-arm64 \
		/usr/local/x-ui/bin/xray-linux-armv7 \
		/usr/local/bin/xray \
		/usr/bin/xray
	do
		if [ -x "$candidate" ]; then
			printf '%s' "$candidate"
			return 0
		fi
	done
	if command -v xray >/dev/null 2>&1; then
		command -v xray
		return 0
	fi
	return 1
}

xray_bin="$(find_xray || true)"
[ -n "$xray_bin" ] || die "На этом VPS не найден Xray, панель не изменена."

xray_ok() {
	"$xray_bin" run -test -config "$1" >/dev/null 2>"$workdir/probe.err" && return 0
	"$xray_bin" run -test -c "$1" >/dev/null 2>"$workdir/probe.err"
}

probe="$workdir/probe.json"
cat >"$probe" <<'EOF'
{"log":{"loglevel":"warning"},"inbounds":[],"outbounds":[{"protocol":"freedom","tag":"direct"},{"protocol":"vless","tag":"home","settings":{"address":"203.0.113.1","port":443,"id":"00000000-0000-4000-8000-000000000001","encryption":"none","reverse":{"tag":"home.lan"}},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"example.com"}}}],"routing":{"rules":[{"type":"field","inboundTag":["home.lan"],"outboundTag":"direct"}]}}
EOF
xray_ok "$probe" || die "Этот Xray не принимает обратный канал VLESS. Панель не изменена."

csrf=""

run_curl() {
	if [ -n "$csrf" ]; then
		curl -H "X-CSRF-Token: $csrf" "$@"
	else
		curl "$@"
	fi
}

api() {
	local method="$1"
	local url="$2"
	local kind="${3:-}"
	local data="${4:-}"
	: >"$body"
	if [ "$kind" = "formfile" ]; then
		run_curl -skS -o "$body" -w '%{http_code}' -b "$jar" -c "$jar" -X "$method" "$url" \
			-H 'Content-Type: application/x-www-form-urlencoded' --data-binary @"$data" || true
	elif [ "$kind" = "json" ]; then
		run_curl -skS -o "$body" -w '%{http_code}' -b "$jar" -c "$jar" -X "$method" "$url" \
			-H 'Content-Type: application/json' --data-binary @"$data" || true
	elif [ "$kind" = "setting" ]; then
		run_curl -skS -o "$body" -w '%{http_code}' -b "$jar" -c "$jar" -X "$method" "$url" \
			--data-urlencode "xraySetting@$data" || true
	else
		run_curl -skS -o "$body" -w '%{http_code}' -b "$jar" -c "$jar" -X "$method" "$url" || true
	fi
}

success() {
	python3 - success "$body" <<'PY'
import json, sys
try:
    payload = json.load(open(sys.argv[2], encoding="utf-8"))
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(payload, dict) and payload.get("success") is True else 1)
PY
}

extract_csrf() {
	python3 - csrf "$1" <<'PY'
import json, re, sys
raw = open(sys.argv[2], encoding="utf-8", errors="replace").read()
try:
    payload = json.loads(raw)
except Exception:
    payload = None
if isinstance(payload, dict):
    obj = payload.get("obj")
    if isinstance(obj, str) and re.fullmatch(r"[A-Za-z0-9+/=_-]{16,256}", obj.strip()):
        print(obj.strip())
        raise SystemExit(0)
meta = re.search(r"name=[\"']csrf-token[\"'][^>]*content=[\"']([^\"']+)", raw, re.I)
if not meta:
    meta = re.search(r"content=[\"']([^\"']+)[\"'][^>]*name=[\"']csrf-token[\"']", raw, re.I)
if meta and re.fullmatch(r"[A-Za-z0-9+/=_-]{16,256}", meta.group(1).strip()):
    print(meta.group(1).strip())
PY
}

panel_msg() {
	python3 - msg "$body" <<'PY'
import json, sys
try:
    payload = json.load(open(sys.argv[2], encoding="utf-8"))
except Exception:
    print("панель ответила не JSON")
    raise SystemExit(0)
if isinstance(payload, dict) and payload.get("msg"):
    print(str(payload.get("msg")).replace("\n", " "))
else:
    print("без текста")
PY
}

page_get() {
	curl -skS -L -o "$body" -w '%{http_code}' -b "$jar" -c "$jar" "$1" || true
}

write_login() {
	FORKOP_USER=$user
	FORKOP_PASS=$pass
	FORKOP_OTP=${1:-}
	FORKOP_FORM=$workdir/login.form
	export FORKOP_USER FORKOP_PASS FORKOP_OTP FORKOP_FORM
	python3 - <<'PY' >"$workdir/login.json"
import json, os
from urllib.parse import urlencode
fields = {"username": os.environ["FORKOP_USER"], "password": os.environ["FORKOP_PASS"]}
otp = os.environ.get("FORKOP_OTP", "")
if otp:
    fields["twoFactorCode"] = otp
open(os.environ["FORKOP_FORM"], "w", encoding="utf-8").write(urlencode(fields))
print(json.dumps(fields))
PY
}

page_get "$panel/" >/dev/null
csrf="$(extract_csrf "$body" || true)"
if [ -z "$csrf" ]; then
	page_get "$panel/csrf-token" >/dev/null
	csrf="$(extract_csrf "$body" || true)"
fi

otp=""
if [ -n "$csrf" ]; then
	api POST "$panel/getTwoFactorEnable" >/dev/null
	if success; then
		need_otp="$(python3 - otp "$body" <<'PY'
import json, sys
payload = json.load(open(sys.argv[2], encoding="utf-8"))
obj = payload.get("obj") if isinstance(payload, dict) else None
print("1" if obj is True or obj == 1 or obj == "true" else "0")
PY
)"
		if [ "$need_otp" = "1" ]; then
			otp="$(prompt "Код из приложения двухфакторной защиты")"
			[ -n "$otp" ] || die "Код двухфакторной защиты пустой. Ничего не изменено."
		fi
	fi
fi

write_login "$otp"
login_code="$(api POST "$panel/login" formfile "$workdir/login.form")"
if ! success; then
	login_code="$(api POST "$panel/login" json "$workdir/login.json")"
fi
if ! success; then
	reason="$(panel_msg)"
	case "$reason" in
		*[Ff][Aa]2*|*[2][Ff][Aa]*|*[Tt]wo*[Ff]actor*|*[Фф]актор*)
			otp="$(prompt "Код из приложения двухфакторной защиты")"
			[ -n "$otp" ] || die "Код двухфакторной защиты пустой. Ничего не изменено."
			write_login "$otp"
			login_code="$(api POST "$panel/login" formfile "$workdir/login.form")"
			if ! success; then
				login_code="$(api POST "$panel/login" json "$workdir/login.json")"
			fi
			reason="$(panel_msg)"
			;;
	esac
fi
rm -f "$workdir/login.form" "$workdir/login.json"
unset FORKOP_USER FORKOP_PASS FORKOP_OTP FORKOP_FORM
if ! success; then
	die "Не удалось войти в панель: ${reason} (HTTP ${login_code}). Адрес должен быть тем же, что в браузере, вместе с секретным путём. Ничего не изменено."
fi
fresh="$(api GET "$panel/csrf-token" >/dev/null; extract_csrf "$body" || true)"
[ -n "$fresh" ] && csrf="$fresh"

fetch_panel_object() {
	local path code
	for path in "$@"; do
		code="$(api GET "$panel$path")"
		if success; then
			return 0
		fi
		code="$(api POST "$panel$path")"
		if success; then
			return 0
		fi
	done
	return 1
}

fetch_panel_object /panel/api/server/getNewX25519Cert /panel/server/getNewX25519Cert \
	|| die "Панель не выдала ключ Reality. Нужна 3x-ui, где в Reality есть новый ключ. Больше ничего не изменено."
cp "$body" "$workdir/x25519.json"
fetch_panel_object /panel/api/server/getNewVlessEnc /panel/server/getNewVlessEnc \
	|| die "Панель не отдала ключ X25519 (native) для расшифрования и шифрования. Поля mldsa65 оставьте пустыми. Больше ничего не изменено."
cp "$body" "$workdir/vlessenc.json"

python3 - reality "$reality_host" "$workdir/x25519.json" "$workdir/vlessenc.json" >"$workdir/reality.json" <<'PY' || die "Не удалось подготовить Reality. Больше ничего не изменено."
import json, re, socket, ssl, subprocess, sys, secrets
host, x25519_path, enc_path = sys.argv[2:]
host = host.strip().lower().rstrip(".")

def object_of(payload):
    obj = payload.get("obj") if isinstance(payload, dict) else None
    if isinstance(obj, str):
        try:
            obj = json.loads(obj)
        except json.JSONDecodeError:
            return None
    return obj if isinstance(obj, dict) else None

def first_string(obj, names):
    if not isinstance(obj, dict):
        return ""
    for name in names:
        value = str(obj.get(name) or "").strip()
        if value:
            return value
    return ""

def x25519_native(value):
    value = str(value or "").strip()
    low = value.lower()
    if not low.startswith("mlkem768x25519plus.native."):
        return False
    if ".xorpub." in value or ".random." in value:
        return False
    parts = value.split(".")
    if len(parts) != 4:
        return False
    return 40 <= len(parts[3]) <= 48

def pick_encryption(payload):
    obj = object_of(payload) or {}
    auths = obj.get("auths")
    if isinstance(auths, str):
        try:
            auths = json.loads(auths)
        except json.JSONDecodeError:
            auths = None
    if not isinstance(auths, list):
        auths = payload.get("obj") if isinstance(payload.get("obj"), list) else []
    if not auths and obj.get("decryption") and obj.get("encryption"):
        auths = [obj]
    best = None
    best_score = 0
    for auth in auths:
        if not isinstance(auth, dict):
            continue
        decryption = str(auth.get("decryption") or "").strip()
        encryption = str(auth.get("encryption") or "").strip()
        if not x25519_native(decryption) or not x25519_native(encryption):
            continue
        label = str(auth.get("label") or "").lower()
        ident = str(auth.get("id") or "").lower()
        if "mlkem" in ident or "mlkem" in label or "ml-kem" in label:
            continue
        score = 3 if ident == "x25519" or "x25519" in label or "not post" in label else 1
        if score > best_score:
            best_score = score
            best = (decryption, encryption)
    return best

x25519 = object_of(json.load(open(x25519_path, encoding="utf-8"))) or {}
private_key = first_string(x25519, ("privateKey", "private", "key"))
public_key = first_string(x25519, ("publicKey", "public", "password"))
if not private_key or not public_key:
    sys.stderr.write("Панель не выдала ключ Reality.\n")
    sys.exit(1)
picked = pick_encryption(json.load(open(enc_path, encoding="utf-8")))
if not picked:
    sys.stderr.write("Панель не отдала ключ X25519 (native). Поля mldsa65 оставьте пустыми.\n")
    sys.exit(1)

def names_from_text(text):
    found = []
    for match in re.finditer(r"DNS:([^,\s]+)", text or ""):
        name = match.group(1).strip().lower().rstrip(".")
        if name and "*" not in name and name not in found:
            found.append(name)
    return found

def certificate_names():
    try:
        pem = ssl.get_server_certificate((host, 443), timeout=8)
    except Exception:
        pem = ""
    if pem:
        try:
            text = subprocess.check_output(
                ["openssl", "x509", "-noout", "-ext", "subjectAltName"],
                input=pem.encode(),
                stderr=subprocess.DEVNULL,
                timeout=8,
            ).decode("utf-8", "replace")
            names = names_from_text(text)
            if names:
                return names
        except Exception:
            pass
    try:
        context = ssl.create_default_context()
        with socket.create_connection((host, 443), timeout=8) as sock:
            with context.wrap_socket(sock, server_hostname=host) as secure:
                cert = secure.getpeercert() or {}
        names = []
        for kind, value in cert.get("subjectAltName") or []:
            if kind == "DNS":
                name = str(value).strip().lower().rstrip(".")
                if name and "*" not in name and name not in names:
                    names.append(name)
        return names
    except Exception:
        return []

labels = [part for part in host.split(".") if part]
base = ".".join(labels[-2:]) if len(labels) >= 2 else host
names = []
for name in certificate_names():
    if name == base or name.endswith("." + base):
        names.append(name)
if host not in names:
    names.insert(0, host)
short_ids = [secrets.token_hex(4), secrets.token_hex(8)]
print(json.dumps({
    "privateKey": private_key,
    "publicKey": public_key,
    "decryption": picked[0],
    "encryption": picked[1],
    "shortIds": short_ids,
    "spiderX": "/" + secrets.token_hex(4),
    "target": host + ":443",
    "serverNames": names,
    "sni": host if host in names else names[0],
    "passwords": {
        "forkop-home-router": secrets.token_urlsafe(12),
        "forkop-home-phone": secrets.token_urlsafe(12),
    },
    "subIds": {
        "forkop-home-router": secrets.token_hex(8),
        "forkop-home-phone": secrets.token_hex(8),
    },
}, ensure_ascii=False))
PY
printf '%sSNI Reality:%s %s\n' "$C_CYAN" "$C_RESET" "$(python3 -c 'import json,sys; print(", ".join(json.load(open(sys.argv[1], encoding="utf-8"))["serverNames"]))' "$workdir/reality.json")" >&2

fetch_inbounds() {
	local code
	for path in /panel/api/inbounds/list /panel/inbound/list; do
		code="$(api GET "$panel$path")"
		if success; then
			cp "$body" "$workdir/inbounds.json"
			return 0
		fi
		code="$(api POST "$panel$path")"
		if success; then
			cp "$body" "$workdir/inbounds.json"
			return 0
		fi
	done
	return 1
}

fetch_inbounds || die "Вход в панель есть, но список подключений не прочитан. Больше ничего не изменено."

plan_status=0
python3 - plan "$channel" "$router_port" "$phone_port" "$workdir/reality.json" "$workdir/inbounds.json" >"$workdir/plan.json" 2>"$workdir/plan.err" <<'PY' || plan_status=$?
import json, sys, uuid
channel, router_port, phone_port, reality_path, inbound_path = sys.argv[2:]
reality = json.load(open(reality_path, encoding="utf-8"))
payload = json.load(open(inbound_path, encoding="utf-8"))
obj = payload.get("obj") if isinstance(payload, dict) else []
if isinstance(obj, str):
    obj = json.loads(obj)
if isinstance(obj, dict):
    obj = obj.get("inbounds") or obj.get("list") or []
if not isinstance(obj, list):
    obj = []

def client_reverse(person):
    reverse = person.get("reverse") if isinstance(person, dict) else None
    if isinstance(reverse, str):
        try:
            reverse = json.loads(reverse)
        except json.JSONDecodeError:
            return ""
    if isinstance(reverse, dict):
        return str(reverse.get("tag") or "").strip()
    return ""

def find(remark):
    for item in obj:
        if isinstance(item, dict) and item.get("remark") == remark:
            return item
    return None

def tag_of(item, port):
    if isinstance(item, dict) and item.get("tag"):
        return str(item["tag"])
    return "inbound-%s" % port

def dumps(value):
    return json.dumps(value, separators=(",", ":"))

def as_obj(value):
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except json.JSONDecodeError:
            return None
    return value if isinstance(value, dict) else None

def body(remark, port, reverse_tag):
    client = str(uuid.uuid4())
    person = {
        "id": client,
        "security": "",
        "password": reality["passwords"][remark],
        "flow": "",
        "email": remark,
        "limitIp": 0,
        "totalGB": 0,
        "expiryTime": 0,
        "enable": True,
        "tgId": 0,
        "subId": reality["subIds"][remark],
        "comment": "",
        "reset": 0,
    }
    if reverse_tag:
        person["reverse"] = {"tag": reverse_tag}
    inbound = {
        "remark": remark,
        "enable": True,
        "expiryTime": 0,
        "listen": "0.0.0.0",
        "port": int(port),
        "protocol": "vless",
        "settings": dumps({
            "clients": [person],
            "decryption": reality["decryption"],
            "encryption": reality["encryption"],
        }),
        "streamSettings": dumps({
            "network": "xhttp",
            "security": "reality",
            "xhttpSettings": {
                "path": "/",
                "host": "",
                "mode": "stream-up",
                "extra": {
                    "xPaddingBytes": "100-1000",
                    "noGRPCHeader": False,
                    "scMaxEachPostBytes": "1000000",
                    "scMinPostsIntervalMs": "30",
                    "xmux": {
                        "maxConnections": 3,
                        "cMaxReuseTimes": 0,
                        "hMaxRequestTimes": "600-900",
                        "hMaxReusableSecs": "1800-3000",
                        "hKeepAlivePeriod": 0,
                    },
                },
            },
            "realitySettings": {
                "show": False,
                "xver": 0,
                "target": reality["target"],
                "dest": reality["target"],
                "serverNames": reality["serverNames"],
                "privateKey": reality["privateKey"],
                "shortIds": reality["shortIds"],
                "settings": {
                    "publicKey": reality["publicKey"],
                    "fingerprint": "chrome",
                    "serverName": "",
                    "spiderX": reality["spiderX"],
                },
            },
        }),
        "sniffing": dumps({
            "enabled": True,
            "destOverride": ["http", "tls", "quic"],
            "metadataOnly": False,
            "routeOnly": True,
        }),
    }
    return inbound, client

def as_list(value):
    if isinstance(value, list):
        return value
    if isinstance(value, str):
        text = value.strip()
        if text.startswith("["):
            try:
                parsed = json.loads(text)
            except json.JSONDecodeError:
                parsed = None
            if isinstance(parsed, list):
                return parsed
        return [part.strip() for part in text.split(",") if part.strip()]
    return []

def link_fields(item):
    stream = as_obj(item.get("streamSettings")) or {}
    reality_settings = stream.get("realitySettings") if isinstance(stream.get("realitySettings"), dict) else {}
    nested = reality_settings.get("settings") if isinstance(reality_settings.get("settings"), dict) else {}
    shorts = [item for item in as_list(reality_settings.get("shortIds")) if str(item)]
    names = as_list(reality_settings.get("serverNames"))
    settings = as_obj(item.get("settings")) or {}
    clients = as_list(settings.get("clients"))
    person = clients[0] if clients and isinstance(clients[0], dict) else {}
    return {
        "client": str(person.get("id") or ""),
        "password": str(person.get("password") or ""),
        "pbk": str(nested.get("publicKey") or ""),
        "sid": str(shorts[0]) if shorts else "",
        "sni": str(names[0]) if names else "",
        "spx": str(nested.get("spiderX") or "/"),
        "encryption": str(settings.get("encryption") or ""),
        "network": str(stream.get("network") or ""),
        "reverse": client_reverse(person) if person else "",
        "ready": bool(reality_settings.get("privateKey") and person.get("id") and stream.get("network") == "xhttp" and nested.get("publicKey") and shorts),
    }

def fresh(remark, port, reverse_tag, tag):
    item, client = body(remark, port, reverse_tag)
    return item, {
        "port": int(port),
        "tag": tag,
        "client": client,
        "created": True,
        "reverse": reverse_tag,
        "pbk": reality["publicKey"],
        "sid": reality["shortIds"][0],
        "sni": reality["sni"],
        "spx": reality["spiderX"],
        "encryption": reality["encryption"],
    }

def x25519_native(value):
    value = str(value or "").strip()
    low = value.lower()
    if not low.startswith("mlkem768x25519plus.native."):
        return False
    if ".xorpub." in value or ".random." in value:
        return False
    parts = value.split(".")
    if len(parts) != 4:
        return False
    return 40 <= len(parts[3]) <= 48

plan = {"create": [], "update": []}
for remark, port, reverse_tag in (
    ("forkop-home-router", router_port, channel),
    ("forkop-home-phone", phone_port, ""),
):
    existing = find(remark)
    if existing is None:
        item, saved = fresh(remark, port, reverse_tag, "inbound-%s" % port)
        plan["create"].append(item)
        plan[remark] = saved
        continue
    fields = link_fields(existing)
    needs_reverse = bool(reverse_tag) and fields["reverse"] != reverse_tag
    needs_password = not fields["password"]
    settings_obj = as_obj(existing.get("settings")) or {}
    stream = as_obj(existing.get("streamSettings")) or {}
    reality_settings = stream.get("realitySettings") if isinstance(stream.get("realitySettings"), dict) else {}
    target = str(reality_settings.get("target") or reality_settings.get("dest") or "")
    target = target.split("/")[0].split(":")[0].strip().lower()
    want = str(reality.get("target") or "").split(":")[0].strip().lower()
    bad_port = int(existing.get("port") or 0) != int(port)
    bad_enc = not x25519_native(settings_obj.get("decryption")) or not x25519_native(settings_obj.get("encryption"))
    bad_target = bool(target) and target != want
    if (not fields["ready"]) or needs_reverse or needs_password or bad_port or bad_enc or bad_target:
        item, saved = fresh(remark, port, reverse_tag, tag_of(existing, port))
        if existing.get("id") is not None:
            item["id"] = existing["id"]
        plan["update"].append(item)
        plan[remark] = saved
        continue
    plan[remark] = {
        "port": int(existing.get("port") or port),
        "tag": tag_of(existing, port),
        "client": fields["client"],
        "created": bool(fields["pbk"] and fields["sid"] and fields["sni"]),
        "reverse": fields["reverse"],
        "pbk": fields["pbk"],
        "sid": fields["sid"],
        "sni": fields["sni"],
        "spx": fields["spx"],
        "encryption": fields["encryption"],
    }
print(json.dumps(plan))
PY
if [ "$plan_status" -ne 0 ]; then
	die "Список подключений панели не удалось разобрать. Больше ничего не изменено."
fi

create_count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1], encoding="utf-8")).get("create") or []))' "$workdir/plan.json")"
update_count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1], encoding="utf-8")).get("update") or []))' "$workdir/plan.json")"
if [ "$create_count" != "0" ]; then
	python3 -c 'import json,sys; data=json.load(open(sys.argv[1], encoding="utf-8"));
open(sys.argv[2],"w",encoding="utf-8").write(json.dumps(data["create"]))' \
		"$workdir/plan.json" "$workdir/create.json"
	index=0
	while [ "$index" -lt "$create_count" ]; do
		python3 -c 'import json,sys; items=json.load(open(sys.argv[1], encoding="utf-8")); json.dump(items[int(sys.argv[2])], open(sys.argv[3],"w"))' \
			"$workdir/create.json" "$index" "$workdir/one.json"
		created=0
		for path in /panel/api/inbounds/add /panel/inbound/add; do
			code="$(api POST "$panel$path" json "$workdir/one.json")"
			if success; then
				created=1
				break
			fi
		done
		[ "$created" = "1" ] || die "Не удалось добавить подключение в панели. Уже созданные подключения оставлены. Шаблон Xray не изменён."
		index=$((index + 1))
	done
fi
if [ "$update_count" != "0" ]; then
	python3 -c 'import json,sys; data=json.load(open(sys.argv[1], encoding="utf-8"));
open(sys.argv[2],"w",encoding="utf-8").write(json.dumps(data["update"]))' \
		"$workdir/plan.json" "$workdir/update.json"
	index=0
	while [ "$index" -lt "$update_count" ]; do
		python3 -c 'import json,sys; items=json.load(open(sys.argv[1], encoding="utf-8")); json.dump(items[int(sys.argv[2])], open(sys.argv[3],"w"))' \
			"$workdir/update.json" "$index" "$workdir/one.json"
		item_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("id",""))' "$workdir/one.json")"
		[ -n "$item_id" ] || die "Не удалось обновить подключение: у него нет номера в панели."
		updated=0
		for path in "/panel/api/inbounds/update/${item_id}" "/panel/inbound/update/${item_id}"; do
			code="$(api POST "$panel$path" json "$workdir/one.json")"
			if success; then
				updated=1
				break
			fi
		done
		[ "$updated" = "1" ] || die "Не удалось обновить подключение в панели. Шаблон Xray не изменён."
		index=$((index + 1))
	done
fi
if [ "$create_count" != "0" ] || [ "$update_count" != "0" ]; then
	fetch_inbounds || die "Подключения записаны, но список панели не удалось прочитать снова. Шаблон Xray не изменён."
	python3 - retag "$workdir/plan.json" "$workdir/inbounds.json" >"$workdir/plan2.json" <<'PY' || die "Панель не показала записанные подключения. Шаблон Xray не изменён."
import json, sys
plan = json.load(open(sys.argv[2], encoding="utf-8"))
payload = json.load(open(sys.argv[3], encoding="utf-8"))
obj = payload.get("obj") if isinstance(payload, dict) else []
if isinstance(obj, str):
    obj = json.loads(obj)
if isinstance(obj, dict):
    obj = obj.get("inbounds") or []
if not isinstance(obj, list):
    obj = []

def as_obj(value):
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except json.JSONDecodeError:
            return None
    return value if isinstance(value, dict) else None

def as_list(value):
    if isinstance(value, list):
        return value
    if isinstance(value, str):
        text = value.strip()
        if text.startswith("["):
            try:
                parsed = json.loads(text)
            except json.JSONDecodeError:
                parsed = None
            if isinstance(parsed, list):
                return parsed
        return [part.strip() for part in text.split(",") if part.strip()]
    return []

found = set()
for item in obj:
    if not isinstance(item, dict):
        continue
    remark = item.get("remark")
    if remark not in ("forkop-home-router", "forkop-home-phone"):
        continue
    found.add(remark)
    if item.get("tag"):
        plan[remark]["tag"] = str(item["tag"])
    if item.get("port"):
        plan[remark]["port"] = int(item["port"])
    settings = as_obj(item.get("settings")) or {}
    clients = as_list(settings.get("clients"))
    saved_tag = ""
    if clients and isinstance(clients[0], dict):
        if clients[0].get("id"):
            plan[remark]["client"] = clients[0].get("id")
        reverse = clients[0].get("reverse")
        if isinstance(reverse, str):
            try:
                reverse = json.loads(reverse)
            except json.JSONDecodeError:
                reverse = None
        if isinstance(reverse, dict):
            saved_tag = str(reverse.get("tag") or "").strip()
    plan[remark]["reverse"] = saved_tag
    stream = as_obj(item.get("streamSettings")) or {}
    reality = stream.get("realitySettings") if isinstance(stream.get("realitySettings"), dict) else {}
    nested = reality.get("settings") if isinstance(reality.get("settings"), dict) else {}
    shorts = as_list(reality.get("shortIds"))
    names = as_list(reality.get("serverNames"))
    if nested.get("publicKey") and shorts:
        plan[remark]["pbk"] = str(nested.get("publicKey"))
        plan[remark]["sid"] = str(shorts[0])
        if names:
            plan[remark]["sni"] = str(names[0])
        if nested.get("spiderX"):
            plan[remark]["spx"] = str(nested.get("spiderX"))
        if settings.get("encryption"):
            plan[remark]["encryption"] = str(settings.get("encryption"))
missing = [name for name in ("forkop-home-router", "forkop-home-phone") if name not in found]
if missing:
    sys.exit(1)
print(json.dumps(plan))
PY
	mv "$workdir/plan2.json" "$workdir/plan.json"
fi

python3 - reverse-check "$channel" "$workdir/plan.json" <<'PY' || die "У клиента роутера в панели нет метки reverse для этого канала. Откройте этого клиента в 3x-ui, поставьте метку reverse равной имени канала и запустите скрипт снова. Шаблон Xray не изменён."
import json, sys
channel, plan_path = sys.argv[2:]
plan = json.load(open(plan_path, encoding="utf-8"))
router = plan.get("forkop-home-router") or {}
if str(router.get("reverse") or "").strip() != channel:
    sys.exit(1)
PY

template_file=""
for path in /panel/api/xray/ /panel/xray/; do
	code="$(api POST "$panel$path")"
	if success; then
		template_file="$body"
		cp "$body" "$workdir/template-response.json"
		break
	fi
done
[ -n "$template_file" ] || die "Подключения готовы, но шаблон Xray не удалось прочитать. Он не изменён."

stamp="$(date +%Y%m%d%H%M%S)"
backup="${HOME}/forkop-3xui-backup-${stamp}.json"
if ! python3 - merge "$channel" "$exit_mode" "$workdir/plan.json" "$workdir/template-response.json" "$backup" >"$workdir/merged.json" <<'PY'
import json, sys
channel, exit_mode, plan_path, response_path, backup_path = sys.argv[2:]
payload = json.load(open(response_path, encoding="utf-8"))
obj = payload.get("obj") if isinstance(payload, dict) else None
if isinstance(obj, str):
    obj = json.loads(obj)
if isinstance(obj, dict) and "xraySetting" in obj:
    setting = obj["xraySetting"]
    if isinstance(setting, str):
        setting = json.loads(setting)
else:
    setting = obj if isinstance(obj, dict) else None
if not isinstance(setting, dict):
    sys.stderr.write("template\n")
    raise SystemExit(1)
original = json.loads(json.dumps(setting))
plan = json.load(open(plan_path, encoding="utf-8"))
phone = plan["forkop-home-phone"]
if not phone.get("tag"):
    sys.stderr.write("phone\n")
    raise SystemExit(1)
reverse = setting.get("reverse")
if isinstance(reverse, dict) and reverse.get("portals") is not None:
    del setting["reverse"]
routing = setting.setdefault("routing", {})
if not isinstance(routing, dict):
    sys.stderr.write("routing\n")
    raise SystemExit(1)
rules = routing.get("rules")
if isinstance(rules, str):
    try:
        rules = json.loads(rules)
    except json.JSONDecodeError:
        rules = None
if not isinstance(rules, list):
    rules = []
private = [
    "10.0.0.0/8",
    "172.16.0.0/12",
    "192.168.0.0/16",
    "169.254.0.0/16",
    "fc00::/7",
    "fe80::/10",
]
rule = {
    "type": "field",
    "inboundTag": [phone["tag"]],
    "outboundTag": channel,
}
if exit_mode != "all":
    rule["ip"] = private
def tags_of(rule):
    raw = rule.get("inboundTag") if isinstance(rule, dict) else None
    if isinstance(raw, list):
        return [str(item) for item in raw]
    if isinstance(raw, str) and raw.strip():
        return [raw.strip()]
    return []
def ours(left):
    return (
        isinstance(left, dict)
        and left.get("type") == "field"
        and tags_of(left) == [phone["tag"]]
        and left.get("outboundTag") == channel
        and "domain" not in left
        and "port" not in left
        and "source" not in left
    )
rules = [old for old in rules if not ours(old)]
rules.insert(0, rule)
routing["rules"] = rules
outbounds = setting.get("outbounds")
if not isinstance(outbounds, list):
    outbounds = []
    setting["outbounds"] = outbounds
if not any(isinstance(item, dict) and item.get("protocol") == "freedom" for item in outbounds):
    outbounds.append({"protocol": "freedom", "tag": "direct"})
open(backup_path, "w", encoding="utf-8").write(json.dumps(original, indent=2))
print(json.dumps(setting))
PY
then
	die "Шаблон Xray не изменён. Если подключения уже есть, скопируйте ссылки роутера и телефона из панели."
fi

saved=0
for path in /panel/api/xray/update /panel/xray/update; do
	code="$(api POST "$panel$path" setting "$workdir/merged.json")"
	if success; then
		saved=1
		break
	fi
done
if [ "$saved" != "1" ]; then
	die "Шаблон не сохранён. Если панель его изменила, восстановите ${backup} в настройках Xray панели. Созданные подключения оставлены."
fi

if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
	router_open="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["forkop-home-router"]["port"])' "$workdir/plan.json")"
	phone_open="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["forkop-home-phone"]["port"])' "$workdir/plan.json")"
	ufw allow "${router_open}/tcp" >/dev/null 2>&1 || true
	ufw allow "${phone_open}/tcp" >/dev/null 2>&1 || true
fi

python3 - links "$public_host" "$channel" "$exit_mode" "$workdir/plan.json" <<'PY'
import json, os, sys
from urllib.parse import quote
host, channel, exit_mode, plan_path = sys.argv[2:]
plan = json.load(open(plan_path, encoding="utf-8"))
if ":" in host:
    host = "[" + host + "]"
R = os.environ.get("C_RESET", "")
B = os.environ.get("C_BOLD", "")
D = os.environ.get("C_DIM", "")
G = os.environ.get("C_GREEN", "")
Y = os.environ.get("C_YELLOW", "")
C = os.environ.get("C_CYAN", "")
L = os.environ.get("C_LINK", "")

def link(item, remark):
    extra = json.dumps({
        "xmux": {
            "maxConnections": 3,
            "cMaxReuseTimes": 0,
            "hMaxRequestTimes": "600-900",
            "hMaxReusableSecs": "1800-3000",
            "hKeepAlivePeriod": 0,
        }
    }, separators=(",", ":"))
    query = [
        "encryption=" + quote(item.get("encryption") or "", safe=""),
        "security=reality",
        "pbk=" + quote(item.get("pbk") or "", safe=""),
        "fp=chrome",
        "sni=" + quote(item.get("sni") or "", safe=""),
        "sid=" + quote(item.get("sid") or "", safe=""),
        "spx=" + quote(item.get("spx") or "/", safe=""),
        "type=xhttp",
        "mode=stream-up",
        "path=" + quote("/", safe=""),
        "extra=" + quote(extra, safe=""),
    ]
    return "vless://%s@%s:%s?%s#%s" % (item["client"], host, item["port"], "&".join(query), quote(remark))

def show(title, text, linked):
    print()
    print(Y + title + R)
    if linked:
        print(L + " " + text + " " + R)
    else:
        print(D + text + R)
    print()

print()
print(G + "Готово" + R)
print(C + "Канал" + R + "  " + B + channel + R)
for remark, title in (("forkop-home-router", "ССЫЛКА РОУТЕРА"), ("forkop-home-phone", "ССЫЛКА ТЕЛЕФОНА")):
    item = plan[remark]
    if item.get("client") and item.get("pbk") and item.get("sid") and item.get("encryption"):
        show(title, link(item, remark), True)
    else:
        show(title, "Откройте " + remark + " в панели и скопируйте ссылку клиента там.", False)
print(C + "Куда вставлять" + R)
print("  Ссылку роутера — в Forkop, раздел «Доступ домой».")
print("  Ссылку телефона — в приложение на телефоне.")
print()
print(D + "Телефон открывает TCP " + host + ":" + str(plan["forkop-home-phone"]["port"]) + "." + R)
print(D + "Этот порт должен быть открыт в файрволе VPS и у хостера." + R)
if exit_mode == "all":
    print(D + "Весь трафик телефона идёт через роутер." + R)
else:
    print(D + "На роутер уходят только домашние адреса. Остальной интернет телефона идёт через VPS." + R)
print(D + "Сначала должен подключиться роутер. Пока его нет, домашние адреса не откроются." + R)
PY
printf '%sКопия прежнего шаблона Xray:%s %s\n' "$C_DIM" "$C_RESET" "$backup"
