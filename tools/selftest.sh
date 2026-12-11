#!/usr/bin/env bash
# ============================================================
# tools/selftest.sh — Singbox-Pro 冒烟测试
#
# 目的: 在没有真 sing-box / 真网卡的机器上，用假命令验证「不会静默崩」和
#       「NAT 机器入口 IP 判定」这两类最容易复发的问题。
#       全部操作在临时目录内，不读写 /etc，不动真实服务。
#
# 用法: bash tools/selftest.sh
# 退出码: 0 全部通过 / 1 有用例失败
# ============================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0

_ok() { printf '  \033[0;32m✓\033[0m %s\n' "$1"; PASS=$((PASS + 1)); }
_no() { printf '  \033[0;31m✗\033[0m %s\n' "$1"; FAIL=$((FAIL + 1)); }
_eq() {
    if [ "$2" = "$3" ]; then _ok "$1"; else _no "$1  期望='$2' 实际='$3'"; fi
}

TMP="$(mktemp -d 2>/dev/null || mktemp -d -t sb)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/singbox"

# ---------- 假命令 ----------
# ip: v4 输出受 FAKE_NIC_IP 控制; v6 一律空（本测试不覆盖 IPv6 探测）
cat > "$TMP/bin/ip" <<'FAKE_IP'
#!/bin/sh
case " $* " in
    *" -6 "*) exit 0 ;;
esac
# FAKE_NIC_DOCKER=1: 把 docker 网桥排在物理网卡前面（真机上的常见顺序），
# 用来验证「按接口名跳过网桥」而不是「按整行子串过滤」。
if [ "${FAKE_NIC_DOCKER:-0}" = "1" ]; then
    echo "3: br-994f372c53db: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP"
    echo "    inet 172.18.0.1/16 brd 172.18.255.255 scope global br-994f372c53db"
fi
echo "2: eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc fq state UP"
echo "    inet ${FAKE_NIC_IP:-10.91.0.3}/24 brd 10.91.0.255 scope global eth0"
FAKE_IP

# curl: 任何请求都返回 FAKE_API_IP（模拟出口 IP 探测）
cat > "$TMP/bin/curl" <<'FAKE_CURL'
#!/bin/sh
echo "${FAKE_API_IP:-140.245.60.28}"
FAKE_CURL

# timeout: macOS 默认没有，用 shim 模拟（忽略超时参数，直接执行后面的命令）
cat > "$TMP/bin/timeout" <<'FAKE_TIMEOUT'
#!/bin/sh
shift
exec "$@"
FAKE_TIMEOUT

chmod +x "$TMP/bin/ip" "$TMP/bin/curl" "$TMP/bin/timeout"
export PATH="$TMP/bin:$PATH"

# ---------- 加载被测模块 ----------
export SINGBOX_DIR="$TMP/singbox"
export CONFIG_FILE="$SINGBOX_DIR/config.json"
export SERVER_IP_OVERRIDE=""
export DEFAULT_SNI="www.microsoft.com"
# shellcheck source=/dev/null
. "$ROOT/lib/core.sh"
# shellcheck source=/dev/null
. "$ROOT/lib/protocols.sh"

# 不同用例之间清掉 _get_public_ip 的全局缓存
_reset_ip() { server_ip=""; }

