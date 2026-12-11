#!/bin/bash
# ============================================================
# core.sh — Singbox-Pro 核心工具模块
# 被 sb.sh source 加载，也可独立运行进行环境检测
# ============================================================
# 管理脚本版本号 SSOT（唯一字面量来源）:
#   所有模块 *_MOD_VERSION / SCRIPT_VERSION 都引用它。
#   运行时优先从 git 仓库自动派生精确版本 (vX.Y.Z / vX.Y.Z-N-ghash / vX.Y.Z-dirty)，
#   非 git 安装 (curl 逐文件部署，无 .git) 时回退到下方字面量常量。
export PROJECT_VERSION_FALLBACK="2.2.18"

# 从 git 推导精确版本号；不在 git 仓库中则返回 fallback
_get_project_version() {
    local fallback="${PROJECT_VERSION_FALLBACK}"
    if command -v git >/dev/null 2>&1; then
        local root
        root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)"
        if [ -n "$root" ]; then
            local d
            d="$(git -C "$root" describe --tags --dirty 2>/dev/null || true)"
            [ -n "$d" ] && fallback="${d#v}"
        fi
    fi
    printf '%s' "$fallback"
}

export PROJECT_VERSION="$(_get_project_version)"
export SCRIPT_VERSION="${PROJECT_VERSION}"

# --- 颜色定义 ---
if [ -z "${RED:-}" ]; then
    export RED='\033[0;31m'
    export GREEN='\033[0;32m'
    export YELLOW='\033[0;33m'
    export CYAN='\033[0;36m'
    export BLUE='\033[0;34m'
    export ORANGE='\033[0;33m'
    export NC='\033[0m'
fi

# --- 打印函数 (强制输出到 stderr，防止干扰变量捕获) ---
# 注意：每个函数独立判断是否已定义。
# 此前把全部函数绑在 `if ! declare -f _info` 下，若调用方（如 install.sh）已定义
# _info，则 _success/_error 等会被整体跳过导致「command not found」。
# 改为逐个守卫后，无论调用方定义了哪些，缺的函数都会被补全。
if ! declare -f _info >/dev/null 2>&1; then
    _info()    { echo -e "${CYAN}[信息] $1${NC}" >&2; }
fi
if ! declare -f _success >/dev/null 2>&1; then
    _success() { echo -e "${GREEN}[成功] $1${NC}" >&2; }
fi
if ! declare -f _warn >/dev/null 2>&1; then
    _warn()    { echo -e "${YELLOW}[注意] $1${NC}" >&2; }
fi
if ! declare -f _warning >/dev/null 2>&1; then
    _warning() { _warn "$1"; }  # 别名兼容
fi
if ! declare -f _ok >/dev/null 2>&1; then
    _ok()      { _success "$1"; }  # 别名兼容
fi
if ! declare -f _error >/dev/null 2>&1; then
    _error()   { echo -e "${RED}[错误] $1${NC}" >&2; }
fi

# --- 根权限检测 ---
if ! declare -f _check_root >/dev/null 2>&1; then
    _check_root() {
        if [[ $EUID -ne 0 ]]; then
            _error "此脚本必须以 root 权限运行。"
            exit 1
        fi
    }
fi

# --- URL 编解码 ---
if ! declare -f _url_decode >/dev/null 2>&1; then
    _url_decode() {
        local data="${1//+/ }"
        printf '%b' "${data//%/\\x}"
    }
fi

if ! declare -f _url_encode >/dev/null 2>&1; then
    _url_encode() {
        printf '%s' "$1" | jq -sRr @uri
    }
fi

# --- SS Base64 编码 (无 Padding) ---
if ! declare -f _ss_base64_encode >/dev/null 2>&1; then
    _ss_base64_encode() {
        printf '%s' "$1" | base64 | tr -d '\n\r ' | sed 's/=//g'
    }
fi

# --- 系统环境检测 ---
if ! declare -f _detect_init_system >/dev/null 2>&1; then
    _detect_init_system() {
        # systemd 真正可用需 PID1 为 systemd（/run/systemd/system 目录存在）。
        # 部分容器/虚拟化环境带有 systemctl 二进制但并未运行 systemd，
        # 此时若误判为 systemd，会导致 unit 文件写了却启动不了（Unit not found）。
        if [ -d /run/systemd/system ] && command -v systemctl &>/dev/null; then
            export INIT_SYSTEM="systemd"
            export SERVICE_FILE="/etc/systemd/system/sing-box.service"
        elif command -v rc-service &>/dev/null || [ -f /sbin/openrc-run ]; then
            export INIT_SYSTEM="openrc"
            export SERVICE_FILE="/etc/init.d/sing-box"
        else
            # 无可用 init 系统（常见于面板/虚拟化容器），用 nohup 直接拉起
            export INIT_SYSTEM="nohup"
            export SERVICE_FILE=""
        fi
    }
fi
# --- 架构检测 (SSOT，被 install.sh/singbox.sh/argo.sh/warp.sh 共用) ---
if ! declare -f _get_arch >/dev/null 2>&1; then
    _get_arch() {
        local arch=$(uname -m)
        case $arch in
            x86_64|amd64) echo "amd64" ;;
            aarch64|arm64) echo "arm64" ;;
            armv7l)        echo "armv7" ;;
            *)             echo "amd64" ;;
        esac
    }
fi

# --- musl libc 检测 (SSOT，install.sh/singbox.sh 下载核心时判断用 musl 还是 glibc 包) ---
# 只认 Alpine 文件太窄（其他 musl 发行版如 Void/VyOS/某些容器会漏判）；
# 最可靠的是直接看动态加载器：musl 系统有 /lib/ld-musl-*.so.1，glibc 是 /lib64/ld-linux-*.so.2。
# 返回 0 = musl，1 = glibc/未知。
if ! declare -f _is_musl >/dev/null 2>&1; then
    _is_musl() {
        # 1) 动态加载器：musl 特征最硬
        if compgen -G '/lib/ld-musl-*.so.1' >/dev/null 2>&1 || \
           compgen -G '/usr/lib/ld-musl-*.so.1' >/dev/null 2>&1; then
            return 0
        fi
        # 2) ldd --version 第一行：musl 打印 "musl libc ..."，glibc 打印 "ldd (GNU libc)"
        if command -v ldd >/dev/null 2>&1; then
            if ldd --version 2>&1 | head -1 | grep -qi 'musl'; then
                return 0
            fi
        fi
        # 3) 发行版文件兜底：Alpine 特征
        [ -f /etc/alpine-release ] && return 0
        return 1
    }
