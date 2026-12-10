#!/bin/bash
# ============================================================
# singbox.sh — Sing-box 核心安装/配置/服务管理模块
# 可被 sb.sh source 加载，也可独立运行
# ============================================================
export SINGBOX_MOD_VERSION="${PROJECT_VERSION}"

# --- 路径定义 ---
SINGBOX_DIR="${SINGBOX_DIR:-/usr/local/etc/sing-box}"
SINGBOX_BIN="${SINGBOX_BIN:-/usr/local/bin/sing-box}"
CONFIG_FILE="${CONFIG_FILE:-${SINGBOX_DIR}/config.json}"
METADATA_FILE="${METADATA_FILE:-${SINGBOX_DIR}/metadata.json}"
# SB_VERSION 从 core.sh 获取（SSOT），独立运行也可通过下方 source 获得

# --- 函数继承检测 ---
if ! declare -f _info >/dev/null 2>&1; then
    SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
    source "${SCRIPT_DIR}/core.sh" 2>/dev/null || {
        echo "[错误] 无法加载 core.sh，请确保模块完整"
        exit 1
    }
fi

# 注: _get_arch 已在 core.sh 统一定义（SSOT），此处不再重复

# --- 安装/更新 sing-box 核心 ---
_sb_install_core() {
    local arch=$(_get_arch)
    local version="${1:-${SB_VERSION:-1.13.14}}"
    local tmp_dir=$(mktemp -d)
    local pkg_name="sing-box-${version}-linux-${arch}"
    # musl libc（Alpine 等）需下载 musl 专用包，否则 glibc 二进制在 musl 系统上直接段错误
    if _is_musl; then
        pkg_name="${pkg_name}-musl"
    fi
    local base_url="https://github.com/SagerNet/sing-box/releases/download/v${version}"

    _info "正在下载 sing-box v${version} (${arch})..."

    # P0-1：下载 sing-box 必须校验官方校验和文件，失败关闭。
    # 优先用 ${pkg}.tar.gz.sha256sum，其次用 releases 的 checksums.txt；
    # 两者都拿不到时拒绝安装，不静默装一个没验过的二进制。
    # TODO：若上游改名/取消该校验和文件，在此更新文件名，不要直接删校验。
    local sums_url=""
    if _download "${base_url}/${pkg_name}.tar.gz.sha256sum" "${tmp_dir}/sums" 2>/dev/null && [ -s "${tmp_dir}/sums" ]; then
        sums_url="${base_url}/${pkg_name}.tar.gz.sha256sum"
    elif _download "${base_url}/checksums.txt" "${tmp_dir}/sums" 2>/dev/null && [ -s "${tmp_dir}/sums" ]; then
        sums_url="${base_url}/checksums.txt"
    fi
    # 校验和文件拿不到 = 无法验证，失败关闭，不装没验过的二进制。
    if [ -z "$sums_url" ]; then
        _error "拿不到 sing-box 官方校验和文件（${pkg_name}.tar.gz.sha256sum / checksums.txt），拒绝安装"
        rm -rf "$tmp_dir"
        return 1
    fi
    # 注意：压缩包落盘用 ${pkg_name}.tar.gz 这个文件名，校验和文件里登记的
    # 就是这个名字，_verify_against_checksums_file 靠文件名匹配。
    # GitHub 主源（_dl_verified：有校验和文件时校验通过才落盘，失败即拒绝）
    if ! _dl_verified "${base_url}/${pkg_name}.tar.gz" "${tmp_dir}/${pkg_name}.tar.gz" "" "$sums_url"; then
        # 镜像源回退：镜像也要走同一套校验，校验和文件仍从官方主源取
        _warn "GitHub 下载失败，尝试镜像源..."
        local mirror_url="${GH_PROXY:-https://ghproxy.net/}https://github.com/SagerNet/sing-box/releases/download/v${version}/${pkg_name}.tar.gz"
        if ! _dl_verified "${mirror_url}" "${tmp_dir}/${pkg_name}.tar.gz" "" "$sums_url"; then
            _error "sing-box 下载或校验失败，请检查网络（校验失败时绝不安装）"
            rm -rf "$tmp_dir"
            return 1
        fi
    fi

    # 高优先级：解压前拒绝绝对路径 / ../ 成员，防 Tar-Slip。
    _check_tar_members "${tmp_dir}/${pkg_name}.tar.gz" || {
        _error "sing-box 压缩包成员路径异常，拒绝解压"
        rm -rf "$tmp_dir"
        return 1
    }
    tar -xzf "${tmp_dir}/${pkg_name}.tar.gz" -C "$tmp_dir"
    cp -f "${tmp_dir}/${pkg_name}/sing-box" "$SINGBOX_BIN" 2>/dev/null || {
        # 旧版目录结构兼容
        cp -f "${tmp_dir}/sing-box" "$SINGBOX_BIN" 2>/dev/null || {
            _error "找不到 sing-box 可执行文件"
            rm -rf "$tmp_dir"
            return 1
        }
    }

    chmod +x "$SINGBOX_BIN"
    rm -rf "$tmp_dir"

    _success "sing-box v${version} 安装完成"
    return 0
}

# --- 生成基础 config.json ---
_sb_generate_config() {
    mkdir -p "$SINGBOX_DIR"

    # 如果配置已存在且非空，先备份
    if [ -s "$CONFIG_FILE" ]; then
        local backup="${CONFIG_FILE}.backup.$(date +%Y%m%d_%H%M%S)"
        cp "$CONFIG_FILE" "$backup"
        _info "已备份现有配置到: $backup"
    fi

    # 生成默认 NTP 配置 (防 SS-2022 重放攻击 bad timestamp)
    cat > "$CONFIG_FILE" << 'SBEOF'
{
    "log": {
        "level": "warn",
        "output": "/var/log/sing-box.log",
        "timestamp": true
    },
    "ntp": {
        "enabled": true,
        "server": "time.apple.com",
        "server_port": 123,
        "interval": "30m"
    },
    "dns": {
        "servers": [
            {
                "type": "udp",
                "tag": "dns-local",
                "server": "119.29.29.29"
            },
            {
                "type": "udp",
                "tag": "dns-remote",
                "server": "1.1.1.1"
            }
        ],
        "rules": [
            {
                "rule_set": ["geosite-cn", "geosite-category-companies-cn"],
                "server": "dns-local"
            }
        ],
        "final": "dns-remote",
        "strategy": "prefer_ipv4"
    },
    "route": {
        "default_domain_resolver": "dns-local",
        "rule_set": [
            {
                "tag": "geosite-cn",
                "type": "remote",
                "format": "binary",
                "url": "https://github.com/SagerNet/sing-geosite/raw/refs/heads/rule-set/geosite-cn.srs"
            },
            {
                "tag": "geosite-category-companies-cn",
                "type": "remote",
                "format": "binary",
                "url": "https://github.com/SagerNet/sing-geosite/raw/refs/heads/rule-set/geosite-category-companies@cn.srs"
            },
            {
                "tag": "geoip-cn",
                "type": "remote",
                "format": "binary",
                "url": "https://github.com/SagerNet/sing-geoip/raw/refs/heads/rule-set/geoip-cn.srs"
            }
        ],
        "rules": [
            {
                "rule_set": ["geosite-cn", "geosite-category-companies-cn"],
                "outbound": "direct"
            },
            {
                "rule_set": ["geoip-cn"],
                "outbound": "direct"
            }
        ],
        "final": "proxy"
    },
    "inbounds": [],
    "outbounds": [
        {
            "tag": "direct",
            "type": "direct"
        },
        {
            "tag": "proxy",
            "type": "selector",
            "outbounds": ["direct"]
        }
    ]
}
SBEOF

    _success "config.json 已生成"
}

