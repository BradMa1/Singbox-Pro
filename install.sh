#!/bin/bash
# ============================================================
# install.sh — Singbox-Pro v2 一键部署脚本
# 仅负责首次部署：安装依赖 → 下载核心 → 下载模块 → 初始配置
# 管理功能请使用: sb 命令
# ============================================================
set -euo pipefail

export SCRIPT_VERSION="2.2.18"
# PROJECT_VERSION(SSOT) 由 lib/core.sh 定义；若已下载 lib 则提前 source 以获取真实版本号，
# 否则用上面的兜底字面量（首次 curl 管道安装、lib 尚未下载的场景）。

# --- 颜色 ---
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'
CYAN='\033[0;36m'; NC='\033[0m'

_info()  { echo -e "${CYAN}[信息]${NC} $1"; }
_ok()    { echo -e "${GREEN}[成功]${NC} $1"; }
_warn()  { echo -e "${YELLOW}[注意]${NC} $1"; }
_err()   { echo -e "${RED}[错误]${NC} $1"; exit 1; }

# --- 提前加载 core.sh（lib 已存在时）以获取 PROJECT_VERSION 等 SSOT 变量 ---
# curl 管道首次安装场景下 lib 尚未下载，此处静默跳过，SCRIPT_VERSION 使用上面的兜底字面量
_INSTALL_DIR_LOCAL="$(cd "$(dirname "$(readlink -f "$0")")" 2>/dev/null && pwd)"
if [ -f "${_INSTALL_DIR_LOCAL}/lib/core.sh" ]; then
    # shellcheck disable=SC1091
    source "${_INSTALL_DIR_LOCAL}/lib/core.sh" 2>/dev/null || true
fi

# --- 路径 ---
SINGBOX_DIR="/usr/local/etc/sing-box"
SINGBOX_BIN="/usr/local/bin/sing-box"
INSTALL_DIR="/usr/local/share/singbox-pro"
LIB_DIR="${INSTALL_DIR}/lib"
SB_SCRIPT="${INSTALL_DIR}/sb.sh"
SHORTCUT="/usr/local/bin/sb"

# --- GitHub 仓库 ---
REPO_RAW="https://raw.githubusercontent.com/BradMa1/Singbox-Pro/main"
# git 克隆源 (github → VPS, 支持 git pull 更新)；镜像源走 ghproxy 兜底
REPO_GIT="https://github.com/BradMa1/Singbox-Pro.git"
REPO_GIT_MIRROR="${GH_MIRROR:-https://ghproxy.net/}https://github.com/BradMa1/Singbox-Pro.git"

# --- 检测 ---
_check_root() {
    [ "$EUID" -eq 0 ] || _err "请使用 root 权限运行: sudo bash install.sh"
}

_detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS="${ID:-unknown}"
    else
        OS="unknown"
    fi
}

# _get_arch 已由 core.sh（SSOT）统一定义；此处仅当 core 尚未加载时（如 curl 管道首次安装、
# lib 尚未下载的场景）作为兜底定义，避免重复定义。
if ! declare -f _get_arch >/dev/null 2>&1; then
_get_arch() {
    local a=$(uname -m)
    case $a in x86_64|amd64) echo "amd64" ;; aarch64|arm64) echo "arm64" ;; *) echo "amd64" ;; esac
}
fi

# _is_musl 已由 core.sh（SSOT）统一定义；此处兜底定义供 curl 管道首次安装（core 未下载）使用。
if ! declare -f _is_musl >/dev/null 2>&1; then
_is_musl() {
    if compgen -G '/lib/ld-musl-*.so.1' >/dev/null 2>&1 || \
       compgen -G '/usr/lib/ld-musl-*.so.1' >/dev/null 2>&1; then
        return 0
    fi
    if command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | head -1 | grep -qi 'musl'; then
        return 0
    fi
    [ -f /etc/alpine-release ] && return 0
    return 1
}
fi

# _sb_core_sha256 已由 core.sh（SSOT）统一定义；此处仅当 core 尚未加载时
# （如 curl 管道首次安装、lib 尚未下载的场景）作为兜底定义，避免重复定义。
# 注意：这份哈希表与 lib/core.sh 的同名函数是同一张表，SB_VERSION 升级时
# 两处必须同步更新；_step_singbox 会在 core 下载后优先用 core.sh 的版本
# （本函数已被定义时，core.sh 的守卫会跳过，不会重复定义）。
# 哈希仅对 SB_VERSION=1.13.14 有效；重新计算方法见 lib/core.sh 同名函数注释。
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
        # 查不到的包名只输出空，不返回非零：调用方在 set -e 下用命令替换捕获，
        # 函数返回非零会直接把整个安装脚本带走，显式的空值检查才走得到。
        *) ;;
    esac
    return 0
}
fi

# --- 下载 ---
_dl() {
    curl -fsSL --connect-timeout 10 --max-time 120 "$1" -o "$2" 2>/dev/null || \
    wget -qO "$2" "$1" 2>/dev/null
}