fi

[ -z "${INIT_SYSTEM:-}" ] && _detect_init_system

# --- 系统信息获取 ---
if ! declare -f _get_os_info >/dev/null 2>&1; then
    _get_os_info() {
        local os_info="未知"
        if [ -f /etc/os-release ]; then
            os_info=$(grep -E "^PRETTY_NAME=" /etc/os-release 2>/dev/null | cut -d'"' -f2 | head -1)
            [ -z "$os_info" ] && os_info=$(grep -E "^NAME=" /etc/os-release 2>/dev/null | cut -d'"' -f2 | head -1)
        fi
        [ -z "$os_info" ] && os_info=$(uname -s)
        echo "$os_info"
    }
fi

# --- 网卡 IPv4 读取 ---
# 取第一个「非回环 / 非 docker 网桥 / 非 veth / 非 WARP 隧道」的 IPv4。
#
# 【v2.2.17 修的坑】旧写法是
#     ip -4 addr show scope global | grep 'inet ' | grep -v 'docker\|br-\|veth\|wgcf\|lo'
# 想用 grep -v 'lo' 排掉 lo 回环，但每一行正常地址都带 "scope global"，
# "global" 里含 "lo" → 整行被一起过滤掉 → 结果永远是空 → 「网卡优先」从未生效，
# 每次都退到 API 探测（WARP 出口被劫持时就拿到不可入站的 IP）。
# 实测：机器上跑这条管道输出为空，rc=1。
# 改为按「接口名整词」判断（与 _nic_ipv6_list 同一套做法），不再对整行做子串匹配。
if ! declare -f _nic_ipv4 >/dev/null 2>&1; then
    _nic_ipv4() {
        { ip -4 addr show scope global 2>/dev/null | awk '
            /^[0-9]+: / {
                iface = $2; sub(/:$/, "", iface); sub(/@.*/, "", iface)
                skip = (iface ~ /^(lo|docker|br-|veth|wgcf|tailscale|zt|tun|wg)/)
                next
            }
            /inet / && !skip {
                split($2, a, "/")
                if (a[1] == "") next
                print a[1]; exit
            }'; } || true
    }
fi

# --- 公网 IP (带全局缓存) ---
# NAT VPS 环境下 API 返回的出口 IP 可能不等于面板分配的端口映射 IP
# 设置 SERVER_IP_OVERRIDE 强制使用指定 IP，例如:
#   export SERVER_IP_OVERRIDE=108.62.161.75 && bash sb.sh
server_ip=""
if ! declare -f _get_public_ip >/dev/null 2>&1; then
    _get_public_ip() {
        [ -n "$server_ip" ] && [ "$server_ip" != "null" ] && { echo "$server_ip"; return; }
        local ip nic_private=""

        # 最高优先级：手动覆盖 (NAT VPS 场景)
        if [ -n "${SERVER_IP_OVERRIDE:-}" ]; then
            server_ip="$SERVER_IP_OVERRIDE"
            echo "$server_ip"
            return
        fi

        # 从网卡读取真实 IP (避免 wgcf/WARP 劫持公网 API)
        # 注意: 纯 IPv6 机器/无 ip 命令时必须兜住, 否则 pipefail+set -e 会把整个面板带走
        # 用 awk 取地址列而非 grep -oP: BusyBox/BSD grep 不支持 -P，在 Alpine 上会
        # 静默返回空 → 退回 API 探测 → NAT 机器拿到出口 IP(曾导致全部节点 -1)
        ip="$(_nic_ipv4)"
        if [ -n "$ip" ] && ! _is_private_ip "$ip"; then
            server_ip="$ip"
            echo "$ip"
            return
        fi
        # 网卡有地址但是内网段 → 说明这台机器在 NAT 后面，下面探测到的只是「出口」
        [ -n "$ip" ] && nic_private=1

        # 网卡无公网 IP → API 查询
        ip=$( { timeout 5 curl -s4 --max-time 2 icanhazip.com 2>/dev/null || \
             timeout 5 curl -s4 --max-time 2 ipinfo.io/ip 2>/dev/null || \
             timeout 5 curl -s4 --max-time 2 ifconfig.me 2>/dev/null || \
             timeout 5 curl -s4 --max-time 2 ip.sb 2>/dev/null; } || true)
        [ -z "$ip" ] && ip=$( { timeout 5 curl -s6 --max-time 2 icanhazip.com 2>/dev/null || \
                              timeout 5 curl -s6 --max-time 2 ipinfo.io/ip 2>/dev/null; } || true)
        # 网卡是内网 + 探测到 WARP/CDN 出口 IP → 几乎可以肯定不是可入站的入口 IP
        # （常见于 NAT LXC / 宿主机 WARP 出站，节点会全部连接超时）
        if [ -z "$ip" ]; then
            _warn "未能探测到公网 IP（无外网出口或探测接口被墙），节点链接里的地址会是空的。"
            _warn "菜单 [11] 入口 IP/出站 → [1]：手动填面板给的入口 IP 或域名。"
        elif _is_private_ip "$ip"; then
            # 内网 / CGNAT 地址在公网上不可达，用它生成节点 = 客户端全部超时
            _warn "探测到的地址 ${ip} 属于内网 / 运营商 NAT(CGNAT) 段，外部连不进来。"
            _warn "菜单 [11] 入口 IP/出站 → [1]：填面板给的入口 IP 或域名。"
        elif _is_warp_or_cdn_ip "$ip"; then
            _warn "探测到的公网 IP ${ip} 属于 Cloudflare WARP 出口段，很可能无法入站连接。"
            _warn "NAT/LXC 机器：菜单 [11] 入口 IP/出站 → [1] 填面板给的真实入口 IP。"
        elif [ -n "$nic_private" ]; then
            # NAT 机器：出口 IP 不等于入口 IP（面板给的映射地址可能完全不同）
            _warn "本机网卡是内网地址（NAT 环境），入口地址取自出口探测 ${ip}，两者不一定相同。"
            _warn "连不上就去 菜单 [11] 入口 IP/出站 → [1] 填面板给的入口 IP / 域名。"
        fi
        server_ip="$ip"
        echo "$ip"
    }
fi
_get_ip() { _get_public_ip; }

# --- WARP / CDN 出口 IP 识别 ---
# Cloudflare WARP 出口段:
#   IPv4 104.16.0.0/12 (104.16-104.31)、188.114.96.0/19 (188.114.96-127)
#   IPv6 2a09:bac1::/32
# 机器出站走 WARP 或 NAT 时，公网 API 探测到的是「出口 IP」而非可入站的「入口 IP」，
# 用它生成节点会导致客户端全部超时。此处仅用于告警，不阻断流程（部分地区确为真实入口）。
if ! declare -f _is_warp_or_cdn_ip >/dev/null 2>&1; then
    _is_warp_or_cdn_ip() {
        local ip="${1:-}"
        [ -z "$ip" ] && return 1
        case "$ip" in
            104.1[6-9].*|104.2[0-9].*|104.3[0-1].*)        return 0 ;;   # 104.16.0.0/12
            188.114.9[6-9].*|188.114.1[0-1][0-9].*|188.114.12[0-7].*) return 0 ;;  # 188.114.96.0/19
            2a09:bac1:*|2A09:BAC1:*)                        return 0 ;;   # WARP IPv6
        esac
        return 1
    }