# --- 写入元数据 ---
_sb_init_metadata() {
    local ver="${SCRIPT_VERSION:-${PROJECT_VERSION}}"
    if [ ! -f "$METADATA_FILE" ]; then
        jq -n --arg v "$ver" '{
            version: $v,
            created_at: "",
            server_ip: "",
            domain: "",
            protocols: {},
            argo: {}
        }' > "$METADATA_FILE"
    fi
    local now=$(date '+%Y-%m-%d %H:%M:%S')
    local ip=$(_get_public_ip)
    _atomic_modify_json "$METADATA_FILE" ".version = \"$ver\" | .created_at = \"$now\" | .server_ip = \"${ip:-127.0.0.1}\""
}

# --- 创建 systemd/OpenRC 服务 ---
_sb_setup_service() {
    if [ "$INIT_SYSTEM" == "systemd" ]; then
        cat > /etc/systemd/system/sing-box.service << EOF
[Unit]
Description=sing-box service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
ExecStart=${SINGBOX_BIN} run -c ${CONFIG_FILE}
Restart=on-failure
RestartSec=10s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable sing-box >/dev/null 2>&1

    elif [ "$INIT_SYSTEM" == "openrc" ]; then
        cat > /etc/init.d/sing-box << 'SBOEPENRC'
#!/sbin/openrc-run
name="sing-box"
description="sing-box proxy service"
command="/usr/local/bin/sing-box"
command_args="run -c /usr/local/etc/sing-box/config.json"
command_background="true"
pidfile="/run/sing-box.pid"
SBOEPENRC
        chmod +x /etc/init.d/sing-box
        rc-update add sing-box default >/dev/null 2>&1
    fi
}

# --- nohup 方式管理服务（无 systemd / openrc 的容器环境）---
_sb_manage_nohup() {
    local action="$1"
    local pid_file="/run/sing-box.pid"
    local log_file="/var/log/sing-box.log"

    case "$action" in
        start|restart)
            # 先停掉已有进程（按 pid 文件 + 进程名兜底）
            if [ -f "$pid_file" ]; then
                local old_pid
                old_pid=$(cat "$pid_file" 2>/dev/null)
                [ -n "$old_pid" ] && kill "$old_pid" 2>/dev/null || true
                rm -f "$pid_file"
            fi
            pkill -f "${SINGBOX_BIN} run -c ${CONFIG_FILE}" 2>/dev/null || true
            sleep 1
            nohup "$SINGBOX_BIN" run -c "$CONFIG_FILE" >"$log_file" 2>&1 &
            echo $! > "$pid_file"
            _info "sing-box 已通过 nohup 启动 (PID $(cat "$pid_file" 2>/dev/null))"
            ;;
        stop)
            if [ -f "$pid_file" ]; then
                local pid
                pid=$(cat "$pid_file" 2>/dev/null)
                [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
                rm -f "$pid_file"
            fi
            pkill -f "${SINGBOX_BIN} run -c ${CONFIG_FILE}" 2>/dev/null || true
            _info "sing-box 已停止"
            ;;
        status)
            if [ -f "$pid_file" ] && kill -0 "$(cat "$pid_file" 2>/dev/null)" 2>/dev/null; then
                echo "sing-box 运行中 (nohup, PID $(cat "$pid_file"))"
            else
                echo "sing-box 已停止"
            fi
            ;;
    esac
}

# --- 自动修复 legacy DNS（sing-box 1.12+ 要求 type+server 新格式）---
# 幂等：仅当 dns.servers 存在 legacy 特征（address 字段 / server_port 字段 / 缺 type）时才改写，
# 对已正确配置（type+server）无副作用。供 restart 前自动调用，避免老机器升级 1.13 后启动 FATAL。
_sb_fix_legacy_dns() {
    local cfg="${1:-$CONFIG_FILE}"
    command -v jq >/dev/null 2>&1 || return 0
    [ -f "$cfg" ] || return 0
    # 需要修复的判定:
    #   - 旧字段 address / port 存在
    #   - type 字段缺失 (老模板)
    #   - 现代 server 字段里塞了 "ip:port" 字符串 (sing-box 1.13 不认, 会报
    #     'missing domain resolver', 必须拆成 server + server_port)
    # 注意: 合法的 server_port 字段【不算】 legacy, 不再把它拼回 server (旧逻辑 bug)
    local need
    need=$(jq -r '[ (.dns.servers // [])[] | (
        (.address != null) or
        (.port != null) or
        (has("type") | not) or
        ((.server | type) == "string" and (.server | test("^(\\[[^]]+\\]|[^:]+):[0-9]+$")) and ((.server | startswith("http")) | not))
    ) ] | any' "$cfg" 2>/dev/null)
    [ "$need" = "true" ] || return 0
    cp "$cfg" "${cfg}.bak.$(date +%Y%m%d_%H%M%S)" 2>/dev/null
    if jq '
      .dns.servers |= map(
        (if has("address")
         then (
           if (.address | type) == "string" and (.address | test("^\\[[^]]+\\]:[0-9]+$"))
           then (.server_port = ((.address | ltrimstr("[") | split("]:")[1] | tonumber)) | .server = (.address | ltrimstr("[") | split("]:")[0]))
           elif (.address | type) == "string" and (.address | test("^[^:]+:[0-9]+$")) and ((.address | startswith("http")) | not)
           then (.server_port = ((.address | split(":")[1] | tonumber)) | .server = (.address | split(":")[0]))
           else (.server = .address)
           end
           | del(.address)
         ) else . end)
        | (if has("port") then (.server_port = (.port | tonumber)) | del(.port) else . end)
        | (if (.server | type) == "string" and (.server | test("^\\[[^]]+\\]:[0-9]+$"))
           then (.server_port = ((.server | ltrimstr("[") | split("]:")[1] | tonumber)) | .server = (.server | ltrimstr("[") | split("]:")[0]))
           elif (.server | type) == "string" and (.server | test("^[^:]+:[0-9]+$")) and ((.server | startswith("http")) | not)
           then (.server_port = ((.server | split(":")[1] | tonumber)) | .server = (.server | split(":")[0]))
           else . end)
        | (if (has("type") | not) then (.type = "udp") else . end)
      )
    ' "$cfg" > "${cfg}.tmp" 2>/dev/null && [ -s "${cfg}.tmp" ]; then
        mv "${cfg}.tmp" "$cfg"
        _info "检测到 legacy DNS 格式，已自动修复为 sing-box 1.12+ 的 type+server 新格式"
    else
        rm -f "${cfg}.tmp"
        _warn "legacy DNS 自动修复失败（jq 处理异常），请手动检查 $cfg"
    fi
}

# --- 远程规则集本地化 ---
# 背景 (2026-10-04 真机事故): route.rule_set 用 type=remote 时，sing-box 每次启动都要
# 联网从 GitHub 下载 geosite/geoip。一旦 DNS 或 GitHub 不通 →
#   FATAL start service: initialize rule-set: ... context deadline exceeded
# 进程直接退出 → systemd Restart=on-failure 无限重启（实测 restart counter 2054）
# → 端口永远起不来 → 所有节点 -1。
# 本函数把 remote 规则集下载成本地 .srs 并改写成 type=local，去掉启动期网络依赖。
# 幂等：没有 remote 规则集时直接返回；下载失败则保持原状并告警。
_sb_localize_rule_sets() {
    local cfg="${1:-$CONFIG_FILE}"
    command -v jq >/dev/null 2>&1 || return 0
    [ -f "$cfg" ] || return 0

    local remote_n
    remote_n=$(jq -r '[ (.route.rule_set // [])[] | select(.type == "remote") ] | length' "$cfg" 2>/dev/null)
    [ "${remote_n:-0}" -gt 0 ] 2>/dev/null || return 0

    local dir="${SINGBOX_RULESET_DIR:-/usr/local/share/sing-box/rule-set}"
    mkdir -p "$dir" 2>/dev/null
    local tmp="${cfg}.ruleset.tmp"
    cp "$cfg" "$tmp" 2>/dev/null || return 0

    jq -r '.route.rule_set[] | select(.type == "remote") | "\(.tag)\t\(.url)"' "$cfg" 2>/dev/null \
    | while IFS=$'\t' read -r tag url; do
        [ -z "$tag" ] || [ -z "$url" ] && continue
        local f="$dir/${tag}.srs"
        if curl -fsL -m 60 -o "$f" "$url" 2>/dev/null && [ -s "$f" ]; then
            if jq --arg t "$tag" --arg p "$f" \
                '(.route.rule_set[] | select(.tag == $t and .type == "remote")) |= {tag: $t, type: "local", format: "binary", path: $p}' \
                "$tmp" > "${tmp}.2" 2>/dev/null && [ -s "${tmp}.2" ]; then
                mv "${tmp}.2" "$tmp"
                _info "规则集已本地化: $tag"
            else
                rm -f "${tmp}.2"
            fi
        else
            _warn "规则集下载失败，保持远程（启动仍需联网）: $tag"
            rm -f "$f" 2>/dev/null
        fi
    done

    if [ -s "$tmp" ] && jq empty "$tmp" 2>/dev/null; then
        mv "$tmp" "$cfg"
    else
        rm -f "$tmp"
    fi
}