_dl_with_fallback() {
    local url="$1" target="$2" desc="$3"
    if _dl "$url" "$target"; then
        return 0
    fi
    _warn "${desc} 主源下载失败，尝试镜像..."
    local mirror="${GH_MIRROR:-https://ghproxy.net/}${url}"
    if _dl "$mirror" "$target"; then
        return 0
    fi
    return 1
}

# P0-1 校验兜底：core.sh 已加载时用它的 _verify_sha256/_dl_verified/_check_tar_members；
# curl 管道首次安装（core 未下载）时用下面这份简化版，语义一致：有期望哈希或
# 校验和文件时必须校验通过才落盘，两者都没有时只做大小检查并明确告警（TODO pin SHA256）。
if ! declare -f _verify_sha256 >/dev/null 2>&1; then
_verify_sha256() {
    local file="$1" expected="$2"
    [ -f "$file" ] && [ -n "$expected" ] || return 1
    command -v sha256sum >/dev/null 2>&1 || return 1
    [ "$(sha256sum "$file" 2>/dev/null | awk '{print $1}')" = "$expected" ]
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
if ! declare -f _dl_verified >/dev/null 2>&1; then
_dl_verified() {
    local url="$1" target="$2" expected="${3:-}" sums_url="${4:-}"
    local tmp="${target}.dl.$(date +%s).$$"
    _dl "$url" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
    # 注意：install.sh 的 _err() 会直接 exit 1，这里必须用 _warn + return 1，
    # 否则一次校验失败会把整个安装脚本带走，调用方的镜像回退永远走不到。
    [ -s "$tmp" ] || { _warn "下载为空: $url"; rm -f "$tmp"; return 1; }
    if [ -n "$sums_url" ]; then
        local sums_tmp="${tmp}.sums"
        if _dl "$sums_url" "$sums_tmp" 2>/dev/null && [ -s "$sums_tmp" ]; then
            if _verify_against_checksums_file "$tmp" "$sums_tmp" "$(basename "$target")"; then
                rm -f "$sums_tmp"; mv -f "$tmp" "$target"; return 0
            fi
            _warn "校验和不匹配，拒绝安装: $url"; rm -f "$tmp" "$sums_tmp"; return 1
        fi
        _warn "无法下载官方校验和文件，拒绝安装: $sums_url"; rm -f "$tmp" "$sums_tmp"; return 1
    fi
    if [ -n "$expected" ]; then
        if _verify_sha256 "$tmp" "$expected"; then mv -f "$tmp" "$target"; return 0; fi
        _warn "校验和不匹配，拒绝安装: $url"; rm -f "$tmp"; return 1
    fi
    # TODO(P0-1)：上游无稳定校验和文件时才走这条分支，仅做大小检查，尽快固定版本 pin SHA256。
    _warn "无官方校验和可用，仅做大小检查（TODO：固定版本后 pin SHA256）: $url"
    mv -f "$tmp" "$target"; return 0
}
fi
if ! declare -f _check_tar_members >/dev/null 2>&1; then
_check_tar_members() {
    tar -tzf "$1" 2>/dev/null | grep -qE '(^/|(^|\/)\.\.(\/|$))' && return 1
    return 0
}
fi

# ============================================================
# 第一步: 安装系统依赖
# ============================================================

# jq 静态二进制兜底：很多精简/容器环境 apt 源失效（连不上 Ubuntu 官方源），
# 但 GitHub 通常可达。包管理器装不上 jq 时，直接从 GitHub 下载静态二进制。
_ensure_jq() {
    command -v jq &>/dev/null && return 0
    _warn "jq 未通过包管理器安装，尝试从 GitHub 下载静态二进制..."
    local arch
    arch=$(_get_arch)
    local jq_url="https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-${arch}"
    # P0-1：pinned SHA256 校验。哈希与 jq 1.7.1 官方 sha256sum.txt 逐项比对
    # 一致（jq-linux-amd64 与 jq-linux64 是同一文件）。注意官方不提供
    # ${jq_url}.sha256 这种单文件校验和，只有整包的 sha256sum.txt，
    # 所以直接 pin 常量，不再尝试下载单文件校验和。
    # 查不到哈希时拒绝安装，不退回大小检查。
    local jq_sha=""
    case "$arch" in
        amd64) jq_sha="5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5" ;;
        arm64) jq_sha="4dd2d8a0661df0b22f1bb9a1f9830f06b6f3b8f7d91211a1ef5d7c4f06a8b4a5" ;;
        *) _error "jq 1.7.1 没有 linux-${arch} 的 pinned SHA256，拒绝安装"; return 1 ;;
    esac
    if _dl_verified "$jq_url" "/usr/local/bin/jq" "$jq_sha" 2>/dev/null; then
        chmod +x /usr/local/bin/jq
        # 确保 /usr/local/bin 在 PATH（root 通常已在）
        export PATH="/usr/local/bin:${PATH}"
        if command -v jq &>/dev/null; then
            _ok "jq 静态二进制已就绪: $(jq --version 2>/dev/null || echo unknown)"
            return 0
        fi
    fi
    return 1
}