fi

# ============================================================
# 内网 / CGNAT 地址识别
# ============================================================
# 内网地址在公网上不可达，用它生成节点 = 客户端全部超时（NAT VPS 踩过多次）。
# 除 RFC1918 外还要覆盖：
#   - 100.64.0.0/10  运营商级 NAT（部分 NAT VPS 的网卡就是这个段）
#   - 169.254.0.0/16 链路本地（DHCP 失败时的自赋值）
#   - fc00::/7 ULA、fe80::/10 链路本地 IPv6
if ! declare -f _is_private_ip >/dev/null 2>&1; then
    _is_private_ip() {
        local ip="${1:-}"
        [ -z "$ip" ] && return 1
        case "$ip" in
            10.*|127.*|169.254.*|192.168.*)                        return 0 ;;
            172.1[6-9].*|172.2[0-9].*|172.3[0-1].*)                return 0 ;;
            100.6[4-9].*|100.[7-9][0-9].*|100.1[0-1][0-9].*|100.12[0-7].*) return 0 ;;
            [fF][cCdD]*)                                           return 0 ;;  # ULA
            [fF][eE][89aAbB]*)                                     return 0 ;;  # fe80::/10
            ::1)                                                   return 0 ;;
        esac
        return 1
    }
fi

# ============================================================
# IPv6 入口自检（IPv4 链路被封时的绕行方案）
# ============================================================
# 场景：客户端到 VPS 的 IPv4 被封锁/绕路（节点超时，或延迟高得离谱）。
# 若 VPS 有「原生公网 IPv6」且入站双栈监听，把节点地址换成 IPv6 即可绕开 IPv4 链路。
# 注意：这与「IPv6 优化」菜单完全是两回事 —— 那个改的是服务端出站 DNS 的解析顺序，
#       跟客户端用什么地址连进来没有任何关系。

# 列出网卡上的公网 IPv6（排除 ULA fd/fc、链路本地 fe80、回环）
# 输出格式: "<地址> static|dynamic"，static 才是稳定地址（dynamic 是 SLAAC/临时地址）
# 注意: sb.sh 开 set -euo pipefail，管道任一环失败都会炸，尾部必须 || true
_nic_ipv6_list() {
    { ip -6 addr show scope global 2>/dev/null | awk '
        /^[0-9]+: / {
            iface = $2; sub(/:$/, "", iface)
            skip = (iface ~ /docker|br-|veth|wgcf|^lo$|tailscale|^zt|^tun|^wg/)
            next
        }
        /inet6/ && !skip {
            split($2, a, "/"); addr = a[1]
            if (addr ~ /^(fd|fc|fe80)/ || addr == "::1") next
            kind = ($0 ~ /dynamic|temporary|mngtmpaddr/) ? "dynamic" : "static"
            print addr " " kind
        }'; } || true
}

# 优先返回静态 IPv6（无静态时退回第一个 dynamic）
_nic_ipv6_preferred() {
    local list static any
    list="$(_nic_ipv6_list)"
    if [ -z "$list" ]; then
        return 0
    fi
    static="$(printf '%s\n' "$list" | awk '$2=="static"{print $1; exit}')"
    if [ -n "$static" ]; then printf '%s' "$static"; return 0; fi
    any="$(printf '%s\n' "$list" | awk 'NR==1{print $1}')"
    printf '%s' "$any"
    return 0
}

# 出站 IPv6（带缓存）—— 与网卡地址不一致说明走了隧道，该地址不可用于入站
_ipv6_egress_cache=""
_ipv6_egress_ip() {
    if [ -n "$_ipv6_egress_cache" ]; then
        [ "$_ipv6_egress_cache" = "NONE" ] && return 0
        printf '%s' "$_ipv6_egress_cache"; return 0
    fi
    local ip6
    ip6=$(timeout 6 curl -s6 --max-time 4 ip.sb 2>/dev/null || true)
    if [ -z "$ip6" ]; then
        ip6=$(timeout 6 curl -s6 --max-time 4 icanhazip.com 2>/dev/null || true)
    fi
    if [ -z "$ip6" ]; then
        ip6=$(timeout 6 curl -s6 --max-time 4 ifconfig.me 2>/dev/null || true)
    fi
    ip6="$(printf '%s' "$ip6" | tr -d '[:space:]')"
    if [ -z "$ip6" ]; then _ipv6_egress_cache="NONE"; return 0; fi
    _ipv6_egress_cache="$ip6"
    printf '%s' "$ip6"
    return 0
}

# 入站是否双栈监听：inbound 的 listen 为 "::" 或未设置才接受 IPv6 连接。
# 只要有一个 inbound 写了 IPv4 地址（如 0.0.0.0）就返回 1
_ipv6_inbound_dualstack() {
    local cfg="${CONFIG_FILE:-${SINGBOX_DIR}/config.json}"
    [ -f "$cfg" ] || return 0
    command -v jq >/dev/null 2>&1 || return 0
    local bad
    bad=$( { jq -r '.inbounds[]?.listen // "::"' "$cfg" 2>/dev/null \
          | grep -v '^::[[:space:]]*$' | grep -v '^::$' | head -1; } || true)
    if [ -z "$bad" ]; then
        return 0
    fi
    return 1
}

# IPv6 防火墙提示（不自动改规则，只提示）
# 输出: "无防火墙(全放行)" / "已装 ip6tables，请确认放行端口" / "INPUT 默认 DROP，需手动放行"
_ipv6_firewall_note() {
    if ! command -v ip6tables >/dev/null 2>&1; then
        printf '%s' "未检测到 ip6tables（默认全放行）"
        return 0
    fi
    local rules
    rules=$( { ip6tables -S 2>/dev/null | grep -vE '^-P (INPUT|FORWARD|OUTPUT) ACCEPT' | head -5; } || true)
    if [ -z "$rules" ]; then
        printf '%s' "无 IPv6 防火墙规则（全放行）"
        return 0
    fi
    if ip6tables -S 2>/dev/null | grep -qE '^-P INPUT (DROP|REJECT)'; then
        printf '%s' "ip6tables INPUT 默认 DROP，需手动放行节点端口"
        return 0
    fi
    printf '%s' "ip6tables 有规则，请确认已放行节点端口"
    return 0
}

# 综合自检：打印诊断报告
# 返回 0 = 可以用 IPv6 入口；1 = 不满足条件
_ipv6_ingress_report() {
    local cfg="${CONFIG_FILE:-${SINGBOX_DIR}/config.json}"
    local nic6 egress dual fw ok=0
    nic6="$(_nic_ipv6_preferred)"
    egress="$(_ipv6_egress_ip)"

    echo -e "  网卡公网 IPv6 : ${GREEN}${nic6:-无}${NC}"
    echo -e "  出站 IPv6     : ${egress:-无}"
    if [ -n "$nic6" ] && [ -n "$egress" ]; then
        if [ "$nic6" = "$egress" ]; then
            echo -e "  地址一致性    : ${GREEN}一致（原生 IPv6，可入站）${NC}"
        else
            echo -e "  地址一致性    : ${RED}不一致${NC} —— 出站走了隧道/中转，此地址不能用于入站"
            ok=1
        fi
    elif [ -z "$nic6" ]; then
        echo -e "  地址一致性    : ${RED}本机没有公网 IPv6${NC}"
        ok=1
    elif [ -z "$egress" ]; then
        echo -e "  地址一致性    : ${YELLOW}无法探测出站 IPv6${NC} —— 不阻断，但请自行确认非隧道出口"
    fi

    if _ipv6_inbound_dualstack; then
        echo -e "  入站监听      : ${GREEN}:: 双栈（IPv6 可连）${NC}"
    else
        echo -e "  入站监听      : ${RED}存在仅 IPv4 的 inbound${NC} —— 需把 listen 改成 :: 才能用 IPv6"
        ok=1
    fi

    fw="$(_ipv6_firewall_note)"
    echo -e "  IPv6 防火墙   : $fw"
    case "$fw" in
        *"全放行"*|*"未检测"*) ;;
        *) echo -e "                  ${YELLOW}如连不上，先检查这条${NC}" ;;
    esac
    return $ok
}