# --- 上次验证可用的配置快照（重启失败时用于自动回滚）---
LAST_GOOD_CONFIG="${CONFIG_FILE}.lastgood"

# --- 统计 sing-box 实际监听的端口数；没有 ss/netstat 时输出为空 ---
_sb_count_listen_ports() {
    if command -v ss >/dev/null 2>&1; then
        ss -tulnp 2>/dev/null | grep -c 'sing-box' || true
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tulnp 2>/dev/null | grep -c 'sing-box' || true
    fi
}

# --- nohup 模式进程是否存活 ---
_sb_nohup_alive() {
    local pid_file="/run/sing-box.pid"
    local pid
    pid="$(cat "$pid_file" 2>/dev/null || true)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

# --- 单次健康判定：进程活着 + 端口真的在监听 ---
# 只看 is-active 不够：systemd Restart=always 在崩溃重启的间隙里仍可能返回
# active，而实际没有任何端口在监听（曾因此误判「服务正常」，节点全 -1）。
_sb_is_healthy_now() {
    [ -z "${INIT_SYSTEM:-}" ] && _detect_init_system
    case "$INIT_SYSTEM" in
        systemd) systemctl is-active --quiet sing-box 2>/dev/null || return 1 ;;
        openrc)  rc-service sing-box status 2>/dev/null | grep -q 'started' || return 1 ;;
        nohup)   _sb_nohup_alive || return 1 ;;
        *)       return 1 ;;
    esac
    local ports
    ports="$(_sb_count_listen_ports)"
    # 空 = 系统里没有 ss/netstat，只能信进程状态；有工具却 0 端口 = 没起来
    [ -z "$ports" ] || [ "$ports" -gt 0 ]
}

# --- 等待服务真正可用（最多 $1 秒）---
_sb_wait_healthy() {
    local timeout="${1:-15}" i=0 start_restarts="" restarts=""
    if [ "${INIT_SYSTEM:-}" = "systemd" ]; then
        start_restarts="$(systemctl show sing-box -p NRestarts --value 2>/dev/null || true)"
    fi
    while [ "$i" -lt "$timeout" ]; do
        sleep 1
        i=$((i + 1))
        # 崩溃循环检测：等待期间重启计数还在涨，说明配置一启动就挂，不必等满超时
        if [ "${INIT_SYSTEM:-}" = "systemd" ] && [ -n "$start_restarts" ]; then
            restarts="$(systemctl show sing-box -p NRestarts --value 2>/dev/null || true)"
            if [ -n "$restarts" ] && [ "$restarts" -gt "$start_restarts" ] 2>/dev/null; then
                return 1
            fi
        fi
        if _sb_is_healthy_now; then
            return 0
        fi
    done
    return 1
}

# --- 失败时打印最后几行日志（只取 5 行，避免刷屏）---
_sb_show_failure_hint() {
    local lines=""
    if [ "${INIT_SYSTEM:-}" = "systemd" ]; then
        lines="$(journalctl -u sing-box -n 5 --no-pager 2>/dev/null | tail -5 || true)"
        [ -n "$lines" ] && echo "$lines" | sed 's/^/    /'
        _warn "完整日志: journalctl -u sing-box -n 50 --no-pager"
    else
        [ -f /var/log/sing-box.log ] && tail -5 /var/log/sing-box.log | sed 's/^/    /'
        _warn "完整日志: tail -50 /var/log/sing-box.log"
    fi
}

# --- 检测配置里 inbounds 是否为空（尚未配置任何节点入站）---
# 空配置虽能通过 sing-box check（语法合法），但启动后会因无入站而正常退出，
# 被下面的「端口监听」判定误报为「崩溃循环」。这里先识别该半成品状态。
_sb_inbounds_empty() {
    [ -f "$CONFIG_FILE" ] || return 1
    command -v jq >/dev/null 2>&1 || return 1
    local n
    n="$(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo "")"
    [ -n "$n" ] && [ "$n" = "0" ]
}

# --- 重启服务并验证 ---
_sb_restart_and_verify() {
    # 半成品防御：配置里没有任何入站（还没配节点）时，sing-box 启动后会因
    # 无事可做而正常退出，之前会被误报成「崩溃循环」。这里直接友好提示。
    if _sb_inbounds_empty; then
        _warn "当前配置 inbounds 为空 —— 尚未配置任何节点入站，sing-box 无端口可监听。"
        _warn "请先通过 'sb' 菜单添加节点协议（VLESS Reality / AnyTLS / TUIC / Hysteria2 / Trojan 等），再重启。"
        _warn "若本机无需 sing-box，可执行 'systemctl disable --now sing-box' 停用。"
        return 1
    fi

    _sb_fix_legacy_dns "$CONFIG_FILE"
    _sb_localize_rule_sets "$CONFIG_FILE"

    # 重启前先校验配置，避免配置语法错误导致 sing-box 启动失败、服务断线
    if [ -x "$SINGBOX_BIN" ] && [ -f "$CONFIG_FILE" ]; then
        local check_err
        if ! check_err=$("$SINGBOX_BIN" check -c "$CONFIG_FILE" 2>&1); then
            _error "配置校验失败，已取消重启以防断线（请用 'sing-box check -c $CONFIG_FILE' 查看详情）"
            echo "$check_err" >&2
            if echo "$check_err" | grep -qi "missing domain resolver"; then
                _warn "病根: 配置文件里某个 DNS server 的地址填成了【域名】而非 IP，sing-box 无法解析它。"
                _warn "排查: jq '.dns.servers' $CONFIG_FILE  把其中的域名地址改成 IP（如 223.5.5.5）即可。"
            fi
            return 1
        fi
    fi

    # P0 #1: 额外校验「协议/传输/flow 兼容性」(sing-box check 不拦截这类逻辑矛盾,
    # 如 ws+flow, 它会启动但客户端必连不通)。校验不过则取消重启, 避免把矛盾配置上线。
    if ! _proto_validate_flow_compat "$CONFIG_FILE"; then
        _error "兼容性校验未通过，已取消重启以防矛盾配置导致节点不可用"
        return 1
    fi

    _manage_service "restart"

    if _sb_wait_healthy 15; then
        # 只有真正验证通过才记为「上次可用」，避免把坏配置当基准
        cp -f "$CONFIG_FILE" "$LAST_GOOD_CONFIG" 2>/dev/null || true
        chmod 600 "$LAST_GOOD_CONFIG" 2>/dev/null || true
        local port_n
        port_n="$(_sb_count_listen_ports)"
        if [ -n "$port_n" ] && [ "$port_n" -gt 0 ] 2>/dev/null; then
            _success "sing-box 服务运行正常（${port_n} 个端口在监听）"
        else
            _success "sing-box 服务运行正常"
        fi
        return 0
    fi

    _error "sing-box 重启后 15 秒内未能正常监听端口（启动失败或崩溃循环）"
    _sb_show_failure_hint

    # 自动回滚：本次改动把服务搞挂了，恢复上次验证可用的配置
    if [ -f "$LAST_GOOD_CONFIG" ] && ! cmp -s "$LAST_GOOD_CONFIG" "$CONFIG_FILE" 2>/dev/null; then
        local failed_cfg="${CONFIG_FILE}.failed.$(date +%Y%m%d_%H%M%S)"
        cp -f "$CONFIG_FILE" "$failed_cfg" 2>/dev/null || true
        _warn "已自动回滚到上次可用配置（出问题的配置留档: $(basename "$failed_cfg")）"
        cp -f "$LAST_GOOD_CONFIG" "$CONFIG_FILE" 2>/dev/null || true
        _manage_service "restart"
        if _sb_wait_healthy 15; then
            _success "回滚成功，服务已恢复（本次改动的配置未生效）"
        else
            _error "回滚后服务仍未恢复，需要手工介入"
            _sb_show_failure_hint
        fi
    else
        _warn "没有可用的历史配置快照，无法自动回滚；请按上面的日志排查"
    fi
    return 1
}