# openssl 静态二进制兜底：TLS 协议 (AnyTLS/TUIC/Hy2) 生成证书需要 openssl。
# 容器 apt 源失效时装不上，但 GitHub 可达，从 userdocs/openssl-crossbuild 的 .deb 提取独立二进制。
_ensure_openssl() {
    command -v openssl &>/dev/null && return 0
    _warn "openssl 未通过包管理器安装，尝试从 GitHub 下载静态二进制 (.deb 提取)..."
    local arch
    arch=$(_get_arch)
    local deb_arch="$arch"
    [ "$arch" = "aarch64" ] && deb_arch="arm64"
    local ver="3.5.0"
    local ossl_url="https://github.com/userdocs/openssl-crossbuild/releases/download/${ver}/ubuntu-noble-openssl-${deb_arch}.deb"
    local tmp
    tmp=$(mktemp -d)
    # P0-1：pinned SHA256 校验（见 lib/core.sh _openssl_deb_sha256）。
    # 上游不提供校验和文件，哈希为从官方 3.5.0 .deb 直接算出。
    # 查不到哈希时拒绝安装，不退回大小检查。
    local ossl_sha=""
    case "$deb_arch" in
        amd64) ossl_sha="2e86f83c3b7024950b2c1a492871219265ac25338503a8eb5d3fc9fc3f78c042" ;;
        arm64) ossl_sha="f61d803abb5210e1487dee3efb0cde598eae6d3155c809a21c81c40d0f4fb5f7" ;;
        *) _warn "openssl-crossbuild 3.5.0 没有 ${deb_arch} 的 pinned SHA256，拒绝安装"; rm -rf "$tmp"; return 1 ;;
    esac
    if ! _dl_verified "$ossl_url" "${tmp}/openssl.deb" "$ossl_sha" 2>/dev/null && \
       ! _dl_verified "${GH_MIRROR:-https://ghproxy.net/}${ossl_url}" "${tmp}/openssl.deb" "$ossl_sha" 2>/dev/null; then
        rm -rf "$tmp"
        return 1
    fi
    # 解包 .deb：优先 dpkg -x（Ubuntu/Debian 基础系统自带），否则回退 ar+tar
    if command -v dpkg &>/dev/null; then
        dpkg -x "${tmp}/openssl.deb" "$tmp" 2>/dev/null
    else
        ( cd "$tmp" && ar -x openssl.deb 2>/dev/null && tar -xzf data.tar.gz 2>/dev/null ) || {
            _warn "openssl .deb 解包失败"
            rm -rf "$tmp"
            return 1
        }
    fi
    if [ ! -f "${tmp}/opt/local/bin/openssl" ]; then
        _warn "openssl 二进制未找到"
        rm -rf "$tmp"
        return 1
    fi
    # 复制真实二进制与共享库到 /usr/local（不污染系统 /usr/lib）
    cp -f "${tmp}/opt/local/bin/openssl" /usr/local/bin/openssl.real
    mkdir -p /usr/local/lib
    cp -f "${tmp}/opt/local/lib/libssl.so.3" /usr/local/lib/ 2>/dev/null || true
    cp -f "${tmp}/opt/local/lib/libcrypto.so.3" /usr/local/lib/ 2>/dev/null || true
    chmod +x /usr/local/bin/openssl.real
    # 包装脚本：确保运行时能找到独立库（即便 ldconfig 不可用也稳）
    cat > /usr/local/bin/openssl << WRAP
#!/bin/bash
exec env LD_LIBRARY_PATH=/usr/local/lib:/opt/local/lib:\${LD_LIBRARY_PATH} /usr/local/bin/openssl.real "\$@"
WRAP
    chmod +x /usr/local/bin/openssl
    command -v ldconfig &>/dev/null && ldconfig 2>/dev/null || true
    rm -rf "$tmp"
    if command -v openssl &>/dev/null && openssl version &>/dev/null 2>&1; then
        _ok "openssl 静态二进制已就绪: $(openssl version 2>/dev/null || echo unknown)"
        return 0
    fi
    return 1
}