# --- IPv6 (带缓存) ---
ipv6_cache=""
_get_ipv6() {
    [ -n "$ipv6_cache" ] && [ "$ipv6_cache" != "null" ] && { echo "$ipv6_cache"; return; }
    local ip6
    ip6=$( { timeout 3 curl -s6 --max-time 2 icanhazip.com 2>/dev/null || \
          timeout 3 curl -s6 --max-time 2 ifconfig.me 2>/dev/null || \
          timeout 3 curl -s6 --max-time 2 ipv6.icanhazip.com 2>/dev/null; } || true)
    [ -z "$ip6" ] && ipv6_cache="无" || ipv6_cache="$ip6"
    echo "$ipv6_cache"
}

# --- BBR 状态 ---
_get_bbr() {
    local cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null)
    [ -z "$cc" ] && { echo -e "${RED}?${NC}"; return; }
    if echo "$cc" | grep -qi "bbr"; then
        echo -e "${GREEN}${cc}${NC}"
    else
        echo -e "${YELLOW}${cc}${NC}"
    fi
}

# --- 国家代码 → 中文名称 ---
_country_cn() {
    case "$1" in
        US) echo "美国" ;;
        JP) echo "日本" ;;
        HK) echo "香港" ;;
        SG) echo "新加坡" ;;
        DE) echo "德国" ;;
        GB) echo "英国" ;;
        NL) echo "荷兰" ;;
        FR) echo "法国" ;;
        KR) echo "韩国" ;;
        CA) echo "加拿大" ;;
        AU) echo "澳大利亚" ;;
        IN) echo "印度" ;;
        BR) echo "巴西" ;;
        RU) echo "俄罗斯" ;;
        TW) echo "台湾" ;;
        CN) echo "中国" ;;
        VN) echo "越南" ;;
        TH) echo "泰国" ;;
        MY) echo "马来西亚" ;;
        ID) echo "印度尼西亚" ;;
        PH) echo "菲律宾" ;;
        SE) echo "瑞典" ;;
        CH) echo "瑞士" ;;
        IT) echo "意大利" ;;
        ES) echo "西班牙" ;;
        *) echo "$1" ;;
    esac
}

# --- VPS 地区 (带缓存，多 API 回退) ---
region_cache=""
_get_region() {
    [ -n "$region_cache" ] && { echo "$region_cache"; return; }
    local data country city country_cn

    # 尝试主 API: ipinfo.io
    data=$(timeout 3 curl -s --max-time 2 'https://ipinfo.io/json' 2>/dev/null)
    if [ -z "$data" ] || ! echo "$data" | jq -e '.country' >/dev/null 2>&1; then
        # 备用 API: ip-api.com
        data=$(timeout 3 curl -s --max-time 2 'http://ip-api.com/json/?fields=country,city' 2>/dev/null)
    fi
    if [ -z "$data" ] || ! echo "$data" | jq -e '.country' >/dev/null 2>&1; then
        # 备用 API: freeipapi.com
        data=$(timeout 3 curl -s --max-time 2 'https://freeipapi.com/api/json' 2>/dev/null)
    fi

    if [ -n "$data" ]; then
        country=$(echo "$data" | jq -r '.country // .countryCode // .country_code // ""' 2>/dev/null)
        city=$(echo "$data" | jq -r '.city // .cityName // ""' 2>/dev/null)
        if [ -n "$country" ] && [ "$country" != "null" ]; then
            country_cn=$(_country_cn "$country")
            [ -n "$city" ] && [ "$city" != "null" ] && region_cache="${country_cn} ${city}" || region_cache="${country_cn}"
        fi
    fi

    [ -z "$region_cache" ] && region_cache="未知"
    echo "$region_cache"
}