# --- 检查 sing-box 是否已安装 ---
_sb_is_installed() {
    [ -f "$SINGBOX_BIN" ] && [ -f "$CONFIG_FILE" ]
}

_require_singbox() {
    if ! _sb_is_installed; then
        _error "sing-box 未安装，请先运行 install.sh 部署"
        return 1
    fi
    return 0
}

# --- 检测并提示升级老证书/老 DNS（v2.1.0 引入）---
# 背景 (2026-07-30): 修复 DNS 污染 (8.8.8.8 → 1.1.1.1) + 证书缺 SAN
#   - 老用户 cert.pem 没有 SAN, TUIC/AnyTLS/Hysteria2 现代客户端会报
#     'certificate is not standards compliant' → 协议握手失败
#   - 老用户 dns-remote 还是 8.8.8.8, 在香港/亚洲部分网络被污染返回 Twitter/Facebook IP
# 新装用户已是新版本, 无需提示。
_sb_check_legacy_config() {
    local issues=""

    # 1. 检测证书 SAN（兼容 LibreSSL/OpenSSL：用 -text 解析）
    if [ -f "$SINGBOX_DIR/cert.pem" ]; then
        local san=$(openssl x509 -in "$SINGBOX_DIR/cert.pem" -noout -text 2>/dev/null \
                    | grep -A1 "Subject Alternative Name" | tail -1)
        [ -z "$san" ] && issues="${issues}cert"
    fi

    # 2. 检测老 DNS
    if [ -f "$CONFIG_FILE" ]; then
        local old_dns=$(jq -r '
            (.dns.servers[]? | select(.tag=="dns-remote") | .server) as $r |
            (.dns.servers[]? | select(.tag=="dns-local") | .server) as $l |
            if ($r == "8.8.8.8" or $l == "223.5.5.5") then "yes" else "no" end
        ' "$CONFIG_FILE" 2>/dev/null)
        [ "$old_dns" = "yes" ] && issues="${issues}dns"
    fi

    [ -z "$issues" ] && return 0

    echo ""
    echo -e "${YELLOW}╭─────────────────────────────────────────────────╮${NC}"
    echo -e "${YELLOW}│  ${NC}检测到配置可优化 (${CYAN}v2.1.0${NC} 修复)               ${YELLOW}│${NC}"
    echo -e "${YELLOW}╰─────────────────────────────────────────────────╯${NC}"
    [[ "$issues" == *cert* ]] && echo -e "  ${YELLOW}●${NC} 证书缺 SAN — TUIC/AnyTLS/Hysteria2 在 v2rayN 6.x+ 等严格 TLS 客户端会握手失败"
    [[ "$issues" == *dns* ]] && echo -e "  ${YELLOW}●${NC} DNS 仍用 8.8.8.8/223.5.5.5 — 在部分 ISP 网络被污染导致代理超时"
    echo ""
    echo -e "  推荐执行: ${GREEN}sb upgrade-config${NC}  一键升级证书 + DNS"
    echo ""
    read -p "  是否立即升级？[y/N] " ans
    if [[ "$ans" =~ ^[Yy]$ ]]; then
        _sb_upgrade_legacy_config "$issues"
    else
        echo -e "  ${CYAN}[提示]${NC} 稍后可用 ${GREEN}sb upgrade-config${NC} 手动触发"
    fi
}

# --- 执行老配置升级（被 _sb_check_legacy_config 调用 / sb upgrade-config 触发）---
_sb_upgrade_legacy_config() {
    local issues="${1:-}"
    [ -z "$issues" ] && {
        # 主动调用时自动检测
        issues=""
        if [ -f "$SINGBOX_DIR/cert.pem" ]; then
            local san=$(openssl x509 -in "$SINGBOX_DIR/cert.pem" -noout -text 2>/dev/null \
                        | grep -A1 "Subject Alternative Name" | tail -1)
            [ -z "$san" ] && issues="${issues}cert"
        fi
        if [ -f "$CONFIG_FILE" ]; then
            local old_dns=$(jq -r '
                (.dns.servers[]? | select(.tag=="dns-remote") | .server) as $r |
                (.dns.servers[]? | select(.tag=="dns-local") | .server) as $l |
                if ($r == "8.8.8.8" or $l == "223.5.5.5") then "yes" else "no" end
            ' "$CONFIG_FILE" 2>/dev/null)
            [ "$old_dns" = "yes" ] && issues="${issues}dns"
        fi
    }
    [ -z "$issues" ] && { _info "无需升级"; return 0; }

    _sb_backup_config
    local restarted=0

    # 1. 重新生成证书（含 SAN）
    if [[ "$issues" == *cert* ]]; then
        local ts=$(date +%s)
        if [ -f "$SINGBOX_DIR/cert.pem" ]; then
            mv "$SINGBOX_DIR/cert.pem" "$SINGBOX_DIR/cert.pem.bak.$ts"
            _info "旧证书已备份: cert.pem.bak.$ts"
        fi
        if [ -f "$SINGBOX_DIR/key.pem" ]; then
            mv "$SINGBOX_DIR/key.pem" "$SINGBOX_DIR/key.pem.bak.$ts"
            _info "旧私钥已备份: key.pem.bak.$ts"
        fi
        openssl req -x509 -newkey rsa:2048 -keyout "$SINGBOX_DIR/key.pem" \
            -out "$SINGBOX_DIR/cert.pem" -days 3650 -nodes \
            -subj "/CN=sing-box-pro" \
            -addext "subjectAltName=DNS:sing-box-pro,DNS:localhost,IP:127.0.0.1" 2>/dev/null
        # P0-2：旧写法 chmod 644 cert.pem key.pem 把私钥设成世界可读。
        # 证书 644、私钥 600，分开设置。
        chmod 644 "$SINGBOX_DIR/cert.pem"
        chmod 600 "$SINGBOX_DIR/key.pem"
        _success "证书已重新生成（含 SAN）"
        restarted=1
    fi

    # 2. 替换老 DNS
    if [[ "$issues" == *dns* ]]; then
        _atomic_modify_json "$CONFIG_FILE" '
            (.dns.servers[] | select(.tag == "dns-local") | .server) = "119.29.29.29" |
            (.dns.servers[] | select(.tag == "dns-remote") | .server) = "1.1.1.1"
        '
        _success "DNS 已升级: dns-local=119.29.29.29, dns-remote=1.1.1.1"
        restarted=1
    fi

    if [ "$restarted" -eq 1 ]; then
        _sb_restart_and_verify
        echo ""
        _warn "⚠️  证书已更换 — 所有 TLS 协议节点的 share link 已失效"
        _warn "    请重新分享节点获取新链接（旧链接握手会失败）"
    fi
}

# --- 获取 sing-box 版本 ---
_sb_get_version() {
    if [ -f "$SINGBOX_BIN" ]; then
        "$SINGBOX_BIN" version 2>/dev/null | head -n1 | awk '{print $3}'
    else
        echo "未安装"
    fi
}

# --- 检查 sing-box 核心是否有新版本（GitHub latest release）---
# 仅做查询+提示，不自动升级；实际升级在 _ui_update_core（菜单 [12]）手动触发。
_sb_check_core_update() {
    [ -x "$SINGBOX_BIN" ] || { _warn "sing-box 未安装，跳过核心版本检查"; return 1; }

    local cur=$("$SINGBOX_BIN" version 2>/dev/null | head -n1 | awk '{print $3}')
    [ -z "$cur" ] && { _warn "无法获取当前 sing-box 版本"; return 1; }

    _info "正在查询 sing-box 最新版本..."
    local latest=""
    local api="https://api.github.com/repos/SagerNet/sing-box/releases/latest"
    if [ -n "${GH_PROXY:-}" ]; then
        latest=$( { curl -fsSL --connect-timeout 10 "${GH_PROXY%/}/${api#https://}" 2>/dev/null | jq -r '.tag_name // empty' | sed 's/^v//'; } || true)
    fi
    [ -z "$latest" ] && latest=$( { curl -fsSL --connect-timeout 10 "$api" 2>/dev/null | jq -r '.tag_name // empty' | sed 's/^v//'; } || true)
    [ -z "$latest" ] && { _warn "无法获取最新版本（网络/API 限制，可稍后重试）"; return 1; }

    if [ "$cur" = "$latest" ]; then
        _info "sing-box 核心已是最新: v${cur}"
        return 0
    fi
    _warn "sing-box 核心有新版本: 当前 v${cur} → 最新 v${latest}"
    _info "如需更新，请运行: sb → 12 (安装/更新核心) → 输入 ${latest}"
    return 0
}

# --- 获取服务状态 ---
_sb_get_status() {
    if ! _sb_is_installed; then
        echo -e "${RED}○ 未安装${NC}"
        return
    fi

    if [ "$INIT_SYSTEM" == "systemd" ]; then
        if systemctl is-active --quiet sing-box 2>/dev/null; then
            echo -e "${GREEN}● 运行中${NC}"
        else
            echo -e "${RED}○ 已停止${NC}"
        fi
    elif [ "$INIT_SYSTEM" == "openrc" ]; then
        if rc-service sing-box status 2>/dev/null | grep -q "started"; then
            echo -e "${GREEN}● 运行中${NC}"
        else
            echo -e "${RED}○ 已停止${NC}"
        fi
    else
        local pid_file="/run/sing-box.pid"
        if [ -f "$pid_file" ] && kill -0 "$(cat "$pid_file" 2>/dev/null)" 2>/dev/null; then
            echo -e "${GREEN}● 运行中 (nohup)${NC}"
        else
            echo -e "${RED}○ 已停止${NC}"
        fi
    fi
}

# --- 获取已配置的协议 ---
_sb_get_protocols() {
    [ ! -f "$CONFIG_FILE" ] && { echo "无"; return; }
    jq -r '[.inbounds[].type] | unique | join(", ")' "$CONFIG_FILE" 2>/dev/null || echo "解析失败"
}

# --- 获取入站节点数量 ---
_sb_get_inbound_count() {
    [ ! -f "$CONFIG_FILE" ] && { echo "0"; return; }
    jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo "0"
}

# --- 备份配置 ---
_sb_backup_config() {
    _require_singbox || return 1
    local backup="${CONFIG_FILE}.backup.$(date +%Y%m%d_%H%M%S)"
    cp "$CONFIG_FILE" "$backup"
    _info "配置已备份到: $backup"
    _sb_prune_config_backups
}

# --- 备份轮转：只保留最近 N 份，避免长期使用后堆几百个小文件 ---
# 注意: 函数必须恒返回 0 —— 它被 _sb_backup_config 末行调用，
# 在 set -e 下返回非零会把整个面板带走。
_sb_prune_glob() {
    local prefix="$1" keep="${2:-10}" olds=""
    olds="$( { ls -1t "${prefix}"* 2>/dev/null || true; } | tail -n +$((keep + 1)) || true)"
    if [ -n "$olds" ]; then
        printf '%s\n' "$olds" | while IFS= read -r f; do
            if [ -n "$f" ]; then rm -f "$f" 2>/dev/null || true; fi
        done
    fi
    return 0
}

_sb_prune_config_backups() {
    _sb_prune_glob "${CONFIG_FILE}.backup." 10
    _sb_prune_glob "${CONFIG_FILE}.failed." 5
    return 0
}

# ============================================================
# DNS 管理 — IPv6 优先 / 流媒体 DNS 解锁
# ============================================================

IPV6_DNS_STATE="${SINGBOX_DIR}/.ipv6_dns_enabled"
STREAMING_DNS_STATE="${SINGBOX_DIR}/.streaming_dns"

# --- IPv6 DNS 状态 ---
_dns_ipv6_status() {
    if [ -f "$IPV6_DNS_STATE" ]; then
        echo -e "${GREEN}● IPv6 优先${NC}"
    else
        echo -e "${YELLOW}○ IPv4 优先${NC}（默认）"
    fi
}

# --- 启用 IPv6 DNS ---
_dns_ipv6_enable() {
    local ipv6=$(timeout 3 curl -s6 ifconfig.me 2>/dev/null)
    [ -z "$ipv6" ] && { _error "本机无 IPv6 地址，无法启用"; return 1; }

    _sb_backup_config
    # 修复 (2026-07-30): IPv6 DNS 用 Cloudflare DoH 而非 2001:4860:4860::8888 (Google),
    # 后者在部分地区被污染。DoH 走 https 抗污染能力强。
    _atomic_modify_json "$CONFIG_FILE" '
        .dns.strategy = "prefer_ipv6" |
        (.dns.servers[] | select(.tag == "dns-local") | .server) = "2400:3200::1" |
        (.dns.servers[] | select(.tag == "dns-remote") | .type) = "https" |
        (.dns.servers[] | select(.tag == "dns-remote") | .server) = "1.1.1.1" |
        del(.dns.servers[] | select(.tag == "dns-remote") | .server_port)
    '
    touch "$IPV6_DNS_STATE"
    _sb_restart_and_verify
    _success "IPv6 DNS 优先已启用 — 出站连接将优先使用 IPv6 (dns-remote 切 DoH)"
}

# --- 禁用 IPv6 DNS ---
_dns_ipv6_disable() {
    _sb_backup_config
    # 修复 (2026-07-30): dns-remote 恢复为 1.1.1.1 而非 8.8.8.8 (8.8.8.8 在多网络下被污染)
    _atomic_modify_json "$CONFIG_FILE" '
        .dns.strategy = "prefer_ipv4" |
        (.dns.servers[] | select(.tag == "dns-local") | .server) = "119.29.29.29" |
        (.dns.servers[] | select(.tag == "dns-remote") | .type) = "udp" |
        (.dns.servers[] | select(.tag == "dns-remote") | .server) = "1.1.1.1" |
        del(.dns.servers[] | select(.tag == "dns-remote") | .server_port)
    '
    rm -f "$IPV6_DNS_STATE"
    _sb_restart_and_verify
    _success "已恢复 IPv4 DNS 优先 (1.1.1.1 / 119.29.29.29)"
}

# --- 流媒体 DNS 状态 ---
_streaming_dns_status() {
    if [ -f "$STREAMING_DNS_STATE" ]; then
        local addr=$(cat "$STREAMING_DNS_STATE")
        echo -e "${GREEN}● ${addr}${NC}"
    else
        echo -e "${YELLOW}○ 未设置${NC}"
    fi
}

# --- 设置流媒体 DNS ---
_streaming_dns_set() {
    local addr="$1"
    [ -z "$addr" ] && { _error "请提供 DNS 地址"; return 1; }
    # 流媒体 DNS 必须是 IP（v4/v6）。域名地址会触发 sing-box 1.12+ 的
    # "missing domain resolver for domain server address" 启动失败，进而被
    # 重启前校验拦下、服务无法恢复。含字母即视为域名，直接拒绝。
    if echo "$addr" | grep -qE '[a-zA-Z]'; then
        _error "流媒体 DNS 必须为 IP 地址（如 1.1.1.1），不支持域名: $addr"
        return 1
    fi

    # 归一化: 若用户填了 'ip:port' (如 1.1.1.1:53), 拆成 server + server_port,
    # 否则 1.13 会把整个 'ip:port' 当域名解析导致启动失败。纯 IP / IPv6 保持原样。
    local dns_server="$addr" dns_port=""
    if echo "$addr" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+$'; then
        dns_server=$(echo "$addr" | cut -d: -f1)
        dns_port=$(echo "$addr" | cut -d: -f2)
        _info "检测到 'ip:port' 格式，已拆分为 server=$dns_server port=$dns_port"
    fi

    _sb_backup_config

    # 先清理旧配置（避免重复）
    if jq -e '.dns.servers[] | select(.tag == "dns-streaming")' "$CONFIG_FILE" >/dev/null 2>&1; then
        _atomic_modify_json "$CONFIG_FILE" 'del(.dns.servers[] | select(.tag == "dns-streaming"))'
    fi
    if jq -e '.dns.rules[] | select(.server == "dns-streaming")' "$CONFIG_FILE" >/dev/null 2>&1; then
        _atomic_modify_json "$CONFIG_FILE" 'del(.dns.rules[] | select(.server == "dns-streaming"))'
    fi

    # 添加新的流媒体 DNS (server 已归一化为纯 IP, 端口单独写 server_port)
    local stream_json='{"tag":"dns-streaming","type":"udp","server":"'"$dns_server"'","detour":"proxy"}'
    if [ -n "$dns_port" ]; then
        stream_json=$(echo "$stream_json" | jq --argjson p "$dns_port" '. + {server_port: $p}')
    fi
    _atomic_modify_json "$CONFIG_FILE" ".dns.servers += [$stream_json]"
    _atomic_modify_json "$CONFIG_FILE" '.dns.rules += [{
        "domain_suffix": [
            "netflix.com", "nflxvideo.net", "nflxext.com",
            "disneyplus.com", "disney-plus.net",
            "hbo.com", "hbomax.com", "max.com",
            "hulu.com", "hulustream.com",
            "amazon.com", "primevideo.com",
            "youtube.com", "googlevideo.com",
            "spotify.com",
            "tiktok.com", "tiktokcdn.com",
            "dazn.com", "paramountplus.com",
            "peacocktv.com", "appletv.com"
        ],
        "server": "dns-streaming"
    }]'
    echo "$addr" > "$STREAMING_DNS_STATE"
    _sb_restart_and_verify
    _success "流媒体 DNS 已设置: ${addr}"
}