# apt 源自愈：apt-get update 失败时，若 sources 指向已知失效的第三方镜像，
# 自动替换为官方源 (deb.debian.org / security.debian.org) 后重试一次。
# 只处理「镜像源失效」这一种确定性问题，不碰其它 apt 故障；替换前先备份，可回滚。
_apt_self_heal() {
    # 仅 Debian/Ubuntu 系有意义；且需有 apt-get 与 root 权限
    command -v apt-get >/dev/null 2>&1 || return 1
    [ "$(id -u)" = "0" ] || return 1

    # 已知失效/不可靠的第三方镜像域名（含子域），命中即换官方源
    local bad_domains="cloudflaremirrors.com|mirrors.cloud.tencent.com|azure.archive.ubuntu.com"
    # 高优先级修复：旧写法 codename 兜底是 bookworm（Debian），Ubuntu 上缺 codename
    # 时会把 Debian 源写进 Ubuntu，apt 直接坏掉；且第二条 sed 会把 -security 后缀去掉。
    # 现在按发行版分开：Debian → deb.debian.org，Ubuntu → archive.ubuntu.com，
    # codename 必须与当前发行版匹配，否则拒绝自愈（只告警，不写错源）。
    local os_id="${ID:-unknown}" codename="${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"
    local main_mirror="" sec_mirror="" sec_suite=""
    case "$os_id" in
        debian)
            [ -n "$codename" ] || codename="bookworm"
            main_mirror="http://deb.debian.org/debian"
            sec_mirror="http://security.debian.org/debian-security"
            sec_suite="${codename}-security"
            ;;
        ubuntu)
            [ -n "$codename" ] || { _warn "无法确定 Ubuntu codename，跳过 apt 源自愈（不写错源）"; return 1; }
            main_mirror="http://archive.ubuntu.com/ubuntu"
            sec_mirror="http://security.ubuntu.com/ubuntu"
            sec_suite="${codename}-security"
            ;;
        *)
            _warn "未知发行版 ${os_id}，跳过 apt 源自愈"
            return 1
            ;;
    esac

    local f changed=0
    for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
        [ -f "$f" ] || continue
        # 未命中坏镜像则跳过
        grep -qE "https?://[^ ]*(${bad_domains})" "$f" 2>/dev/null || continue

        _warn "检测到失效第三方镜像源 ($(grep -oE "${bad_domains}" "$f" | sort -u | tr '\n' ' '))，尝试替换为官方源..."
        cp -a "$f" "${f}.bak.$(date +%s)" 2>/dev/null || true

        # 逐行替换：把指向坏镜像的 deb/deb-src 行替换为本发行版官方源。
        # 注意：不再删 -security/-updates 后缀，那是合法的套件名一部分。
        sed -i -E "s#https?://[^ ]*(${bad_domains})[^ ]*#${main_mirror}#g" "$f" 2>/dev/null

        # 确保官方源与 security 源存在（幂等，不重复添加）
        if ! grep -qF "$main_mirror" "$f"; then
            if [ "$os_id" = "debian" ]; then
                echo "deb ${main_mirror} ${codename} main contrib non-free non-free-firmware" >> "$f"
            else
                echo "deb ${main_mirror} ${codename} main restricted universe multiverse" >> "$f"
            fi
        fi
        if ! grep -qF "$sec_mirror" "$f"; then
            if [ "$os_id" = "debian" ]; then
                echo "deb ${sec_mirror} ${sec_suite} main contrib non-free non-free-firmware" >> "$f"
            else
                echo "deb ${sec_mirror} ${sec_suite} main restricted universe multiverse" >> "$f"
            fi
        fi
        changed=1
    done

    [ "$changed" = "1" ] || return 1
    _info "已替换为官方源，重新执行 apt-get update..."
    apt-get update -qq 2>&1 | tail -8
}