# --- 端口占用检查 ---
if ! declare -f _check_port_occupied >/dev/null 2>&1; then
    _check_port_occupied() {
        local port=$1 proto=${2:-tcp}
        if [[ "$proto" == "tcp" ]]; then
            command -v ss &>/dev/null && ss -lnpt 2>/dev/null | grep -q ":${port} " && return 0
            netstat -lnpt 2>/dev/null | grep -q ":${port} " && return 0
        else
            command -v ss &>/dev/null && ss -lnpu 2>/dev/null | grep -q ":${port} " && return 0
            netstat -lnpu 2>/dev/null | grep -q ":${port} " && return 0
        fi
        return 1
    }
fi

# --- JSON 原子修改 ---
# P0 修复：旧实现用固定 "${file}.tmp"，无锁、无 fsync，两个 sb 进程并发改配置会互相覆盖。
# 现在用同目录 mktemp（保证 mv 是同文件系统原子替换）+ flock（有 flock 时串行化），
# 写后校验 JSON 有效才替换，失败保留原文件。
if ! declare -f _atomic_modify_json >/dev/null 2>&1; then
    _atomic_modify_json() {
        local file="$1" filter="$2"
        [ ! -f "$file" ] && return 1
        local dir tmp lock_fd
        dir="$(dirname "$file")"
        tmp="$(mktemp "${dir}/.sb-json.XXXXXX" 2>/dev/null)" || return 1
        if command -v flock >/dev/null 2>&1; then
            exec {lock_fd}>"${file}.lock" 2>/dev/null || lock_fd=""
            if [ -n "$lock_fd" ]; then
                flock "$lock_fd" 2>/dev/null || true
            fi
        fi
        if jq "$filter" "$file" > "$tmp" 2>/dev/null && jq empty "$tmp" 2>/dev/null; then
            chmod 600 "$tmp" 2>/dev/null || true
            mv -f "$tmp" "$file"
            [ -n "${lock_fd:-}" ] && exec {lock_fd}>&- 2>/dev/null || true
            return 0
        fi
        _error "JSON 修改失败: $file"
        rm -f "$tmp"
        [ -n "${lock_fd:-}" ] && exec {lock_fd}>&- 2>/dev/null || true
        return 1
    }
fi

# _atomic_write_json <文件> [jq 选项...] <filter>：_atomic_modify_json 的带参版，
# 用法：_atomic_write_json "$CONFIG_FILE" --argjson new "$json" '.inbounds += [$new]'
# jq 选项必须在 filter 之前传，函数内部按此顺序调用 jq。
if ! declare -f _atomic_write_json >/dev/null 2>&1; then
    _atomic_write_json() {
        local file="$1"; shift
        [ -f "$file" ] || return 1
        local dir tmp lock_fd filter
        dir="$(dirname "$file")"
        tmp="$(mktemp "${dir}/.sb-json.XXXXXX" 2>/dev/null)" || return 1
        # 最后一个参数是 filter，前面的是 jq 选项（--arg/--argjson 等）
        filter="${@: -1}"
        set -- "${@:1:$#-1}"
        if command -v flock >/dev/null 2>&1; then
            exec {lock_fd}>"${file}.lock" 2>/dev/null || lock_fd=""
            [ -n "$lock_fd" ] && flock "$lock_fd" 2>/dev/null || true
        fi
        if jq "$@" "$filter" "$file" > "$tmp" 2>/dev/null && jq empty "$tmp" 2>/dev/null; then
            chmod 600 "$tmp" 2>/dev/null || true
            mv -f "$tmp" "$file"
            [ -n "${lock_fd:-}" ] && exec {lock_fd}>&- 2>/dev/null || true
            return 0
        fi
        _error "JSON 修改失败: $file"
        rm -f "$tmp"
        [ -n "${lock_fd:-}" ] && exec {lock_fd}>&- 2>/dev/null || true
        return 1
    }
fi

# --- 输入白名单校验（P0-5：用户输入进 jq/配置前先收口） ---
# 域名：RFC 1035 形状，拒绝引号、反斜杠、空白、Shell 元字符；长度 ≤253。
if ! declare -f _validate_domain >/dev/null 2>&1; then
    _validate_domain() {
        local d="${1:-}"
        [ -n "$d" ] || return 1
        [ "${#d}" -le 253 ] || return 1
        case "$d" in
            *[!A-Za-z0-9.-]*|.*|*.|*..*) return 1 ;;
        esac
        printf '%s' "$d" | grep -qE '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$' 2>/dev/null
    }
fi
# 端口：纯数字且 1-65535。
if ! declare -f _validate_port >/dev/null 2>&1; then
    _validate_port() {
        local p="${1:-}"
        case "$p" in
            ''|*[!0-9]*) return 1 ;;
        esac
        [ "$p" -ge 1 ] 2>/dev/null && [ "$p" -le 65535 ] 2>/dev/null
    }
fi
# 名称/tag：拒绝引号、反斜杠、$、反引号、分号、管道、尖括号、括号等注入字符；长度 1-64。
if ! declare -f _validate_name >/dev/null 2>&1; then
    _validate_name() {
        local n="${1:-}"
        [ -n "$n" ] || return 1
        [ "${#n}" -le 64 ] || return 1
        case "$n" in
            *\"*|*\'*|*\\*|*\$*|*\`*|*\;*|*\|*|*\&*|*\<*|*\>*|*\(*|*\)*|*\{*|*\}*|*\[*|*\]*|*$'\n'*) return 1 ;;
        esac
        return 0
    }
fi
if ! declare -f _validate_tag >/dev/null 2>&1; then
    _validate_tag() {
        local t="${1:-}"
        [ -n "$t" ] || return 1
        printf '%s' "$t" | grep -qE '^[A-Za-z0-9._-]+$' 2>/dev/null
    }
fi