# --- 移除流媒体 DNS ---
_streaming_dns_remove() {
    if ! jq -e '.dns.servers[] | select(.tag == "dns-streaming")' "$CONFIG_FILE" >/dev/null 2>&1; then
        [ -f "$STREAMING_DNS_STATE" ] && rm -f "$STREAMING_DNS_STATE"
        return 0
    fi

    _sb_backup_config
    _atomic_modify_json "$CONFIG_FILE" 'del(.dns.servers[] | select(.tag == "dns-streaming"))'
    _atomic_modify_json "$CONFIG_FILE" 'del(.dns.rules[] | select(.server == "dns-streaming"))'
    rm -f "$STREAMING_DNS_STATE"
    _sb_restart_and_verify
    _success "流媒体 DNS 已移除"
}

# --- 升级备份轮转：只留最近 N 份 .backup.<时间戳>/ 目录 ---
# _sb_prune_glob 只删文件，备份目录必须 rm -rf；且只删本项目目录下
# 以 .backup. 开头的目录，不碰其他路径。
_sb_prune_upgrade_backups() {
    local root="${1:-.}" keep="${2:-5}" olds=""
    olds="$( { ls -1dt "${root}"/.backup.* 2>/dev/null || true; } | tail -n +$((keep + 1)) || true)"
    if [ -n "$olds" ]; then
        printf '%s\n' "$olds" | while IFS= read -r d; do
            case "$d" in
                */.backup.*) rm -rf "$d" 2>/dev/null || true ;;
            esac
        done
    fi
    return 0
}