_step_deps() {
    _info "正在安装系统依赖..."

    _detect_os
    _info "检测到系统: ${OS}"

    case "$OS" in
        ubuntu|debian)
            export DEBIAN_FRONTEND=noninteractive
            # 修复常见的已 EOL Debian 源问题（bullseye 等）
            # 1. 注释掉主源文件中的 backports 行
            if [ -f /etc/apt/sources.list ]; then
                sed -i '/backports/s/^deb/# deb/' /etc/apt/sources.list 2>/dev/null || true
            fi
            # 2. 删除 backports 源列表文件（常见问题：/etc/apt/sources.list.d/backports.list）
            for f in /etc/apt/sources.list.d/*; do
                [ -f "$f" ] && grep -q "backports" "$f" 2>/dev/null && rm -f "$f"
            done
            _info "更新 apt 软件源 (apt-get update)..."
            # 容器常无有效软件源/离线：更新失败不致命，仅警告并继续
            if ! apt-get update -qq 2>&1 | tail -8; then
                # 先尝试自愈：失效第三方镜像 → 官方源，再重试一次
                if ! _apt_self_heal; then
                    _warn "apt-get update 失败（容器可能无有效软件源或离线），将尝试直接安装已有索引的包"
                fi
            fi
            _info "安装依赖: curl wget git openssl jq tar gzip net-tools iproute2 dnsutils"
            # 安装失败不再静默中止（此前因 set -e + 输出被吞导致卡死无提示）
            if ! apt-get install -y curl wget git openssl jq tar gzip net-tools iproute2 dnsutils 2>&1 | tail -20; then
                _warn "部分依赖安装失败，详见上方 apt 报错；将继续进行依赖检查"
            fi
            ;;
        alpine)
            _info "更新 apk 软件源 (apk update)..."
            apk update 2>&1 | tail -8 || _warn "apk update 失败"
            _info "安装依赖: curl wget git openssl jq tar gzip net-tools iproute2 bash bind-tools"
            if ! apk add --no-cache curl wget git openssl jq tar gzip net-tools iproute2 bash bind-tools 2>&1 | tail -20; then
                _warn "部分依赖安装失败，将继续进行依赖检查"
            fi
            ;;
        centos|rhel|fedora|rocky|almalinux)
            if command -v dnf &>/dev/null; then
                _info "安装依赖 (dnf): curl wget git openssl jq tar gzip net-tools iproute bind-utils"
                dnf install -y curl wget git openssl jq tar gzip net-tools iproute bind-utils 2>&1 | tail -20 || _warn "dnf 安装失败"
            else
                _info "安装依赖 (yum): curl wget git openssl jq tar gzip net-tools iproute bind-utils"
                yum install -y curl wget git openssl jq tar gzip net-tools iproute bind-utils 2>&1 | tail -20 || _warn "yum 安装失败"
            fi
            ;;
        *)
            _warn "未识别的系统 (${OS})，跳过自动安装，将进行依赖检查..."
            ;;
    esac

    # 验证关键依赖
    # 1) curl / wget 至少其一（下载用）
    if ! command -v curl &>/dev/null && ! command -v wget &>/dev/null; then
        _err "核心依赖 curl 与 wget 均未安装，且自动安装失败。请手动安装其中之一后重试。"
    fi
    # 2) jq：先静态二进制兜底（绕开元源失效问题），仍失败才明确报错
    if ! command -v jq &>/dev/null; then
        _ensure_jq || _err "jq 未能安装（包管理器与静态下载均失败）。请手动安装 jq 后重试。"
    fi
    # 3) openssl：TLS 协议 (AnyTLS/TUIC/Hy2) 生成证书需要；
    #    包管理器装不上则从 GitHub 下载静态二进制兜底，仍失败才警告（不影响非 TLS 协议）
    if ! command -v openssl &>/dev/null; then
        _ensure_openssl || _warn "openssl 未能安装（TLS 协议生成证书时会失败；可稍后用 'apt-get install openssl' 或手动补装）"
    fi
    # 4) git：用于 git clone 部署 (github → VPS, 支持 git pull 更新)。
    #    缺失时不致命——install.sh 会回退 curl 逐文件下载 (更新改用 sb upgrade)。
    if ! command -v git &>/dev/null; then
        _warn "git 未安装，将回退 curl 下载部署 (无法使用 git pull 更新；更新请用 'sb upgrade')"
    fi

    _ok "系统依赖就绪"
}

# ============================================================
# 第二步: 下载 sing-box 核心
# ============================================================
_step_singbox() {
    # SB_VERSION 定义为 lib/core.sh（SSOT），模块已在前一步下载。
    # _sb_core_sha256 也在 core.sh 里；若它还没加载（curl 管道首次安装），
    # 在这里补 source 一次，否则下面查不到 pinned 哈希会失败关闭。
    # 注意：core.sh 顶部的兜底 _sb_core_sha256 已在本文件定义时，
    # core.sh 的守卫会跳过，不会重复定义，两份哈希表内容必须一致。
    if ! declare -f _sb_core_sha256 >/dev/null 2>&1 && [ -f "${LIB_DIR}/core.sh" ]; then
        source "${LIB_DIR}/core.sh" 2>/dev/null || true
    fi
    if [ -z "${SB_VERSION:-}" ] && [ -f "${LIB_DIR}/core.sh" ]; then
        source "${LIB_DIR}/core.sh" 2>/dev/null || true
    fi
    local version="${SB_VERSION:-1.13.14}"

    if [ -f "$SINGBOX_BIN" ]; then
        local current=$("$SINGBOX_BIN" version 2>/dev/null | head -1 | awk '{print $3}' || echo "?")
        _info "sing-box 已安装: v${current}"
        read -p "重新安装/更新? [y/N]: " reinstall
        [ "$reinstall" != "y" ] && [ "$reinstall" != "Y" ] && return 0
    fi

    local arch=$(_get_arch)
    local pkg="sing-box-${version}-linux-${arch}"
    # musl libc（Alpine 等）需下载 musl 专用包，否则 glibc 二进制在 musl 系统上直接段错误
    # 注意：不能用 $OS 变量（依赖 _step_deps 的副作用，且 alpine 的 ID 也可能被覆盖），
    # 改为直接探测动态加载器，可靠且不依赖 /etc/os-release。
    if _is_musl; then
        pkg="${pkg}-musl"
        _info "检测到 musl libc，使用 musl 专用核心包"
    fi
    local url="https://github.com/SagerNet/sing-box/releases/download/v${version}/${pkg}.tar.gz"

    _info "正在下载 sing-box v${version} (${arch})..."
    local tmp=$(mktemp -d)

    # P0-1（2026-12-10 修）：与 lib/singbox.sh:_sb_install_core 同一套校验——
    # SagerNet 1.13.14 不提供任何校验和文件，旧写法“拿不到校验和文件就拒绝”
    # 会让所有全新安装都失败。改为用 pinned SHA256（lib/core.sh
    # _sb_core_sha256，curl 管道首次安装时见本文件顶部的同名兜底定义）校验；
    # 查不到该包名的哈希就失败关闭，绝不静默装没验过的二进制。
    local expected_sha=""
    if declare -f _sb_core_sha256 >/dev/null 2>&1; then
        expected_sha="$(_sb_core_sha256 "$pkg" 2>/dev/null || true)"
    fi
    if [ -z "$expected_sha" ]; then
        rm -rf "$tmp"
        _err "没有 sing-box ${pkg}.tar.gz 的 pinned SHA256（SB_VERSION=${version} 未在 _sb_core_sha256 登记），拒绝安装"
    fi
    if ! _dl_verified "$url" "${tmp}/${pkg}.tar.gz" "$expected_sha" 2>/dev/null && \
       ! _dl_verified "${GH_MIRROR:-https://ghproxy.net/}${url}" "${tmp}/${pkg}.tar.gz" "$expected_sha" 2>/dev/null; then
        rm -rf "$tmp"
        _err "sing-box 下载或校验失败，请检查网络连接（校验失败时绝不安装）"
    fi

    _check_tar_members "${tmp}/${pkg}.tar.gz" || { rm -rf "$tmp"; _err "sing-box 压缩包成员路径异常，拒绝解压"; }
    tar -xzf "${tmp}/${pkg}.tar.gz" -C "$tmp"
    cp -f "${tmp}/${pkg}/sing-box" "$SINGBOX_BIN" 2>/dev/null || \
        cp -f "${tmp}/sing-box" "$SINGBOX_BIN" 2>/dev/null || {
        rm -rf "$tmp"
        _err "找不到 sing-box 可执行文件"
    }

    chmod +x "$SINGBOX_BIN"
    rm -rf "$tmp"
    _ok "sing-box v${version} 安装完成"
}

# 通过 git clone 部署项目 (github → VPS)，使 VPS 成为正式 git 仓库，支持 git pull 更新
# 主源失败时自动回退 ghproxy 镜像；返回 0 表示成功（供 _step_scripts 判断是否回退）
_clone_repo() {
    local log="/tmp/sb_gitclone.log"
    # 1) 已存在且是 git 仓库 → 直接拉取更新
    if [ -d "${INSTALL_DIR}/.git" ]; then
        _info "检测到现有 git 仓库，执行 git pull 更新..."
        if git -C "${INSTALL_DIR}" pull --ff-only >>"$log" 2>&1; then
            return 0
        fi
        _warn "git pull 失败: $(tail -2 "$log" | tr '\n' ' ')"
    fi
    # 2) 已存在但非 git 仓库（如旧版 curl 部署）→ 备份后重新克隆
    if [ -d "${INSTALL_DIR}" ]; then
        local bak="${INSTALL_DIR}.bak.$(date +%s)"
        _warn "现有目录非 git 仓库，备份为 ${bak} 后重新克隆"
        mv "${INSTALL_DIR}" "${bak}" || return 1
    fi
    # 3) 全新克隆（github 主源）
    _info "正在通过 git clone 从 GitHub 部署项目..."
    if git clone "${REPO_GIT}" "${INSTALL_DIR}" >>"$log" 2>&1; then
        return 0
    fi
    _warn "git clone 主源失败: $(tail -2 "$log" | tr '\n' ' ')"
    # 4) ghproxy 镜像兜底
    _info "尝试 ghproxy 镜像源..."
    if git clone "${REPO_GIT_MIRROR}" "${INSTALL_DIR}" >>"$log" 2>&1; then
        return 0
    fi
    _warn "git clone 镜像也失败: $(tail -2 "$log" | tr '\n' ' ')"
    return 1
}

# ============================================================
# 第三步: 部署管理脚本和模块
# ============================================================
_step_scripts() {
    _info "正在部署管理脚本和模块..."

    mkdir -p "$(dirname "$INSTALL_DIR")"

    # 优先 git clone (github → VPS)：部署后 VPS 即正式 git 仓库，可 git pull 更新
    if command -v git >/dev/null 2>&1 && _clone_repo; then
        _ok "项目已通过 git 部署: ${INSTALL_DIR}"
        _info "后续更新: cd ${INSTALL_DIR} && git pull"
        if [ -f "$SB_SCRIPT" ]; then
            chmod +x "$SB_SCRIPT"
            ln -sf "$SB_SCRIPT" "$SHORTCUT"
            chmod +x "$SHORTCUT" 2>/dev/null || true
            _ok "快捷命令 sb 已就绪"
        else
            _err "git 部署完成但未找到 sb.sh，部署异常"
        fi
        return 0
    fi

    # 回退：git 不可用或 clone 失败 → curl 逐文件下载
    # (此模式下 VPS 非 git 仓库，更新请用 'sb upgrade' 而非 git pull)
    _warn "回退为 curl 逐文件下载 (更新需用 'sb upgrade'，无法 git pull)"
    mkdir -p "$LIB_DIR"

    # 下载入口脚本
    if _dl_with_fallback "${REPO_RAW}/sb.sh" "$SB_SCRIPT" "sb.sh"; then
        chmod +x "$SB_SCRIPT"
        _ok "sb.sh"
    else
        _err "sb.sh 下载失败"
    fi

    # 下载模块: 清单从刚下载的 sb.sh 里的 _SB_LIB_MODULES 解析 (单一数据源),
    # 新增模块只需改 sb.sh 一处, 不再手工维护第二份白名单
    # (曾因白名单漏加 cert.sh 导致安装/升级后启动即缺模块)
    local modules=()
    if [ -f "$SB_SCRIPT" ]; then
        while IFS= read -r _mod; do
            if [ -n "$_mod" ]; then
                modules+=("$_mod")
            fi
        done < <(sed -n '/^_SB_LIB_MODULES=(/,/^)/p' "$SB_SCRIPT" 2>/dev/null \
                 | grep -oE '"[A-Za-z0-9_.-]+\.sh"' | tr -d '"' || true)
    fi
    # 解析不到(如 sb.sh 下载失败)时回退内置清单, 保证裸安装仍能继续
    if [ "${#modules[@]}" -eq 0 ]; then
        _warn "未能从 sb.sh 解析模块清单, 使用内置清单"
        modules=("core.sh" "singbox.sh" "protocols.sh" "cert.sh" "argo.sh" "warp.sh" "relay.sh" "ui.sh")
    fi
    for mod in "${modules[@]}"; do
        if _dl_with_fallback "${REPO_RAW}/lib/${mod}" "${LIB_DIR}/${mod}" "lib/${mod}"; then
            echo -e "  ${GREEN}√${NC} lib/${mod}"
        else
            _err "lib/${mod} 下载失败"
        fi
    done

    # 创建快捷命令
    ln -sf "$SB_SCRIPT" "$SHORTCUT"
    chmod +x "$SHORTCUT" 2>/dev/null || true
    _ok "快捷命令 sb 已就绪"
}

# ============================================================
# 第四步: 生成初始配置
# ============================================================
_step_config() {
    _info "正在生成初始配置..."

    mkdir -p "$SINGBOX_DIR"

    # 优先使用 lib 模块生成完整配置（含 dns / route / ntp），
    # 否则回退到内嵌极简配置（保证裸安装也能启动）
    if [ -f "${LIB_DIR}/core.sh" ] && [ -f "${LIB_DIR}/singbox.sh" ]; then
        # shellcheck disable=SC1091
        source "${LIB_DIR}/core.sh" 2>/dev/null || true
        # shellcheck disable=SC1091
        source "${LIB_DIR}/singbox.sh" 2>/dev/null || true
        _sb_generate_config
        _sb_init_metadata
        _ok "配置文件已生成（含 DNS / 路由 / NTP 完整配置）"
    else
        _warn "未找到 lib 模块，使用内嵌极简配置"
        # 如果配置已存在，备份
        if [ -s "${SINGBOX_DIR}/config.json" ]; then
            cp "${SINGBOX_DIR}/config.json" "${SINGBOX_DIR}/config.json.backup.$(date +%Y%m%d_%H%M%S)"
            _info "已备份现有配置"
        fi
        cat > "${SINGBOX_DIR}/config.json" << 'CONFEOF'
{
    "log": {
        "level": "warn",
        "output": "/var/log/sing-box.log",
        "timestamp": true
    },
    "inbounds": [],
    "outbounds": [
        {"tag": "direct", "type": "direct"},
        {
            "tag": "proxy",
            "type": "selector",
            "outbounds": ["direct"]
        }
    ]
}
CONFEOF
        cat > "${SINGBOX_DIR}/metadata.json" << 'CONFEOF'
{"version": "2.0.9", "created_at": "", "server_ip": "", "protocols": {}, "argo": {}}
CONFEOF
        _ok "配置文件已生成（极简模式）"
    fi
}

# ============================================================
# 第五步: 设置 systemd 服务
# ============================================================
_step_service() {
    _info "正在设置系统服务..."

    # 检测 init 系统（systemd 需真正运行；否则 openrc；再否则 nohup 直接拉起）
    [ -z "${INIT_SYSTEM:-}" ] && _detect_init_system 2>/dev/null || true

    if [ "$INIT_SYSTEM" == "systemd" ]; then
        cat > /etc/systemd/system/sing-box.service << EOF
[Unit]
Description=sing-box service
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
ExecStart=${SINGBOX_BIN} run -c ${SINGBOX_DIR}/config.json
Restart=on-failure
RestartSec=10s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload 2>/dev/null || true
        systemctl enable sing-box >/dev/null 2>&1

        # 启动前自动修复 legacy DNS（sing-box 1.12+ 要求 type+server 新格式），
        # 避免保留旧 config 的机器在 install 直接 restart 时触发 FATAL
        _sb_fix_legacy_dns "$CONFIG_FILE"
        # 把远程规则集(geosite/geoip)下载到本地，避免启动时依赖 GitHub 下载失败导致
        # sing-box FATAL 退出 + systemd 无限重启（详见 singbox.sh:_sb_localize_rule_sets）
        _sb_localize_rule_sets "$CONFIG_FILE"

        # 启动并验证；systemd 不可用时（容器未运行 systemd）回退 nohup
        _info "正在启动 sing-box..."
        install_started=0
        if systemctl restart sing-box 2>/dev/null; then
            # 优先用「端口真的在监听」判定；只看 is-active 会在崩溃循环间隙误判成功
            if declare -f _sb_wait_healthy >/dev/null 2>&1; then
                _sb_wait_healthy 15 && install_started=1
            elif systemctl is-active --quiet sing-box 2>/dev/null; then
                install_started=1
            fi
        fi
        if [ "$install_started" -eq 1 ]; then
            _ok "sing-box 服务已启动"
        else
            _warn "systemd 启动失败或端口未监听（容器可能未运行 systemd），回退 nohup 直接拉起..."
            _sb_manage_nohup "restart"
            sleep 2
            if [ -f /run/sing-box.pid ] && kill -0 "$(cat /run/sing-box.pid 2>/dev/null)" 2>/dev/null; then
                _ok "sing-box 已通过 nohup 启动（容器重启后不会自启，需手动运行: sb restart）"
            else
                _warn "sing-box 启动可能存在问题，请检查: cat /var/log/sing-box.log"
            fi
        fi

    elif [ "$INIT_SYSTEM" == "openrc" ]; then
        cat > /etc/init.d/sing-box << 'SVCALPINE'
#!/sbin/openrc-run
name="sing-box"
command="/usr/local/bin/sing-box"
command_args="run -c /usr/local/etc/sing-box/config.json"
command_background="true"
pidfile="/run/sing-box.pid"
SVCALPINE
        chmod +x /etc/init.d/sing-box
        rc-update add sing-box default >/dev/null 2>&1
        rc-service sing-box restart 2>/dev/null || true
        # 原来无条件报「已设置」，即使服务没起来也一样。这里确认一下真实状态
        if rc-service sing-box status 2>/dev/null | grep -q 'started'; then
            _ok "sing-box OpenRC 服务已启动"
        else
            _warn "sing-box OpenRC 服务未启动，请检查: cat /var/log/sing-box.log"
        fi

    else
        # 无 systemd / openrc（常见面板/虚拟化容器）：用 nohup 直接拉起
        _info "未检测到 systemd/openrc，使用 nohup 直接拉起 sing-box..."
        _sb_manage_nohup "restart"
        sleep 2
        if [ -f /run/sing-box.pid ] && kill -0 "$(cat /run/sing-box.pid 2>/dev/null)" 2>/dev/null; then
            _ok "sing-box 已通过 nohup 启动（容器重启后不会自启，需手动运行: sb restart）"
        else
            _warn "sing-box 启动可能存在问题，请检查: cat /var/log/sing-box.log"
        fi
    fi

    # 设置日志轮转（如果系统支持 logrotate）
    if command -v logrotate &>/dev/null && [ ! -f /etc/logrotate.d/sing-box ]; then
        cat > /etc/logrotate.d/sing-box << 'LOGROTEOF'
/var/log/sing-box.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
}
LOGROTEOF
        _ok "日志轮转已配置 (保留 7 天，自动压缩)"
    fi
}

# ============================================================
# 第六步: 防火墙提示
# ============================================================
_step_firewall_hint() {
    echo ""
    _info "=========================================="
    _info "  部署完成!"
    _info "=========================================="
    echo ""

    # 获取公网 IP（curl / wget 二选一）
    local ip=$(timeout 5 curl -s4 icanhazip.com 2>/dev/null || \
               timeout 5 curl -s4 ipinfo.io/ip 2>/dev/null || \
               timeout 5 wget -qO- icanhazip.com 2>/dev/null || \
               timeout 5 wget -qO- ipinfo.io/ip 2>/dev/null || \
               echo "未知")

    echo -e "  ${CYAN}服务器 IP:${NC} ${ip}"
    echo -e "  ${CYAN}管理命令:${NC} sb"
    echo ""

    echo -e "  ${YELLOW}【重要】下一步操作:${NC}"
    echo -e "    1. 运行 ${GREEN}sb${NC} 进入管理面板添加节点"
    echo -e "    2. 添加节点后，检查端口是否监听: ${GREEN}ss -tlnp${NC}"
    echo -e "    3. ${YELLOW}检查 VPS 面板防火墙是否放行对应端口${NC}"
    echo -e "    4. 对于 TLS 协议 (AnyTLS/TUIC/Hy2), 可先生成证书"
    echo ""

    echo -e "  ${YELLOW}【快速命令】${NC}"
    echo -e "    sb          管理面板"
    echo -e "    sb status   查看状态"
    echo -e "    sb restart  重启服务"
    echo -e "    sb log      实时日志"
    echo ""

    echo -e "  ${YELLOW}【文件位置】${NC}"
    echo -e "    脚本: ${INSTALL_DIR}/"
    echo -e "    配置: ${SINGBOX_DIR}/config.json"
    echo -e "    日志: /var/log/sing-box.log"
    echo ""
    echo -e "  ${CYAN}正在进入管理面板...${NC}"
    sleep 1
}

# ============================================================
# 主流程
# ============================================================

echo ""
echo -e "${CYAN}╔════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║        Singbox-Pro v${SCRIPT_VERSION} 一键部署           ║${NC}"
echo -e "${CYAN}║        Multi-Protocol Proxy Suite              ║${NC}"
echo -e "${CYAN}╚════════════════════════════════════════════════╝${NC}"
echo ""

_check_root
_step_deps
_step_scripts
_step_singbox
_step_config
_step_service
_step_firewall_hint

# 自动进入管理面板
# 优先用绝对路径（避免某些容器 PATH 不含 /usr/local/bin 时 command -v 找不到）
if [ -x "$SHORTCUT" ]; then
    exec "$SHORTCUT"
elif command -v sb &>/dev/null; then
    exec sb
elif [ -x "$SB_SCRIPT" ]; then
    exec bash "$SB_SCRIPT"
else
    echo -e "  ${YELLOW}管理面板启动文件未就绪，请手动运行: bash ${SB_SCRIPT}${NC}"
fi