echo ""
echo "── 1. 语法检查 ─────────────────────────────"
for f in "$ROOT/sb.sh" "$ROOT/install.sh" "$ROOT"/lib/*.sh; do
    if bash -n "$f" 2>/dev/null; then
        _ok "语法 OK: ${f#"$ROOT"/}"
    else
        _no "语法错误: ${f#"$ROOT"/}"
    fi
done

echo ""
echo "── 2. 内网 / CGNAT 判定 ────────────────────"
_t() { # 描述 期望(0=内网) IP
    if _is_private_ip "$3"; then got=0; else got=1; fi
    _eq "$1" "$2" "$got"
}
_t "10.91.0.3 是内网"        0 "10.91.0.3"
_t "100.64.0.7 是 CGNAT"     0 "100.64.0.7"
_t "100.127.255.254 是 CGNAT" 0 "100.127.255.254"
_t "172.20.1.1 是内网"       0 "172.20.1.1"
_t "fd91:cafe::3 是 ULA"     0 "fd91:cafe::3"
_t "fe80::1 是链路本地"      0 "fe80::1"
_t "100.128.0.1 不是 CGNAT"  1 "100.128.0.1"
_t "140.245.60.28 是公网"    1 "140.245.60.28"
_t "2603:c02b::7c 是公网"    1 "2603:c02b:30a:cd00::7c"

# _is_musl：在 glibc/macOS 环境必须返回 1（非 musl），且函数能被 source 加载不崩。
# 这里无法在测试机伪造 /lib/ld-musl-*，但能验证「不误判成 musl」这一方向。
if _is_musl 2>/dev/null; then
    _no "_is_musl 在本机误判为 musl"
else
    _ok "_is_musl 在 glibc/macOS 环境正确返回非 musl"
fi

echo ""
echo "── 3. 入口 IP 探测（_get_public_ip）───────"
# 3.1 网卡有公网 IP → 优先用网卡，不该去问 API
_reset_ip
got=$(FAKE_NIC_IP=82.152.161.198 FAKE_API_IP=1.1.1.1 _get_public_ip 2>/dev/null)
_eq "网卡公网优先于 API" "82.152.161.198" "$got"

# 3.1b 回归：旧写法 grep -v 'lo' 会连 "scope global" 的正常行一起过滤掉（"global" 含 "lo"），
#      导致网卡探测永远为空。这里直接断言 _nic_ipv4 拿得到地址。
got=$(FAKE_NIC_IP=82.152.161.198 _nic_ipv4 2>/dev/null)
_eq "网卡 IPv4 能被取出（不被 scope global 里的 lo 误杀）" "82.152.161.198" "$got"

# 3.1c docker 网桥排在物理网卡前面时必须跳过网桥（真机顺序常见）
got=$(FAKE_NIC_DOCKER=1 FAKE_NIC_IP=82.152.161.198 _nic_ipv4 2>/dev/null)
_eq "docker 网桥排在前面时跳过网桥" "82.152.161.198" "$got"

# 3.2 网卡是 NAT 内网 → 回退 API；且必须告警（不能静默把 10.x 写进节点）
_reset_ip
got=$(FAKE_NIC_IP=10.91.0.3 FAKE_API_IP=140.245.60.28 _get_public_ip 2>"$TMP/err1")
_eq "NAT 内网 → 回退 API" "140.245.60.28" "$got"
if grep -q '内网' "$TMP/err1"; then _ok "NAT 内网场景有告警"; else _no "NAT 内网场景缺少告警"; fi

# 3.3 探测到 CGNAT → 同样要告警
_reset_ip
got=$(FAKE_NIC_IP=10.91.0.3 FAKE_API_IP=100.64.1.2 _get_public_ip 2>"$TMP/err2")
if grep -q 'CGNAT' "$TMP/err2"; then _ok "CGNAT 场景有告警"; else _no "CGNAT 场景缺少告警"; fi

# 3.4 手动指定入口（域名）必须原样返回 —— NAT 机器的常用解法
_reset_ip
got=$(SERVER_IP_OVERRIDE="mo1.deeprush.ai" _get_public_ip 2>/dev/null)
_eq "入口 IP 可填域名" "mo1.deeprush.ai" "$got"

# 3.5 set -euo pipefail 下不得崩溃（历史 bug: 管道非零把整个面板带走）
if ( set -euo pipefail; _reset_ip; FAKE_NIC_IP=10.91.0.3 _get_public_ip >/dev/null 2>&1 ); then
    _ok "set -e 下调用不退出"
else
    _no "set -e 下调用直接退出（会表现为菜单闪退）"
fi

echo ""
echo "── 4. 节点链接生成 ────────────────────────"
# 4.1 VLESS-WS 省略 SNI 时必须回落到服务器地址（历史 bug: 同一 local 里引用未赋值变量 → SNI 为空）
uri=$(_proto_vless_ws_uri "11111111-2222-3333-4444-555555555555" "82.152.161.198" "50006")
case "$uri" in
    *"sni=82.152.161.198"*) _ok "VLESS-WS 缺省 SNI 回落到服务器地址" ;;
    *) _no "VLESS-WS 缺省 SNI 异常: $uri" ;;
esac

# 4.2 IPv6 地址必须带方括号，否则链接无法解析
h=$(_proto_fmt_host "2603:c02b:30a:cd00::7c")
_eq "IPv6 地址加方括号" "[2603:c02b:30a:cd00::7c]" "$h"

# 4.3 IPv4 不得被加括号
h=$(_proto_fmt_host "82.152.161.198")
_eq "IPv4 原样输出" "82.152.161.198" "$h"

# 4.4 Reality 全参调用：sni / pbk / sid 都要正确落进链接
uri=$(_proto_reality_uri "uuid-1" "82.152.161.198" "50001" "www.microsoft.com" "ab12" "HK-Reality" "xtls-rprx-vision" "PBKKEY")
case "$uri" in
    *"sni=www.microsoft.com"*"pbk=PBKKEY"*"sid=ab12"*) _ok "Reality 链接参数完整" ;;
    *) _no "Reality 链接参数缺失: $uri" ;;
esac

# 4.5 Reality 省略 sid/name/pbk（set -u 下不得 unbound 崩溃）
if uri=$(_proto_reality_uri "uuid-1" "82.152.161.198" "50001" 2>/dev/null); then
    _ok "Reality 缺省参数不崩溃"
else
    _no "Reality 缺省参数直接崩溃"
fi

echo ""
echo "── 5. acme.sh 安装判定 ────────────────────"
CT="$TMP/cert"; mkdir -p "$CT/bin" "$CT/home"
# 假 curl：get.acme.sh 返回一个「只打印 Install error、退出码 0」的安装器，其余请求一律失败。
# 这正是线上踩到的形态——安装器失败却不 exit 1，旧代码据此判成功，后面各档全被跳过。
cat > "$CT/bin/curl" <<'FAKE_ACMECURL'
#!/bin/sh
out=""; url=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
case "$url" in
    *get.acme.sh)
        printf '#!/bin/sh\necho "Install error"\nexit 0\n' > "$out"
        exit 0 ;;
    *) exit 22 ;;
esac
FAKE_ACMECURL
printf '#!/bin/sh\nexit 1\n' > "$CT/bin/git"      # 假装没有 git，避免真联网
printf '#!/bin/sh\nexit 1\n' > "$CT/bin/crontab"  # 不碰本机 crontab
chmod +x "$CT/bin/"*

rm -f /tmp/acme_install.diag

# 5.1 安装器退出码 0 却没生成 acme.sh → 必须判失败，且不能把 set -e 带崩
rc=0
HOME="$CT/home" SINGBOX_DIR="$CT/sb" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"; _cert_acme_install' \
    _ "$ROOT" >/dev/null 2>&1 || rc=$?
_eq "安装器假成功（退出码0/无文件）判为失败" "1" "$rc"

# 5.2 失败时诊断表要写明是哪一档断的，而不是一片空白
if grep -q 'Install error' /tmp/acme_install.diag 2>/dev/null; then
    _ok "失败诊断表记录了安装器报错"
else
    _no "失败诊断表为空或没记原因"
fi

# 5.3 已存在 acme.sh 时直接返回 0，不应再联网
mkdir -p "$CT/home2/.acme.sh"
printf '#!/bin/sh\necho v9.9.9\n' > "$CT/home2/.acme.sh/acme.sh"
chmod +x "$CT/home2/.acme.sh/acme.sh"
rc=0
HOME="$CT/home2" SINGBOX_DIR="$CT/sb2" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"; _cert_acme_install >/dev/null 2>&1' \
    _ "$ROOT" || rc=$?
_eq "已装 acme.sh 时直接返回 0" "0" "$rc"

# 5.4 DNS 插件识别不得走 env|grep（pipefail 下 SIGPIPE 会让它误判成"没设置凭证"）
rc=0
HOME="$CT/home2" SINGBOX_DIR="$CT/sb2" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        export CF_Token="dummy_token_1234567890" CF_Account_ID="72031701f741ca2f0d287c2d6fdf750a"
        p="$(_cert_dns_plugin)"; [ "$p" = "dns_cf" ] || exit 3' _ "$ROOT" || rc=$?
_eq "有 CF_Token 时识别为 dns_cf" "0" "$rc"

# 5.5 无凭证时不得误判成有插件
rc=0
HOME="$CT/home2" SINGBOX_DIR="$CT/sb2" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        unset CF_Token CF_Key Ali_Key DP_Id DNSPOD_ID GANDI_API_KEY OCI_CLI_TENANCY 2>/dev/null || true
        p="$(_cert_dns_plugin)" || exit 0; [ -z "$p" ] || exit 4' _ "$ROOT" || rc=$?
_eq "无凭证时插件识别为空" "0" "$rc"

# 5.6 账号邮箱不能再用 example.com（LE 保留域名，注册即 400 invalidContact）
rc=0
HOME="$CT/home2" SINGBOX_DIR="$CT/sb2" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        if _cert_email_ok "admin@example.com"; then exit 3; fi
        if ! _cert_email_ok "acme@hk.brad.dpdns.org"; then exit 4; fi
        [ "$(_cert_default_email zouter.hk.brad.dpdns.org)" = "acme@zouter.hk.brad.dpdns.org" ] || exit 5
        [ -z "$CERT_EMAIL" ] || exit 6' _ "$ROOT" || rc=$?
_eq "默认邮箱推导为 acme@<域名> 且拒收 example.com" "0" "$rc"

# 5.7 acme.sh 输出判定：invalidContact 要能认出来，"Skipping" 要当成功
#     (注意别写成 `cmd && exit N`：set -e 会在 cmd 返回 1 时直接退出整个脚本)
rc=0
HOME="$CT/home2" SINGBOX_DIR="$CT/sb2" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        bad="Error validating contact(s) :: contact email has forbidden domain example.com"
        if ! _cert_out_bad_contact "$bad"; then exit 3; fi
        if _cert_out_bad_contact "Cert success"; then exit 4; fi
        if ! _cert_out_reuse "Skipping. Next renewal time is 2027-02-01"; then exit 5; fi
        if _cert_out_reuse "Some other error"; then exit 6; fi' _ "$ROOT" || rc=$?
_eq "签发输出判定（invalidContact / Skipping）" "0" "$rc"

# 5.8 端到端：第一次 --issue 被 LE 拒邮箱 → 必须换邮箱重注册 + 重试一次才成功
#     同时保证 --issue 参数里不再塞 --accountemail（旧 bug 的源头）
AD="$CT/acme3"; mkdir -p "$AD/home/.acme.sh/dnsapi" "$AD/sb"
printf '#!/bin/sh\n' > "$AD/home/.acme.sh/dnsapi/dns_cf.sh"
cat > "$AD/home/.acme.sh/acme.sh" <<'FAKE_ACME'
#!/bin/sh
log="${ACME_ARGV_LOG:?}"
printf '%s\n' "$*" >> "$log"
case " $* " in
    *" --version "*) echo "v3.1.7"; exit 0 ;;
esac
case " $* " in
    *" --issue "*)
        n=$(grep -c -- '--issue' "$log" 2>/dev/null || echo 0)
        if [ "${n:-0}" -le 1 ]; then
            cat <<'ERR'
Using CA: https://acme-v02.api.letsencrypt.org/directory
Account registration error: {
"type": "urn:ietf:params:acme:error:invalidContact",
"detail": "contact email has forbidden domain \"example.com\"",
"status": 400
}
ERR
            exit 1
        fi
        echo "Cert success."
        exit 0 ;;
esac
case " $* " in
    *" --install-cert "*)
        while [ $# -gt 0 ]; do
            case "$1" in
                --fullchain-file) echo CERT > "$2"; shift 2 ;;
                --key-file) echo KEY > "$2"; shift 2 ;;
                *) shift ;;
            esac
        done
        exit 0 ;;
esac
exit 0
FAKE_ACME
chmod +x "$AD/home/.acme.sh/acme.sh"
# 假 curl：让 Cloudflare 预检（tokens/verify + zones）通过，走到真正的 --issue
mkdir -p "$AD/bin"
cat > "$AD/bin/curl" <<'FAKE_CURL2'
#!/bin/sh
case "$*" in
    *tokens/verify*) echo '{"success":true,"result":{"status":"active"}}' ;;
    *"/zones?name="*) echo '{"success":true,"result":[{"name":"brad.dpdns.org","id":"z"}]}' ;;
    *) exit 22 ;;
esac
FAKE_CURL2
chmod +x "$AD/bin/curl"
export ACME_ARGV_LOG="$AD/argv.log"; : > "$ACME_ARGV_LOG"
rc=0
HOME="$AD/home" SINGBOX_DIR="$AD/sb" CERT_ACME_DIR="$AD/sb/acme" \
    PATH="$AD/bin:$PATH" CF_Token="dummy_token_1234567890" CF_Account_ID="72031701f741ca2f0d287c2d6fdf750a" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        _cert_acme_issue zouter.hk.brad.dpdns.org' _ "$ROOT" >/dev/null 2>&1 || rc=$?
_eq "邮箱被拒后自动换邮箱重试并签发成功" "0" "$rc"

issue_n=$(grep -c -- '--issue' "$ACME_ARGV_LOG" 2>/dev/null || true)
_eq "失败后真的重试了一次 --issue" "2" "${issue_n:-0}"

if grep -q 'acme@zouter.hk.brad.dpdns.org' "$ACME_ARGV_LOG" && ! grep -q 'example\.com' "$ACME_ARGV_LOG"; then
    _ok "注册账号用的是 acme@<域名>，未出现 example.com"
else
    _no "账号邮箱仍是 example.com 或没带邮箱"
fi

if grep -q -- '--accountemail' "$ACME_ARGV_LOG"; then
    _no "--issue 仍带 --accountemail（该参数不生效，会被 LE 忽略/误用）"
else
    _ok "--issue 不再带 --accountemail"
fi

# 5.9 剩余天数计算：2 天期的自签证书应算出 1~3 天；文件不存在要返回非 0
CD="$CT/certchk"; mkdir -p "$CD/sb"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$CD/k.pem" -out "$CD/c.pem" \
    -days 2 -subj "/CN=selftest" >/dev/null 2>&1
rc=0
HOME="$CT/home2" SINGBOX_DIR="$CD/sb" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        d=$(_cert_days_left "$2") || exit 3
        { [ "$d" -ge 1 ] && [ "$d" -le 3 ]; } || exit 4
        if _cert_days_left /nonexistent/x.pem; then exit 5; fi' _ "$ROOT" "$CD/c.pem" || rc=$?
_eq "剩余天数计算 (_cert_days_left)" "0" "$rc"

# 5.10 续期调度三态识别：cron / systemd timer / 都没有
FB="$CT/fakebin"; mkdir -p "$FB"
printf '#!/bin/sh\ncat "$CRON_OUT" 2>/dev/null\n' > "$FB/crontab"
printf '#!/bin/sh\ncat "$TIMER_OUT" 2>/dev/null\n' > "$FB/systemctl"
chmod +x "$FB/crontab" "$FB/systemctl"
printf '47 2,8,14,20 * * * "/root/.acme.sh"/acme.sh --cron --home "/root/.acme.sh" > /dev/null\n' > "$CT/cron.txt"
printf 'acme-renew.timer acme-renew.timer - Daily acme.sh renewal check\n' > "$CT/timer.txt"
: > "$CT/empty.txt"
rc=0
CRON_OUT="$CT/cron.txt" TIMER_OUT="$CT/empty.txt" \
HOME="$CT/home2" SINGBOX_DIR="$CD/sb" PATH="$FB:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        [ "$(_cert_renew_schedule)" = "cron" ] || exit 3' _ "$ROOT" || rc=$?
_eq "调度识别: crontab 有 acme --cron → cron" "0" "$rc"

rc=0
CRON_OUT="$CT/empty.txt" TIMER_OUT="$CT/timer.txt" \
HOME="$CT/home2" SINGBOX_DIR="$CD/sb" PATH="$FB:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        [ "$(_cert_renew_schedule)" = "timer" ] || exit 3' _ "$ROOT" || rc=$?
_eq "调度识别: 无 cron 但有 acme-renew.timer → timer（香港机那种情况）" "0" "$rc"

rc=0
CRON_OUT="$CT/empty.txt" TIMER_OUT="$CT/empty.txt" \
HOME="$CT/home2" SINGBOX_DIR="$CD/sb" PATH="$FB:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        if _cert_renew_schedule >/dev/null; then exit 3; fi
        [ "$(_cert_renew_schedule || true)" = "none" ] || exit 4' _ "$ROOT" || rc=$?
_eq "调度识别: 两者都没有 → none 且返回非 0" "0" "$rc"

# 5.11 配置定位要兼容 <域名>_ecc/ 与 <域名>/ 两种布局（acme.sh ECC 证书用前者）
AC="$CT/acmehome"; mkdir -p "$AC/.acme.sh/a.example_ecc" "$AC/.acme.sh/b.example"
: > "$AC/.acme.sh/a.example_ecc/a.example.conf"
: > "$AC/.acme.sh/b.example/b.example.conf"
rc=0
HOME="$AC" SINGBOX_DIR="$CD/sb" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        [ "$(_cert_conf_file a.example)" = "$HOME/.acme.sh/a.example_ecc/a.example.conf" ] || exit 3
        [ "$(_cert_conf_file b.example)" = "$HOME/.acme.sh/b.example/b.example.conf" ] || exit 4
        if _cert_conf_file c.example >/dev/null; then exit 5; fi' _ "$ROOT" || rc=$?
_eq "acme 配置定位（_ecc 与普通布局）" "0" "$rc"

# 5.12 自检必须能发现「cert.pem 与 acme 证书不一致」与「没注册 renew hook」
SC="$CT/sc"; mkdir -p "$SC/sb/acme/d.example"
cp "$CD/c.pem" "$SC/sb/acme/d.example/fullchain.pem"; cp "$CD/k.pem" "$SC/sb/acme/d.example/privkey.pem"
cp "$CD/c.pem" "$SC/sb/cert.pem"
printf '{"d.example":{"cert":"%s","key":"%s"}}\n' "$SC/sb/acme/d.example/fullchain.pem" "$SC/sb/acme/d.example/privkey.pem" > "$SC/sb/cert_metadata.json"
mkdir -p "$SC/home/.acme.sh/d.example_ecc"
printf "Le_RenewHook=''\nLe_ReloadCmd=''\n" > "$SC/home/.acme.sh/d.example_ecc/d.example.conf"
rc=0
CRON_OUT="$CT/cron.txt" TIMER_OUT="$CT/empty.txt" \
HOME="$SC/home" SINGBOX_DIR="$SC/sb" CERT_META_FILE="$SC/sb/cert_metadata.json" \
CERT_ACME_DIR="$SC/sb/acme" PATH="$FB:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        out=$(_cert_selfcheck)
        printf "%s\n" "$out" | grep -q "未注册续期 hook" || exit 3
        printf "%s\n" "$out" | grep -q "剩" || exit 4
        printf "%s\n" "$out" | grep -q "同步" || exit 5' _ "$ROOT" || rc=$?
_eq "自检: 无 hook 要告警、证书一致时要报同步" "0" "$rc"

# 5.13 selfcheck 每条输出都必须是 "<ok|warn|fail>\t<文案>"（健康检查靠 tab 分列渲染）
rc=0
CRON_OUT="$CT/cron.txt" TIMER_OUT="$CT/empty.txt" \
HOME="$SC/home" SINGBOX_DIR="$SC/sb" CERT_META_FILE="$SC/sb/cert_metadata.json" \
CERT_ACME_DIR="$SC/sb/acme" PATH="$FB:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        _cert_selfcheck | while IFS=$'"'"'\t'"'"' read -r st msg; do
            case "$st" in ok|warn|fail) ;; *) exit 3 ;; esac
            [ -n "$msg" ] || exit 4
        done' _ "$ROOT" || rc=$?
_eq "自检输出格式 (状态\\t文案)" "0" "$rc"

# 5.14 cert.pem 对齐后 serial 必须与 acme 证书一致（这就是事故的判据）
rc=0
HOME="$SC/home" SINGBOX_DIR="$SC/sb" CERT_ACME_DIR="$SC/sb/acme" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        _cert_sync_cert d.example || exit 3
        s1=$(_cert_serial "$SINGBOX_DIR/cert.pem"); s2=$(_cert_serial "$SINGBOX_DIR/acme/d.example/fullchain.pem")
        [ -n "$s1" ] && [ "$s1" = "$s2" ] || exit 4
        [ "$(stat -c %a "$SINGBOX_DIR/cert.pem" 2>/dev/null || stat -f %Lp "$SINGBOX_DIR/cert.pem")" = "644" ] || exit 5' _ "$ROOT" || rc=$?
_eq "证书同步后 cert.pem 与 acme 序列号一致且权限 644" "0" "$rc"

# 5.15 _cert_ensure_hook 必须幂等：没 hook 才注册；已有 hook 不重复注册
#      （RenewHook 与 ReloadCmd 各存一份会让续期时白重启两遍 sing-box）
AH="$CT/acme4"; mkdir -p "$AH/home/.acme.sh/e.example_ecc" "$AH/sb/acme/e.example"
printf "Le_RenewHook=''\nLe_ReloadCmd=''\n" > "$AH/home/.acme.sh/e.example_ecc/e.example.conf"
: > "$CT/hook.log"
rc=0
ACME_ARGV_LOG="$CT/hook.log" ACME_BIN="$AD/home/.acme.sh/acme.sh" ACME_HOME="$AH/home/.acme.sh" \
HOME="$AH/home" SINGBOX_DIR="$AH/sb" CERT_ACME_DIR="$AH/sb/acme" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        _cert_ensure_hook e.example || exit 3' _ "$ROOT" || rc=$?
_eq "无 hook 时会注册（_cert_ensure_hook）" "0" "$rc"
if grep -q -- '--install-cert' "$CT/hook.log" && grep -q -- '--reloadcmd' "$CT/hook.log"; then
    _ok "注册用的参数是 --install-cert + --reloadcmd"
else
    _no "注册参数不对（应 --install-cert + --reloadcmd）"
fi

before=$(grep -c . "$CT/hook.log" 2>/dev/null || echo 0)
printf "Le_RenewHook='__ACME_BASE64__START_eA__ACME_BASE64__END_'\n" > "$AH/home/.acme.sh/e.example_ecc/e.example.conf"
rc=0
ACME_ARGV_LOG="$CT/hook.log" ACME_BIN="$AD/home/.acme.sh/acme.sh" ACME_HOME="$AH/home/.acme.sh" \
HOME="$AH/home" SINGBOX_DIR="$AH/sb" CERT_ACME_DIR="$AH/sb/acme" PATH="$CT/bin:$PATH" \
    bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/cert.sh"
        _cert_ensure_hook e.example || exit 3' _ "$ROOT" || rc=$?
after=$(grep -c . "$CT/hook.log" 2>/dev/null || echo 0)
_eq "已有 hook 时不重复注册" "$before" "$after"

echo ""
echo "── 6. P0 修复回归（校验 / 白名单 / TUIC / 原子写入）──"
# 6.1 _validate_domain：合法域名通过，含引号/空白/连续点拒绝
if _validate_domain "hk.brad.dpdns.org" && ! _validate_domain "a'b.example.com" && ! _validate_domain "a..b.com" && ! _validate_domain ""; then
    _ok "_validate_domain 正常/非法域名判定"
else
    _no "_validate_domain 判定异常"
fi

# 6.2 _validate_port：1-65535 通过，0/65536/非数字拒绝
if _validate_port 443 && _validate_port 65535 && ! _validate_port 0 && ! _validate_port 65536 && ! _validate_port abc; then
    _ok "_validate_port 范围判定（1-65535）"
else
    _no "_validate_port 范围判定异常"
fi

# 6.3 _validate_tag：tag 只能是字母数字 . _ -，含引号/空格拒绝
if _validate_tag "vless-reality-50001" && ! _validate_tag 'a"b' && ! _validate_tag "a b"; then
    _ok "_validate_tag 判定"
else
    _no "_validate_tag 判定异常"
fi

# 6.4 _verify_sha256：正确哈希通过，错误哈希拒绝（不发明哈希，只测函数本身）
printf 'hello' > "$TMP/sha.txt"
_good="$(sha256sum "$TMP/sha.txt" 2>/dev/null | awk '{print $1}')"
if _verify_sha256 "$TMP/sha.txt" "$_good" && ! _verify_sha256 "$TMP/sha.txt" "0000000000000000000000000000000000000000000000000000000000000000"; then
    _ok "_verify_sha256 正确通过、错误拒绝"
else
    _no "_verify_sha256 判定异常"
fi

# 6.5 TUIC 链接绝不能带 allow_insecure=1（P0 回归：小火箭会误判成 v4）
uri=$(_proto_tuic_uri "11111111-2222-3333-4444-555555555555" "password12345678" "82.152.161.198" "50003" "TUIC-Test" 2>/dev/null)
case "$uri" in
    *allow_insecure*) _no "TUIC 链接仍带 allow_insecure=1: $uri" ;;
    *"version=5"*) _ok "TUIC 链接为标准 v5 且不带 allow_insecure" ;;
    *) _no "TUIC 链接异常: $uri" ;;
esac

# 6.6 _proto_remove_inbound 用 --arg 传 tag：tag 含引号时不得破坏 JSON，
# 且应被 _validate_tag 拒绝而不是拼进 jq 程序
cat > "$CONFIG_FILE" <<'JSONEOF'
{"inbounds": [{"type": "vless", "tag": "vless-reality-50001", "listen_port": 50001}], "outbounds": []}
JSONEOF
if _proto_remove_inbound 'a"b' 2>/dev/null; then
    _no "_proto_remove_inbound 接受了非法 tag"
else
    _ok "_proto_remove_inbound 拒绝非法 tag"
fi
if _proto_remove_inbound "vless-reality-50001" 2>/dev/null && ! jq -e '.inbounds[] | select(.tag == "vless-reality-50001")' "$CONFIG_FILE" >/dev/null 2>&1; then
    _ok "_proto_remove_inbound 用 --arg 正常删除"
else
    _no "_proto_remove_inbound 删除失败"
fi

# 6.7 _atomic_write_json 带 --argjson：值含引号也不破坏 JSON
cat > "$CONFIG_FILE" <<'JSONEOF'
{"inbounds": [], "outbounds": []}
JSONEOF
if _atomic_write_json "$CONFIG_FILE" --argjson new '{"type":"anytls","tag":"anytls-50002","listen_port":50002,"users":[{"password":"a\"b"}]}' '.inbounds += [$new]' 2>/dev/null \
   && jq -e '.inbounds[0].users[0].password == "a\"b"' "$CONFIG_FILE" >/dev/null 2>&1; then
    _ok "_atomic_write_json --argjson 含引号值不破坏 JSON"
else
    _no "_atomic_write_json --argjson 含引号值异常"
fi

# 6.8 私钥权限检查：600 通过，非 600 报 fail
# 注意：selftest 全局开了 pipefail，`... | grep -q` 会在 grep 提前退出后
# 让写端收到 SIGPIPE（141），pipefail 会把整条管道判为失败——即使 grep
# 已经匹配到了。所以这里先把输出存进变量，再用 bash 模式匹配判定。
mkdir -p "$TMP/keyperm"
printf 'x' > "$TMP/keyperm/key.pem"; chmod 600 "$TMP/keyperm/key.pem"
printf 'x' > "$TMP/keyperm/cert.pem"; chmod 644 "$TMP/keyperm/cert.pem"
_keyperm_out=$(SINGBOX_DIR="$TMP/keyperm" bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/singbox.sh"; _sb_check_key_perms' _ "$ROOT" 2>/dev/null)
if [[ "$_keyperm_out" == *"私钥权限 600"* ]]; then
    _ok "私钥 600 时健康检查通过"
else
    _no "私钥 600 时健康检查未通过"
fi
chmod 644 "$TMP/keyperm/key.pem"
_keyperm_out=$(SINGBOX_DIR="$TMP/keyperm" bash -c 'set -euo pipefail; . "$1/lib/core.sh"; . "$1/lib/singbox.sh"; _sb_check_key_perms' _ "$ROOT" 2>/dev/null)
if [[ "$_keyperm_out" == *"fail"* ]]; then
    _ok "私钥 644 时健康检查报 fail"
else
    _no "私钥 644 时健康检查未报 fail"
fi

# 6.9 _sb_core_sha256：已知包名返回 pinned 哈希（带/不带 .tar.gz 后缀都行），
# 未知包名/未知版本返回空——安装入口靠这个空值失败关闭，而不是静默装没验过的包。
# 注意：这里的哈希是 2026-12-10 从 SagerNet 1.13.14 release 包算出的官方值，
# SB_VERSION 一改必须同步更新 _sb_core_sha256 与本用例。
if [ "$(_sb_core_sha256 "sing-box-1.13.14-linux-amd64.tar.gz")" = "f48703461a15476951ac4967cdad339d986f4b8096b4eb3ff0829a500502d697" ] && \
   [ "$(_sb_core_sha256 "sing-box-1.13.14-linux-amd64-musl")" = "d5b46de6498427bccfeb87dbafcde4dbefdfe35680020d07d286ad915f0bfb34" ] && \
   [ "$(_sb_core_sha256 "sing-box-1.13.14-linux-arm64.tar.gz")" = "4742df6a4314e8ecc41736849fca6d73b8f9e91b6e8b06ee794ff17ba180579e" ] && \
   [ "$(_sb_core_sha256 "sing-box-1.13.14-linux-arm64-musl.tar.gz")" = "edec18488af35a93cf8b362063146fdd7b557ef9862710ee77a1f4adb5c70118" ] && \
   [ -z "$(_sb_core_sha256 "sing-box-1.13.14-linux-armv7.tar.gz")" ] && \
   [ -z "$(_sb_core_sha256 "sing-box-9.9.9-linux-amd64.tar.gz")" ]; then
    _ok "_sb_core_sha256 已知包返回 pinned 哈希、未知包返回空"
else
    _no "_sb_core_sha256 哈希表异常"
fi

# 6.10 其余下载的 pinned SHA256（2026-12-11 核对）：
# jq 1.7.1 与官方 sha256sum.txt 一致；cloudflared 2026.12.0 与 release
# 正文官方清单一致；warp-plus / openssl / acme.sh 为从官方包直接算出。
# 版本一改必须同步更新 lib/core.sh 里的哈希表与本用例。
if [ "$(_jq_sha256 amd64)" = "5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5" ] && \
   [ "$(_jq_sha256 arm64)" = "4dd2d8a0661df0b22f1bb9a1f9830f06b6f3b8f7d91211a1ef5d7c4f06a8b4a5" ] && \
   [ "$(_cloudflared_sha256 amd64)" = "55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef" ] && \
   [ "$(_cloudflared_sha256 arm64)" = "113022beb797eb4bb1fa4a32f451aac7ea013dbfad1a55ee22b59c424bf2d373" ] && \
   [ "$(_warp_plus_sha256 amd64)" = "380d2c8655b33db818adf407c706d52d14c2ab1764e702e91f356a7d7d9c3c98" ] && \
   [ "$(_warp_plus_sha256 arm64)" = "c0b430c117eaa33513fa012aca983303ee88a4bda0f935dc62ff016109e492f3" ] && \
   [ "$(_openssl_deb_sha256 amd64)" = "2e86f83c3b7024950b2c1a492871219265ac25338503a8eb5d3fc9fc3f78c042" ] && \
   [ "$(_openssl_deb_sha256 arm64)" = "f61d803abb5210e1487dee3efb0cde598eae6d3155c809a21c81c40d0f4fb5f7" ] && \
   [ "$(_acme_sha256)" = "b605e8d65db2002d4c54d1f065d67c3317b7758cf1fe2ebb61bbefc5635d2c7b" ] && \
   [ -z "$(_jq_sha256 armv7)" ] && [ -z "$(_cloudflared_sha256 armv7)" ] && \
   [ -z "$(_warp_plus_sha256 armv7)" ] && [ -z "$(_openssl_deb_sha256 armv7)" ]; then
    _ok "其余下载 pinned SHA256 已知架构返回哈希、未知架构返回空"
else
    _no "其余下载 pinned SHA256 哈希表异常"
fi

echo ""
echo "────────────────────────────────────────────"
if [ "$FAIL" -eq 0 ]; then
    printf '  \033[0;32m全部通过\033[0m (%d 项)\n\n' "$PASS"
    exit 0
fi
printf '  \033[0;31m失败 %d 项\033[0m / 通过 %d 项\n\n' "$FAIL" "$PASS"
exit 1