# ============================================================
# 脚本升级
# ============================================================

# 升级成功后自动重启面板: bash 启动时就把全部函数加载进内存, 磁盘更新不会刷新当前进程,
# 不重启的话用户必须退出 sb 重新打开才能用上新代码。exec 直接替换当前进程 → 无缝回到新主菜单。
_sb_relaunch_panel() {
    local entry="${SELF_PATH:-$(readlink -f "$0")}"
    [ -x "$entry" ] || entry="/usr/local/share/singbox-pro/sb.sh"
    if [ -x "$entry" ]; then
        echo ""
        _info "代码已更新，正在自动重启面板 (无需手动退出重进)..."
        exec bash "$entry"
    fi
    _warn "自动重启失败 (入口 ${entry} 不可执行)，请退出后重新输入 sb"
}

_sb_upgrade_scripts() {
    echo -e "${CYAN}=== 升级管理脚本 ===${NC}"
    echo ""

    local repo="https://raw.githubusercontent.com/BradMa1/Singbox-Pro/main"
    local lib_dir="$(dirname "$(readlink -f "$0")")/lib"

    # 检测最新版本号: 读 lib/core.sh 的 PROJECT_VERSION_FALLBACK（静态最新发布基线，
    # 所有模块统一引用）。PROJECT_VERSION 现由 git describe 动态派生, 不再含静态字面量,
    # 故此处抓取 FALLBACK 常量作为"已发布最新版"基准。
    # 若设置了 GH_PROXY 优先走镜像, 避免主源 CDN 缓存导致"永远旧版本"的假象。
    _info "正在检查最新版本..."
    local src="${repo}"
    if [ -n "${GH_PROXY:-}" ]; then
        src="${GH_PROXY%/}/${repo#https://}"
    fi
    local remote_ver
    remote_ver=$(curl -fsSL --connect-timeout 10 "${src}/lib/core.sh" 2>/dev/null | sed -n 's/^export PROJECT_VERSION_FALLBACK="\([^"]*\)".*/\1/p' | head -1 || echo "")
    if [ -z "$remote_ver" ]; then
        _warn "镜像检查失败，回退主源..."
        remote_ver=$(curl -fsSL --connect-timeout 10 "${repo}/lib/core.sh" 2>/dev/null | sed -n 's/^export PROJECT_VERSION_FALLBACK="\([^"]*\)".*/\1/p' | head -1 || echo "")
    fi
    if [ -z "$remote_ver" ]; then
        remote_ver=$(curl -fsSL --connect-timeout 10 "${repo}/install.sh" 2>/dev/null | sed -n 's/^export SCRIPT_VERSION="\([^"]*\)".*/\1/p' | head -1 || echo "")
    fi

    [ -z "$remote_ver" ] && { _error "无法检测最新版本，请检查网络"; read -p "按回车键返回..."; return 1; }

    echo -e "  当前版本: ${SCRIPT_VERSION:-${PROJECT_VERSION}}"
    echo -e "  最新版本: ${remote_ver}"
    if [ "$remote_ver" = "${SCRIPT_VERSION:-${PROJECT_VERSION}}" ]; then
        echo -e "  ${YELLOW}版本号相同，但仍会覆盖刷新全部代码文件（修复不一定改版本号）${NC}"
    fi
    echo ""

    # git 部署优先: install.sh 现在默认 git clone 部署 (github → VPS),
    # 运行目录是 git 仓库时直接 git pull, 避免 curl 逐文件覆盖导致 git 工作区变脏
    # (git pull 会连同 install.sh 等仓库内全部文件一起更新, 比逐文件更完整)
    local repo_root="$(cd "$(dirname "$lib_dir")" 2>/dev/null && pwd)"
    if [ -n "$repo_root" ] && [ -d "${repo_root}/.git" ] && command -v git >/dev/null 2>&1; then
        _info "检测到 git 仓库部署, 使用 git pull 更新 (与 curl 逐文件等价)..."
        # 注意: 不能用 `if git pull | tail` 判断——管道退出码取 tail(恒0) 会误判成功
        local pull_log="/tmp/sb_gitpull.log"
        if git -C "$repo_root" pull --ff-only >"$pull_log" 2>&1; then
            _success "git pull 更新完成: $(git -C "$repo_root" rev-parse --short HEAD 2>/dev/null)"
            _sb_relaunch_panel
            read -p "按回车键返回..."
            return 0
        fi
        _warn "git pull 失败: $(tail -3 "$pull_log" | tr '\n' ' ')"
        _warn "回退 curl 逐文件更新..."
    fi

    # 备份
    local backup_dir="${lib_dir}/../.backup.$(date +%Y%m%d_%H%M%S)"
    mkdir -p "$backup_dir"

    # 升级文件清单从 SSOT (_SB_LIB_MODULES) 派生, 与 _load_modules 共用同一份模块列表,
    # 避免在多处手动维护白名单导致的"漏加新模块"致命 bug (详见 cert.sh 事故)。
    local files_to_upgrade=("sb.sh|${repo}/sb.sh")
    for mod in "${_SB_LIB_MODULES[@]}"; do
        files_to_upgrade+=("lib/${mod}|${repo}/lib/${mod}")
    done

    # P0-4：旧写法 curl 直接覆盖运行中的代码，只看退出码，不做语法检查，
    # 下载中断/拿到错误页都会把坏文件写上线。改成：先下载到临时目录 →
    # bash -n 语法检查 → 通过后再原子 mv 替换；任一步失败都保留旧文件。
    # TODO(P0-1)：升级脚本目前无官方校验和文件，_dl_verified 在此只做大小检查
    # 并告警；后续若发布带签名的校验和清单，应在此传入校验和文件 URL。
    local stage_dir
    stage_dir="$(mktemp -d "${TMPDIR:-/tmp}/sb-upgrade.XXXXXX" 2>/dev/null)" || {
        _error "无法创建升级临时目录"
        read -p "按回车键返回..."
        return 1
    }
    local success=0 fail=0
    for entry in "${files_to_upgrade[@]}"; do
        local fname="${entry%%|*}"
        local furl="${entry##*|}"
        local target

        if [ "$fname" = "sb.sh" ]; then
            target="$(readlink -f "$0")"
        else
            target="${lib_dir}/${fname#lib/}"
        fi
        target="$(readlink -f "$target")"

        # 备份（升级前先备份，失败可回滚）
        [ -f "$target" ] && cp "$target" "${backup_dir}/"

        # 下载到临时文件（主源失败走镜像，仍落到同一临时文件）
        local staged="${stage_dir}/${fname##*/}"
        local dl_ok=0
        if _dl_verified "$furl" "$staged" 2>/dev/null; then
            dl_ok=1
        else
            local fmirror="${GH_PROXY:-https://ghproxy.net/}${furl}"
            _dl_verified "$fmirror" "$staged" 2>/dev/null && dl_ok=1
        fi
        if [ "$dl_ok" -ne 1 ]; then
            echo -e "  ${RED}✗${NC} ${fname}（下载失败，旧文件保留）"
            fail=$((fail + 1))
            continue
        fi
        # 语法检查：bash -n 不通过 = 下载内容损坏/被截断/是错误页，绝不覆盖。
        if ! bash -n "$staged" 2>/dev/null; then
            echo -e "  ${RED}✗${NC} ${fname}（语法检查失败，旧文件保留）"
            fail=$((fail + 1))
            continue
        fi
        # 原子替换：同文件系统 mv，失败则旧文件仍在原地。
        if mv -f "$staged" "$target" 2>/dev/null; then
            [ -x "$target" ] || chmod +x "$target"
            echo -e "  ${GREEN}✓${NC} ${fname}"
            success=$((success + 1))
        else
            echo -e "  ${RED}✗${NC} ${fname}（替换失败，旧文件保留）"
            fail=$((fail + 1))
        fi
    done
    rm -rf "$stage_dir" 2>/dev/null || true
    # 升级备份轮转：只留最近 5 份 .backup.<时间戳>/，避免无限堆积。
    # 注意：_sb_prune_glob 用 rm -f，只能删文件，备份是目录，必须用 rm -rf。
    _sb_prune_upgrade_backups "$(dirname "$lib_dir")" 5 2>/dev/null || true

    echo ""
    if [ "$fail" -eq 0 ]; then
        _success "所有 ${success} 个文件升级成功！"
        _info "备份文件: ${backup_dir}"
        # 管理脚本代码已加载进当前进程, 自动重启面板使新代码生效
        _sb_relaunch_panel
        read -p "自动重启失败，按回车键返回旧面板 (新代码需退出重进生效)..."
    else
        _warn "${success} 成功，${fail} 失败"
        _info "备份文件: ${backup_dir}"
        read -p "按回车键返回..."
    fi
}