# --- 下载校验（P0-1） ---
# _verify_sha256 <文件> <期望 sha256>：失败关闭（返回 1），不删除文件，由调用方清理。
# _verify_against_checksums_file <文件> <校验和文件> [文件名]：在官方校验和文件里找对应行校验。
# _dl_verified <url> <目标> [期望 sha256] [校验和文件 url]：先下载到同目录临时文件，
#   有期望哈希或校验和文件时必须校验通过才落盘；两者都没有时只做大小/可执行检查，
#   并明确告警（见 TODO），绝不静默跳过校验这一步。
# 已 pin 的下载（2026-12-11 核对，见各 _*_sha256 函数注释）：
#   jq 1.7.1：官方 sha256sum.txt 交叉验证通过；
#   cloudflared 2026.12.0：release 正文的官方 SHA256 清单交叉验证通过
#     （Cloudflare 不提供 .sha256 文件，release 正文清单即权威来源）；
#   warp-plus v1.2.6、openssl-crossbuild 3.5.0 .deb、acme.sh 3.1.8：
#     上游不提供校验和文件，哈希为从官方 release 包直接算出（与 sing-box
#     1.13.14 的 pin 方式相同），属 trust-on-first-download。
#   sing-box 不走这条路：SagerNet 1.13.14 不提供校验和文件，改用下面的
#   _sb_core_sha256() pinned SHA256（见 _sb_install_core / install.sh _step_singbox）。
if ! declare -f _verify_sha256 >/dev/null 2>&1; then
    _verify_sha256() {
        local file="$1" expected="$2"
        [ -f "$file" ] || return 1
        [ -n "$expected" ] || return 1
        command -v sha256sum >/dev/null 2>&1 || { _warn "无 sha256sum，无法校验 $file"; return 1; }
        local got
        got="$(sha256sum "$file" 2>/dev/null | awk '{print $1}')"
        [ -n "$got" ] && [ "$got" = "$expected" ]
    }
fi
if ! declare -f _verify_against_checksums_file >/dev/null 2>&1; then
    _verify_against_checksums_file() {
        local file="$1" sums="$2" base="${3:-$(basename "$file")}"
        [ -f "$file" ] && [ -f "$sums" ] || return 1
        command -v sha256sum >/dev/null 2>&1 || return 1
        local line
        line="$(grep -F "  $base" "$sums" 2>/dev/null | head -1)"
        [ -n "$line" ] || line="$(grep -F " *$base" "$sums" 2>/dev/null | head -1)"
        [ -n "$line" ] || return 1
        (cd "$(dirname "$file")" && printf '%s\n' "$line" | sha256sum -c - >/dev/null 2>&1)
    }
fi
# --- sing-box 核心包 pinned SHA256（SB_VERSION=1.13.14 专用） ---
# _sb_core_sha256 <包名>：返回该包的官方 SHA256，查不到返回空（调用方必须失败关闭）。
# 包名接受 "sing-box-1.13.14-linux-amd64" 或带 ".tar.gz" 后缀两种写法。
# 为什么必须 pin 在这里：SagerNet sing-box 1.13.14 的 release 不提供任何校验和文件
# （没有 .sha256sum，也没有 checksums.txt，2026-12-10 已核对过 release 资产列表），
# 所以“下载官方校验和文件再校验”这条路根本走不通，旧写法会让所有全新安装都失败。
# 哈希仅对 SB_VERSION=1.13.14 有效；SB_VERSION 一改必须同步更新这张表，
# 否则 _sb_install_core / install.sh _step_singbox 会因查不到哈希而拒绝安装。
# 重新计算方法：从 https://github.com/SagerNet/sing-box/releases/download/v<版本>/
# 下载对应 tar.gz，执行 sha256sum <文件>，把输出的哈希填到下面对应包名后。
# 注意：install.sh 顶部有一份同名兜底定义（curl 管道首次安装时 core.sh 还没下载），
# 两处哈希表必须保持同步，改一处时另一处也要改。
if ! declare -f _sb_core_sha256 >/dev/null 2>&1; then
    _sb_core_sha256() {
        local pkg="${1:-}"
        pkg="${pkg%.tar.gz}"
        case "$pkg" in
            sing-box-1.13.14-linux-amd64)
                printf '%s' "f48703461a15476951ac4967cdad339d986f4b8096b4eb3ff0829a500502d697" ;;
            sing-box-1.13.14-linux-amd64-musl)
                printf '%s' "d5b46de6498427bccfeb87dbafcde4dbefdfe35680020d07d286ad915f0bfb34" ;;
            sing-box-1.13.14-linux-arm64)
                printf '%s' "4742df6a4314e8ecc41736849fca6d73b8f9e91b6e8b06ee794ff17ba180579e" ;;
            sing-box-1.13.14-linux-arm64-musl)
                printf '%s' "edec18488af35a93cf8b362063146fdd7b557ef9862710ee77a1f4adb5c70118" ;;
            # 查不到的包名只输出空，不返回非零：调用方在 set -e 下用
            # expected_sha="$(_sb_core_sha256 ...)" 捕获，函数返回非零会直接
            # 把整个面板带走，显式的空值检查才走得到。
            *) ;;
        esac
        return 0
    }
fi

# --- 其余下载的 pinned SHA256（2026-12-11 核对） ---
# 约定与 _sb_core_sha256 相同：已知返回哈希，未知返回空（调用方失败关闭）。
# jq 1.7.1：哈希与官方 sha256sum.txt 逐项比对一致（jq-linux-amd64 与
#   jq-linux64 是同一文件，哈希相同；install.sh 的 ${jq_url}.sha256 并不
#   存在，jq 官方只提供整包的 sha256sum.txt，所以这里直接 pin 常量）。
# cloudflared 2026.12.0：哈希与 release 正文的官方 SHA256 清单逐项比对
#   一致；版本必须固定（CLOUDFLARED_VERSION），不能再用 latest，否则哈希
#   会随新版失效。Cloudflare 发布新版后，需同步更新版本与下面两行。
# warp-plus v1.2.6 / openssl-crossbuild 3.5.0 / acme.sh 3.1.8：上游不提供
#   校验和文件，哈希为从官方 release 包直接下载算出，未经官方清单交叉验证；
#   版本一改必须同步更新。acme.sh 固定在 tag 3.1.8，不再跟 master。
if ! declare -f _jq_sha256 >/dev/null 2>&1; then
    _jq_sha256() {
        case "${1:-}" in
            amd64) printf '%s' "5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5" ;;
            arm64) printf '%s' "4dd2d8a0661df0b22f1bb9a1f9830f06b6f3b8f7d91211a1ef5d7c4f06a8b4a5" ;;
            *) ;;
        esac
        return 0
    }
fi
if ! declare -f _cloudflared_sha256 >/dev/null 2>&1; then
    _cloudflared_sha256() {
        case "${1:-}" in
            amd64) printf '%s' "55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef" ;;
            arm64) printf '%s' "113022beb797eb4bb1fa4a32f451aac7ea013dbfad1a55ee22b59c424bf2d373" ;;
            *) ;;
        esac
        return 0
    }