# --- 私钥权限检查（P0-2）：key.pem 必须是 600，cert.pem 644 ---
# 输出 "<ok|warn|fail>\t<文案>"，供 _sb_health_check 渲染；无私钥文件时返回 ok（未启用 TLS）。
_sb_check_key_perms() {
    local key="${SINGBOX_DIR}/key.pem" cert="${SINGBOX_DIR}/cert.pem" perm=""
    [ -f "$key" ] || { printf 'ok\t私钥文件不存在（未启用 TLS 证书）\n'; return 0; }
    perm="$(stat -c %a "$key" 2>/dev/null || stat -f %Lp "$key" 2>/dev/null || echo "?")"
    if [ "$perm" = "600" ]; then
        printf 'ok\t私钥权限 600（%s）\n' "$key"
    else
        printf 'fail\t私钥权限为 %s，应为 600（%s）—— 任何本地用户都可读私钥\n' "$perm" "$key"
    fi
    if [ -f "$cert" ]; then
        perm="$(stat -c %a "$cert" 2>/dev/null || stat -f %Lp "$cert" 2>/dev/null || echo "?")"
        [ "$perm" = "644" ] && printf 'ok\t证书权限 644（%s）\n' "$cert" \
            || printf 'warn\t证书权限为 %s（建议 644，%s）\n' "$perm" "$cert"
    fi
}

# ============================================================
# 深度健康检查
# ============================================================