fi
if ! declare -f _warp_plus_sha256 >/dev/null 2>&1; then
    _warp_plus_sha256() {
        case "${1:-}" in
            amd64) printf '%s' "380d2c8655b33db818adf407c706d52d14c2ab1764e702e91f356a7d7d9c3c98" ;;
            arm64) printf '%s' "c0b430c117eaa33513fa012aca983303ee88a4bda0f935dc62ff016109e492f3" ;;
            *) ;;
        esac
        return 0
    }
fi
if ! declare -f _openssl_deb_sha256 >/dev/null 2>&1; then
    _openssl_deb_sha256() {
        case "${1:-}" in
            amd64) printf '%s' "2e86f83c3b7024950b2c1a492871219265ac25338503a8eb5d3fc9fc3f78c042" ;;
            arm64) printf '%s' "f61d803abb5210e1487dee3efb0cde598eae6d3155c809a21c81c40d0f4fb5f7" ;;
            *) ;;
        esac
        return 0
    }
fi
if ! declare -f _acme_sha256 >/dev/null 2>&1; then
    _acme_sha256() {
        printf '%s' "b605e8d65db2002d4c54d1f065d67c3317b7758cf1fe2ebb61bbefc5635d2c7b"
        return 0
    }
fi
if ! declare -f _dl_verified >/dev/null 2>&1; then
    _dl_verified() {
        local url="$1" target="$2" expected="${3:-}" sums_url="${4:-}"
        local tmp="${target}.dl.$(date +%s).$$"
        if ! _download "$url" "$tmp" 2>/dev/null; then
            rm -f "$tmp"
            return 1
        fi
        [ -s "$tmp" ] || { _error "下载为空: $url"; rm -f "$tmp"; return 1; }
        if [ -n "$sums_url" ]; then
            local sums_tmp="${tmp}.sums"
            if _download "$sums_url" "$sums_tmp" 2>/dev/null && [ -s "$sums_tmp" ]; then
                if _verify_against_checksums_file "$tmp" "$sums_tmp" "$(basename "$target")"; then
                    rm -f "$sums_tmp"
                    mv -f "$tmp" "$target"
                    return 0
                fi
                _error "校验和不匹配，拒绝安装: $url"
                rm -f "$tmp" "$sums_tmp"
                return 1
            fi
            _error "无法下载官方校验和文件，拒绝安装（请手动核对后 pin SHA256）: $sums_url"
            rm -f "$tmp" "$sums_tmp"
            return 1
        fi
        if [ -n "$expected" ]; then
            if _verify_sha256 "$tmp" "$expected"; then
                mv -f "$tmp" "$target"
                return 0
            fi
            _error "校验和不匹配，拒绝安装: $url"
            rm -f "$tmp"
            return 1
        fi
        # TODO(P0-1)：上游无稳定校验和文件时才走这条分支，仅做大小/可执行检查，
        # 必须在调用处留 TODO 并尽快固定版本 pin SHA256，见本文件顶部注释。
        _warn "无官方校验和可用，仅做大小检查（TODO：固定版本后 pin SHA256）: $url"
        mv -f "$tmp" "$target"
        return 0
    }
fi
# --- 压缩包路径穿越防护（P0，高优先级） ---
# tar/unzip 解压前先列出成员，拒绝绝对路径与 ../ 成员。
if ! declare -f _check_tar_members >/dev/null 2>&1; then
    _check_tar_members() {
        local arc="$1"
        tar -tzf "$arc" 2>/dev/null | grep -qE '(^/|(^|\/)\.\.(\/|$))' && return 1
        return 0
    }
fi
if ! declare -f _check_zip_members >/dev/null 2>&1; then
    _check_zip_members() {
        local arc="$1"
        command -v unzip >/dev/null 2>&1 || return 1
        unzip -l "$arc" 2>/dev/null | awk 'NR>3 && NF>=4 {print $4}' | grep -qE '(^/|(^|\/)\.\.(\/|$))' && return 1
        return 0
    }
fi

# --- 包管理器抽象 ---
if ! declare -f _pkg_install >/dev/null 2>&1; then
    _pkg_install() {
        local pkgs="$*"
        [ -z "$pkgs" ] && return 0
        if command -v apk &>/dev/null; then
            apk add --no-cache $pkgs >/dev/null 2>&1
        elif command -v apt-get &>/dev/null; then
            if [ ! -d "/var/lib/apt/lists" ] || [ "$(ls -A /var/lib/apt/lists/ 2>/dev/null | wc -l)" -le 1 ]; then
                apt-get update -qq >/dev/null 2>&1
            fi
            DEBIAN_FRONTEND=noninteractive apt-get install -y $pkgs >/dev/null 2>&1 || {
                apt-get update -qq >/dev/null 2>&1
                DEBIAN_FRONTEND=noninteractive apt-get install -y $pkgs >/dev/null 2>&1
            }
        elif command -v yum &>/dev/null; then yum install -y $pkgs >/dev/null 2>&1
        elif command -v dnf &>/dev/null; then dnf install -y $pkgs >/dev/null 2>&1
        fi
    }
fi

# --- 统一服务管理 ---
if ! declare -f _manage_service >/dev/null 2>&1; then
    _manage_service() {
        local action="$1"
        [ -z "$INIT_SYSTEM" ] && _detect_init_system

        case "$INIT_SYSTEM" in
            systemd)
                if [ "$action" == "status" ]; then
                    systemctl status sing-box --no-pager -l
                    return
                fi
                _info "正在使用 systemd 执行: $action..."
                # unit 文件缺失则先自愈创建（install 阶段可能未写入）
                if [ ! -f "$SERVICE_FILE" ] && command -v _sb_setup_service &>/dev/null; then
                    _sb_setup_service 2>/dev/null || true
                fi
                if systemctl "$action" sing-box 2>/dev/null; then
                    return 0
                fi
                _warn "systemctl ${action} 失败，回退 nohup 直接拉起..."
                _sb_manage_nohup "$action"
                ;;
            openrc)
                if [ "$action" == "status" ]; then
                    rc-service sing-box status
                else
                    _info "正在使用 OpenRC 执行: $action..."
                    rc-service sing-box "$action"
                fi
                ;;
            nohup)
                _sb_manage_nohup "$action"
                ;;
            *)
                _error "不支持的服务管理系统: $INIT_SYSTEM"
                ;;
        esac
    }
fi