_sb_health_check() {
    local exit_code=0

    _include_status() {
        local label="$1" status="$2"
        if [ "$status" = "ok" ]; then
            echo -e "  ${GREEN}✓${NC} ${label}"
        elif [ "$status" = "warn" ]; then
            echo -e "  ${YELLOW}○${NC} ${label}"
            exit_code=1
        else
            echo -e "  ${RED}✗${NC} ${label}"
            exit_code=1
        fi
    }

    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo -e "${CYAN}       Singbox-Pro 深度健康检查${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo ""

    # 1. 核心依赖
    echo -e "${BLUE}── 核心依赖 ──${NC}"
    for cmd in jq curl openssl; do
        if command -v "$cmd" &>/dev/null; then
            local ver=$("$cmd" --version 2>/dev/null | head -1)
            _include_status "$cmd ($ver)" "ok"
        else
            _include_status "$cmd (未安装)" "fail"
        fi
    done
    echo ""

    # 2. sing-box 二进制
    echo -e "${BLUE}── sing-box ──${NC}"
    if [ -f "$SINGBOX_BIN" ]; then
        local sv=$("$SINGBOX_BIN" version 2>/dev/null | head -1 | awk '{print $3}')
        _include_status "二进制文件 ($SINGBOX_BIN v$sv)" "ok"

        # 检查配置有效性
        if "$SINGBOX_BIN" check -c "$CONFIG_FILE" &>/dev/null; then
            _include_status "配置文件 (config.json 语法正确)" "ok"
        else
            _include_status "配置文件 (config.json 语法错误)" "fail"
        fi

        # 进程状态
        if _sb_is_installed; then
            local status_text=$(_sb_get_status)
            if echo "$status_text" | grep -q "运行中"; then
                _include_status "服务状态 (运行中)" "ok"
            else
                _include_status "服务状态 (已停止)" "fail"
            fi
        fi
    else
        _include_status "二进制文件 (未安装)" "fail"
    fi
    echo ""

    # 3. 端口监听
    echo -e "${BLUE}── 端口监听 ──${NC}"
    if [ -f "$CONFIG_FILE" ]; then
        local inbound_count=$(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo 0)
        if [ "$inbound_count" -eq 0 ]; then
            _include_status "入站节点 (0 个，无节点在监听)" "warn"
        else
            echo "  共 ${inbound_count} 个节点:"
            # 高优先级修复：旧写法用管道进 while，while 在子 shell 里跑，
            # _include_status 改的 exit_code 出不了子 shell，端口全挂仍可能返回 0。
            # 改用进程替换 < <(...)，循环在本 shell 执行，失败计入退出码。
            while IFS= read -r node; do
                local ntype=$(echo "$node" | jq -r '.type')
                local nport=$(echo "$node" | jq -r '.listen_port')
                # 修复 (v2.2.5): _verify_port_listen 第二参必须传 tcp/udp 字面量,
                # 原代码误传协议名 (如 vless/anytls) → 一律走 UDP 分支 → TCP 节点全误报「未监听」。
                # tuic/hysteria2 走 UDP, 其余 (vless/anytls/trojan/vmess/ss/socks) 走 TCP。
                local lproto="tcp"
                case "$ntype" in tuic|hysteria2) lproto="udp" ;; esac
                if _verify_port_listen "$nport" "$lproto"; then
                    _include_status "${ntype}:${nport} (监听正常)" "ok"
                else
                    _include_status "${ntype}:${nport} (端口未监听)" "fail"
                fi
            done < <(jq -c '.inbounds[]' "$CONFIG_FILE" 2>/dev/null) || true
        fi
    fi
    echo ""

    # 3.5 协议/传输/flow 兼容性 (P0 #1, v2.1.9)
    echo -e "${BLUE}── 协议兼容性 ──${NC}"
    if _proto_validate_flow_compat "$CONFIG_FILE" 2>/dev/null; then
        _include_status "协议/传输/flow 兼容性 (无 ws+flow 等矛盾配置)" "ok"
    else
        _include_status "协议/传输/flow 兼容性 (存在矛盾配置, 见上方明细)" "fail"
    fi
    echo ""

    # 3.6 私钥权限 (P0-2)
    echo -e "${BLUE}── 私钥权限 ──${NC}"
    local _kst="" _kmsg=""
    while IFS=$'\t' read -r _kst _kmsg; do
        [ -z "$_kst" ] && continue
        _include_status "$_kmsg" "$_kst"
    done < <(_sb_check_key_perms 2>/dev/null)
    echo ""

    # 4. DNS 解析
    echo -e "${BLUE}── DNS 解析 ──${NC}"
    if command -v nslookup &>/dev/null || command -v dig &>/dev/null || command -v host &>/dev/null; then
        local dns_ok="ok"
        local domain_ip=""
        for domain in "google.com" "baidu.com"; do
            domain_ip=$(_dns_resolve "$domain" 2>/dev/null || true)
            if [ -n "$domain_ip" ]; then
                echo -e "    ${GREEN}✓${NC} ${domain} (${domain_ip})"
            else
                echo -e "    ${YELLOW}○${NC} ${domain} (解析超时/失败)"
                dns_ok="warn"
            fi
        done
        if [ "$dns_ok" = "ok" ]; then
            _include_status "DNS 整体状况" "ok"
        else
            _include_status "DNS 整体状况 (部分异常)" "warn"
        fi
    else
        _include_status "DNS 工具 (未安装 nslookup/dig/host)" "warn"
    fi
    echo ""

    # 5. 系统资源
    echo -e "${BLUE}── 系统资源 ──${NC}"
    local mem_total mem_used
    if [ -f /proc/meminfo ]; then
        mem_total=$(awk '/MemTotal/{print $2}' /proc/meminfo)
        mem_used=$(awk '/MemAvailable/{print $2}' /proc/meminfo)
        mem_used=$(( (mem_total - mem_used) / 1024 ))
        mem_total=$(( mem_total / 1024 ))
        echo -e "    内存: ${mem_used}M / ${mem_total}M"
        if [ "$mem_used" -gt "$((mem_total * 9 / 10))" ]; then
            _include_status "内存使用 (${mem_used}M / ${mem_total}M, 超过 90%)" "warn"
        else
            _include_status "内存使用 (${mem_used}M / ${mem_total}M)" "ok"
        fi
    fi

    local disk_usage
    disk_usage=$(df / 2>/dev/null | awk 'NR==2 {print $5}' | tr -d '%' || echo 0)
    echo -e "    磁盘: ${disk_usage}%"
    if [ "$disk_usage" -gt 90 ]; then
        _include_status "磁盘使用 (${disk_usage}%, 超过 90%)" "warn"
    elif [ "$disk_usage" -gt 80 ]; then
        _include_status "磁盘使用 (${disk_usage}%)" "ok"
    else
        _include_status "磁盘使用率 (${disk_usage}%)" "ok"
    fi

    local uptime_secs=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)
    local uptime_days=$((uptime_secs / 86400))
    echo -e "    运行时间: ${uptime_days} 天"
    echo ""

    # 6. 扩展服务
    echo -e "${BLUE}── 扩展服务 ──${NC}"

    # Argo
    local argo_status=$(_argo_get_status 2>/dev/null || echo "未知")
    if echo "$argo_status" | grep -q "运行中"; then
        _include_status "Argo 隧道 ($argo_status)" "ok"
    elif echo "$argo_status" | grep -q "未安装"; then
        _include_status "Argo (未安装)" "warn"
    else
        _include_status "Argo ($argo_status)" "warn"
    fi

    # WARP
    local warp_status=$(_warp_get_status 2>/dev/null || echo "未知")
    if echo "$warp_status" | grep -q "运行中"; then
        _include_status "WARP ($warp_status)" "ok"
    elif echo "$warp_status" | grep -q "未安装"; then
        _include_status "WARP (未安装)" "ok"
    else
        _include_status "WARP ($warp_status)" "warn"
    fi

    # 6.5 证书 (v2.2.17: 续期调度 + hook + cert.pem 一致性)
    # 事故背景: 证书续期成功但 cert.pem 没同步 / 续期任务根本没建，
    # 都会在证书到期那一刻让 AnyTLS/Hy2/TUIC 同时握手失败，且日志里看不出原因。
    if declare -f _cert_selfcheck >/dev/null 2>&1; then
        echo -e "${BLUE}── 证书 ──${NC}"
        local _cst="" _cmsg=""
        while IFS=$'\t' read -r _cst _cmsg; do
            [ -z "$_cst" ] && continue
            _include_status "$_cmsg" "$_cst"
        done < <(_cert_selfcheck 2>/dev/null)
        echo ""
    fi

    # 7. 核心版本
    echo -e "${BLUE}── 核心版本 ──${NC}"
    _sb_check_core_update
    echo ""

    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    if [ "$exit_code" -eq 0 ]; then
        echo -e "  ${GREEN}✓ 所有检查通过，系统运行正常${NC}"
    else
        echo -e "  ${YELLOW}○ 部分检查未通过，请参考以上标记处理${NC}"
    fi
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo ""

    return $exit_code
}

# ============================================================
# 独立运行
# ============================================================
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "=== Singbox-Pro singbox 模块 v${SINGBOX_MOD_VERSION} ==="
    echo ""
    echo "系统: $(_get_os_info)"
    echo "Init:  ${INIT_SYSTEM:-未检测}"
    echo "核心版本: v$(_sb_get_version)"
    echo "服务状态: $(_sb_get_status)"
    echo "协议: $(_sb_get_protocols)"
    echo "节点数: $(_sb_get_inbound_count)"
fi