# --- IPTables 规则持久化 ---
if ! declare -f _save_iptables_rules >/dev/null 2>&1; then
    _save_iptables_rules() {
        if command -v netfilter-persistent &>/dev/null; then
            netfilter-persistent save >/dev/null 2>&1
        else
            if command -v iptables-save &>/dev/null; then
                mkdir -p /etc/iptables
                iptables-save > /etc/iptables/rules.v4 2>/dev/null
            fi
            if command -v ip6tables-save &>/dev/null; then
                mkdir -p /etc/iptables
                ip6tables-save > /etc/iptables/rules.v6 2>/dev/null
            fi
        fi
        if command -v rc-service &>/dev/null; then
            rc-service iptables save 2>/dev/null || true
            rc-service ip6tables save 2>/dev/null || true
        fi
    }
fi

# --- 随机端口生成 ---
if ! declare -f _random_port >/dev/null 2>&1; then
    _random_port() {
        local range_min=${1:-10000} range_max=${2:-60000}
        echo $(( $(od -An -tu2 -N2 /dev/urandom | tr -d ' ') % (range_max - range_min + 1) + range_min ))
    }
fi

# --- 随机密码/ID 生成 ---
if ! declare -f _random_hex >/dev/null 2>&1; then
    _random_hex() {
        local len=${1:-16}
        openssl rand -hex "$len" 2>/dev/null || \
            cat /dev/urandom | tr -dc 'a-f0-9' | head -c "$len"
    }
fi

# --- 端口监听验证 (用于部署后检查) ---
if ! declare -f _verify_port_listen >/dev/null 2>&1; then
    _verify_port_listen() {
        local port=$1 proto=${2:-tcp}
        if [[ "$proto" == "tcp" ]]; then
            ss -tlnp 2>/dev/null | grep -q ":${port} " && return 0
        else
            ss -ulnp 2>/dev/null | grep -q ":${port} " && return 0
        fi
        return 1
    }
fi

# --- DNS 解析检测 (统一工具，避免混用 nslookup/dig/host 的返回值) ---
# 用法: _dns_resolve <domain>
# 成功(退出码0) 输出解析到的首个 IP；失败(退出码1) 输出为空
if ! declare -f _dns_resolve >/dev/null 2>&1; then
    _dns_resolve() {
        local domain="$1" ip=""
        if command -v dig &>/dev/null; then
            ip=$(dig +short +time=3 +tries=1 "$domain" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$|^[0-9a-fA-F:]+$' | head -1)
        elif command -v nslookup &>/dev/null; then
            ip=$(nslookup "$domain" 2>/dev/null | awk -F': ' '/^Address: / {print $2}' | grep -E '^[0-9a-fA-F:.]+$' | head -1)
        elif command -v host &>/dev/null; then
            ip=$(host "$domain" 2>/dev/null | awk '/has (address|IPv6 address)/ {print $NF; exit}')
        fi
        [ -n "$ip" ] && { echo "$ip"; return 0; }
        return 1
    }
fi

# --- 文件下载 (多重试) ---
if ! declare -f _download >/dev/null 2>&1; then
    _download() {
        local url="$1" target="$2"
        curl -fsSL --connect-timeout 10 --max-time 120 "$url" -o "$target" 2>/dev/null || \
        wget -qO "$target" "$url" 2>/dev/null
    }
fi

# --- Sing-box 版本号 (SSOT - 唯一来源) ---
export SB_VERSION="1.13.14"

# --- GitHub 镜像源 (可被 GH_MIRROR 环境变量覆盖，默认 ghproxy.net) ---
export GH_PROXY="${GH_MIRROR:-https://ghproxy.net/}"

# --- 核心路径定义 ---
export SINGBOX_DIR="${SINGBOX_DIR:-/usr/local/etc/sing-box}"
export SINGBOX_BIN="${SINGBOX_BIN:-/usr/local/bin/sing-box}"
export CONFIG_FILE="${CONFIG_FILE:-${SINGBOX_DIR}/config.json}"
export METADATA_FILE="${METADATA_FILE:-${SINGBOX_DIR}/metadata.json}"
export ARGO_METADATA_FILE="${ARGO_METADATA_FILE:-${SINGBOX_DIR}/argo_metadata.json}"
export CLOUDFLARED_BIN="${CLOUDFLARED_BIN:-/usr/local/bin/cloudflared}"

# --- 服务器域名 (Trojan 真证书 / sni 兜底) ---
# 优先级: 已设环境变量 SERVER_DOMAIN > 持久化文件 (.server_domain, 由 sb cert issue 写入)
# 未签 acme 证书时为空, 各协议回退自签 + insecure=1
if [ -z "${SERVER_DOMAIN:-}" ] && [ -f "${SINGBOX_DIR}/.server_domain" ]; then
    SERVER_DOMAIN="$(cat "${SINGBOX_DIR}/.server_domain" 2>/dev/null | tr -d '[:space:]')"
fi
export SERVER_DOMAIN="${SERVER_DOMAIN:-}"

# --- NAT VPS 入口 IP 覆盖 (持久化) ---
# NAT/LXC 容器、或出站走 WARP 的机器，公网 API 探测到的是「出口 IP」，
# 与服务商面板分配的「入口 IP / 端口映射 IP」不同，用它生成节点会全部连接超时。
# 优先级: 环境变量 SERVER_IP_OVERRIDE > 持久化文件 ${SINGBOX_DIR}/.server_ip > 自动探测
# 菜单入口: sb 主菜单 [11] 入口 IP/出站 → [1] 设置/修改入口 IP
export SERVER_IP_FILE="${SERVER_IP_FILE:-${SINGBOX_DIR}/.server_ip}"
if [ -z "${SERVER_IP_OVERRIDE:-}" ] && [ -f "${SERVER_IP_FILE}" ]; then
    SERVER_IP_OVERRIDE="$(cat "${SERVER_IP_FILE}" 2>/dev/null | tr -d '[:space:]')"
fi
export SERVER_IP_OVERRIDE="${SERVER_IP_OVERRIDE:-}"

# --- 独立运行时的环境检测 ---
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "=== Singbox-Pro Core v${PROJECT_VERSION} ==="
    echo ""
    echo "系统: $(_get_os_info)"
    echo "Init:  ${INIT_SYSTEM:-未检测}"
    echo "IP:    $(_get_public_ip)"
    echo ""
    echo "核心模块加载成功。此模块被 sb.sh 自动 source，无需独立运行。"
fi
