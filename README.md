# Sing-box Pro

多协议节点部署管理脚本，支持 8 种协议自由组合 + 协议中转 + Argo 隧道 + 端口转发 + WARP 域名分流。

## 支持协议

| 协议 | 特点 |
|:----|:----|
| VLESS Reality Vision | TCP 伪装，无需域名，最稳首选 |
| AnyTLS | 新一代伪装协议 |
| TUIC V5 | QUIC 协议，低延迟 |
| Hysteria2 | UDP 加速，弱网友好 |
| Trojan | TLS 真证书 HTTPS 外形，路径放行（配 acme 真实证书 stealth 最佳） |
| Shadowsocks 2022 | AEAD 轻量协议，兜底/老设备节点 |
| SOCKS5 | 明文带认证，作本地代理 / 中转跳板（不建议直连公网暴露） |
| VLESS-WS（经 Argo 隧道）| WebSocket + TLS，Cloudflare 前置，免直连暴露 |

## 一键安装

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/BradMa1/Singbox-Pro/refs/heads/main/install.sh || wget -qO- https://raw.githubusercontent.com/BradMa1/Singbox-Pro/refs/heads/main/install.sh)"
```

> 上面命令优先用 `curl`，若系统没有 `curl` 会自动回退到 `wget`（仅装了 wget 的精简系统也能一键安装）。

安装器会自动装好 `git` 并 **从 GitHub 克隆完整仓库** 到 `/usr/local/share/singbox-pro`。

后续更新脚本，直接在 `sb` 面板里操作即可：进入主菜单选 **[17] 升级脚本**，它会自动拉取最新代码（优先 `git pull`，无 git 时回退 curl 逐文件下载）并刷新面板，无需退出重进。

> 等价命令：在 shell 里运行 `sb upgrade` 也是同一个升级流程。

如遇Alpine系统无法安装，可先执行以下命令：
```
# 更新仓库索引
apk update

# 安装 bash
apk add bash

# 安装完成后检查版本
bash --version
```

## 管理面板

安装后直接输入 `sb` 进入交互式管理面板，所有操作菜单驱动：

```
  ╔════════════════════════════════════════════════╗
  ║              Singbox-Pro   v2.0.9              ║
  ║              Multi-Protocol Proxy              ║
  ╚════════════════════════════════════════════════╝

  地区: 日本 东京 | racknerd-abc123
  系统: Debian 12 | BBR: bbr | CPU: Intel Xeon E5-2xxx | 内存: 256M/1.0G | 磁盘: 18%
  IPv4: 151.244.134.189  IPV6: 无

  Sing-box v1.13.14 ● 运行中 | Argo ● 运行中 (2隧道) | WARP ○ 未安装 | 节点: 5
  ─────────────────────────────────────────────────
  【节点管理】
    [1] 添加节点                [2] Argo 隧道节点
    [3] 修改节点                [4] 删除节点
    [5] 查看节点链接            [6] 节点分享(订阅+二维码)

  【服务控制】
    [7] 重启服务                [8] 停止服务

  【进阶功能】
    [9] 中转管理                [10] WARP 管理
    [11] 入口 IP/出站           [12] 流媒体 DNS
    [13] 证书管理 (ACME 真实证书)

  【系统维护】
    [14] 更新核心(sing-box)     [15] 卸载脚本(清空配置)
    [16] 健康检查(端口/配置)    [17] 升级脚本(拉取最新)

  ─────────────────────────────────────────────────
    [0] 退出脚本
```

除了交互面板，还支持命令行操作（见下方 [CLI 命令](#cli-命令)），方便脚本化管理和远程诊断。

## CLI 命令

安装后 `sb` 支持以下命令行操作：

| 命令 | 说明 |
|:-----|:------|
| `sb` (无参数) | 启动交互式管理面板 |
| `sb status` | 快速查看运行状态 |
| `sb health` | 深度健康检查（依赖/进程/端口/DNS/系统资源/扩展服务/协议兼容性） |
| `sb validate` | 校验协议/传输/flow 兼容性（捕获 ws+flow 等矛盾配置，重启前自动拦截） |
| `sb restart` | 重启 sing-box 服务 |
| `sb stop` | 停止 sing-box 服务 |
| `sb log` | 查看实时日志 |
| `sb upgrade` | 升级管理脚本到最新版 |
| `sb backup` | 备份当前配置 |
| `sb cert issue <域名> [邮箱]` | 用 acme.sh 签发 Let's Encrypt 真实证书（standalone / DNS 自动识别），为 AnyTLS/TUIC/Hysteria2/VLESS-WS/Trojan 切换真实证书 |
| `sb cert guide` | 查看 Cloudflare DNS-01 设置指引（A 记录 / API Token / Account ID 三步） |
| `sb cert renew [域名]` | 续期证书（不指定域名则全部） |
| `sb cert sync` | 把 `acme/<域名>/` 里的证书同步到 `cert.pem` / `key.pem` 并重启（修「续期成功但节点挂了」） |
| `sb cert fix` | 一键修全：补自动续期任务 + 补 renew hook + 同步证书（换机器/老脚本签的证书用这条） |
| `sb cert list` / `status` | 列出 / 查看已签发证书（含剩余天数与自动续期状态） |
| `sb help` | 显示帮助信息 |

#### 证书 → 真实证书自动切换机制

`sb cert issue <域名>` 成功后，会把该域名持久化到 `${SINGBOX_DIR}/.server_domain`，
并把 acme 签发的真实证书覆盖到 `${SINGBOX_DIR}/cert.pem` / `key.pem`。
此后 `sb links` 生成的以下协议节点会自动用 **域名做 host/sni**，并去掉 `insecure=1` / `allow_insecure=1`：
**AnyTLS / TUIC / Hysteria2 / VLESS-WS / Trojan**。

VLESS-Reality 不依赖这张证书（它走 reality 握手），保持原样。

#### 证书是怎么自动续的（v2.2.17 起）

一条链路，三个环节，任一环断了都会「续期成功但节点全挂」：

```
acme.sh --cron  →  acme/<域名>/fullchain.pem  →  renew hook  →  cert.pem/key.pem  →  重启 sing-box
   ①调度              ②签发                           ③同步                                    ④生效
```

- **① 调度**：优先 `acme-renew.timer`（systemd，每天 03:17），没有 systemd 再退回 crontab。
  最小化镜像常常**没有 cron 守护进程**，`acme.sh --install-cronjob` 会静默失败——这就是香港机潜伏的坑。
- **② 签发**：始终写 `acme/<域名>/`，Trojan 直接引用这里，所以它永远最新。
- **③ 同步**：靠 `--renew-hook`。老版本脚本签的证书没有这个 hook → `cert.pem` 永远停在签发当天。
- **④ 生效**：hook 里带 `systemctl restart sing-box`。

`sb cert fix` 就是把 ①③ 补齐再执行 ④；`sb health`（菜单 [16]）会逐项报这三环的状态。

> **前置条件（签发前必须完成）**：
> 1. 域名已把 **A 记录解析到本机公网 IP**（如 `69.42.222.160`）；
> 2. A 记录必须设为 **DNS only（灰云）**，不要开 Proxied（橙云），否则客户端会解析到 Cloudflare 边缘而非本机；
> 3. 放行 **80 端口**（Let's Encrypt 的 standalone 验证会访问 `http://域名/.well-known/acme-challenge/`）。
>    - 80 端口被占用 / 不便开放时，改用 **DNS 验证模式**：先 `export CF_Token=xxx CF_Account_ID=yyy`（Cloudflare 示例），再 `sb cert issue <域名>`，无需开放 80。
>    - 运行 `sb cert guide` 可查看 Cloudflare 的完整设置步骤（A 记录 / API Token / Account ID）。
>
> **域名解析尚未生效 / 80 不通 / DNS 变量错误** 会导致签发失败并提示，此时所有 TLS 协议仍走自签证书（`insecure=1`，功能正常但客户端会弹安全警告）。

#### 多 VPS 部署规则

每台独立 VPS 需要 **一个独立子域名** 和一次独立签发：
- 例如 HK 机用 `hk.brad.dpdns.org` → `sb cert issue hk.brad.dpdns.org`
- 新增 JP 机则加 `jp.brad.dpdns.org` 指向 JP IP → `sb cert issue jp.brad.dpdns.org`

**不能复用**另一台机的子域名：证书与 IP 都是域名绑定的，复用会导致客户端解析错 / 证书名不匹配。

Cloudflare 凭证通过环境变量 `export CF_Token=xxx CF_Account_ID=yyy` 注入，**脚本/仓库不保存任何 token**；
多人使用时各人应使用自己的 Cloudflare zone 与 token。

### sb health 输出示例

```
══════════════════════════════════════════
       Singbox-Pro 深度健康检查
══════════════════════════════════════════

── 核心依赖 ──
  ✓ jq (jq-1.7.1)
  ✓ curl (curl 8.4.0)
  ✓ openssl (OpenSSL 3.1.4)

── sing-box ──
  ✓ 二进制文件 (/usr/local/bin/sing-box v1.13.14)
  ✓ 配置文件 (config.json 语法正确)
  ✓ 服务状态 (运行中)

── 端口监听 ──
  共 3 个节点:
    ✓ vless:44314 (监听正常)

── DNS 解析 ──
    ✓ google.com (解析正常)
  ✓ DNS 整体状况

── 系统资源 ──
  ✓ 内存使用 (128M / 1024M)
  ✓ 磁盘使用率 (18%)

── 扩展服务 ──
  ✓ Argo 隧道 (运行中)
  ✓ WARP (未安装)

══════════════════════════════════════════
  ✓ 所有检查通过，系统运行正常
══════════════════════════════════════════
```

## 添加节点（菜单 1）

多协议自由组合，支持批量添加，安装时可选节点名称前缀。

```
1) VLESS Reality   2) AnyTLS   3) TUIC V5   4) Hysteria2
5) Trojan          6) Shadowsocks 2022   7) SOCKS5
```

> 直连节点默认 4 种协议（Reality/AnyTLS/TUIC/Hy2）。**Trojan** 主打真证书 HTTPS 外形，建议先用 `sb cert issue <域名>` 签发 acme 真实证书以获得最佳 stealth；**Shadowsocks 2022** 轻量兜底；**SOCKS5** 仅作本地代理 / 中转跳板，不建议直连公网。
>
> WebSocket（VLESS-WS）不在此菜单，仅通过 **Argo 隧道（菜单 2）** 经 Cloudflare 前置暴露——直连 WS 在部分带 L7 前端的 VPS / 网络出口会被按特征拦截，故默认不提供直连 WS 入口。


## Argo 隧道节点（菜单 2）

通过 Cloudflare Tunnel 将节点暴露到公网，无需独立 IP 或开放端口。

| 模式 | 说明 |
|:-----|:-----|
| 临时隧道 | 免费，随机 `*.trycloudflare.com` 域名 |
| 固定隧道 | 需要 Cloudflare Token + 自定义域名，更稳定 |

子菜单: 创建 VLESS-WS/VMess-WS + Argo、查看/删除节点、重启隧道、查看日志。

> Argo 隧道由 systemd 托管（`argo-tunnel@<端口>` / `argo-fixed@<端口>`，`Restart=always`），VPS 重启后自动恢复，无需看门狗。

## 查看节点链接 / 订阅（菜单 3）

自动生成所有已启用协议的分享链接并打印到屏幕（不会写入文件）。同时提供三种订阅格式，复制即可导入客户端：

- **通用订阅**：每行一个 URI 的 base64（v2rayN / 小火箭老式订阅）
- **Clash Meta 订阅**（`data:text/yaml;base64,...`）：含 proxies + 自动选择/手动选择分组 + 基础分流规则，适配 Clash Verge / Mihomo / OpenClash / 小火箭
- **Sing-box 订阅**（`data:application/json;base64,...`）：官方客户端（SFA / SFI / SFW）可直接订阅的完整配置

> 三种订阅均为本地生成、零第三方托管。若客户端仅接受 http(s) 订阅，可把 YAML / JSON 内容保存为文件后本地导入。

## 删除 / 修改节点（菜单 4/5）

按编号删除或修改单个节点（端口、UUID 等），自动重启服务生效。

---

## 中转管理（菜单 8）

支持两套中转方案。

### 方案一：线路机安装脚本

在落地机上生成安装脚本 → 复制到中转机一键执行。

```
客户端 → 中转机(VLESS Reality) → 落地机(VLESS Reality) → 外网
```

### 方案二：Token 全协议中转

落地机生成 Token → 中转机导入。支持所有已部署协议。

| 落地协议 | 支持 |
|:---------|:----|
| VLESS Reality | ✅ |
| TUIC V5 | ✅ |
| Hysteria2 | ✅ |
| AnyTLS | ✅ |
| Shadowsocks | ✅ |
| VMess WS | ✅ |

中转入口协议可选 VLESS Reality / Hysteria2 / TUIC / AnyTLS。VLESS Reality 入口的 outbound 会自动注入 `utls` 指纹和落地机 `public_key`。

---

## WARP 管理（菜单 9）

一键安装 WARP SOCKS5 代理 + 自动域名分流。

| 功能 | 说明 |
|:-----|:-----|
| [1] 安装 WARP | 下载安装 warp-plus |
| [2] 启动 WARP | 启动 SOCKS5 代理 (40000 端口) |
| [3] 停止 WARP | 停止 SOCKS5 代理 |
| [4] 添加到 sing-box | 加入 proxy 选择器 + 配置域名路由 |
| [5] 卸载 WARP | 清理 WARP 及分流规则 |

### 域名分流管理

| [6] 查看列表 | 显示当前所有分流域名 |
| [7] 添加域名 | 支持空格分隔多个域名 |
| [8] 删除域名 | 按编号删除自定义域名 |
| [9] 重置列表 | 恢复默认 AI 域名列表 |

**默认分流域名**: `openai.com` `chat.openai.com` `api.openai.com` `claude.ai` `api.claude.ai` `anthropic.ai` `gemini.google.com` `bard.google.com` `copilot.microsoft.com`

- 路由规则：通过 `warp-domain-rule` outbound 将匹配域名导向 WARP SOCKS5
- DNS 规则：通过 `dns-warp` 服务器走 WARP 加密通道解析，防 DNS 泄漏

---

## IPv6 优化（菜单 10）

让 sing-box 出站连接优先使用 IPv6，有助于解锁流媒体。

| 选项 | 说明 |
|:-----|:-----|
| [1] 启用 IPv6 优先 | DNS 策略切换为 `prefer_ipv6`，DNS 服务器改用 IPv6 地址 |
| [2] 恢复 IPv4 优先 | 恢复默认配置 |

启用后 DNS 变更：

| DNS 角色 | 默认 (IPv4) | IPv6 模式 |
|:---------|:-----------|:----------|
| 国内解析 | `223.5.5.5`（阿里） | `2400:3200::1`（阿里 IPv6） |
| 国外解析 | `8.8.8.8`（Google） | `2001:4860:4860::8888`（Google IPv6） |

前提：VPS 必须有公网 IPv6 地址。

---

## 流媒体 DNS 解锁（菜单 11）

设置专用 DNS 让 Netflix、Disney+ 等流媒体域名走指定解析，绕开机房 IP 封杀。

| 选项 | 说明 |
|:-----|:-----|
| [1] 设置流媒体 DNS | 输入 DNS 地址（如 `151.243.229.229`） |
| [2] 移除流媒体 DNS | 恢复默认 DNS 解析 |

**覆盖域名**: Netflix, Disney+, HBO Max, Hulu, Prime Video, YouTube, Spotify, TikTok, DAZN, Paramount+, Peacock, Apple TV+

原理：只对流媒体域名使用该 DNS，其他域名不受影响。

---

## 入口 IP 与出站优先级（菜单 11 · NAT / WARP / IPv4 被封必看）

菜单 11 做两件互不相干的事，名字里只写 IPv6 容易让人找不到入口设置，所以 v2.2.10 起改名为「入口 IP/出站」：

| 分组 | 管什么 | 什么时候动 |
|:-----|:-------|:-----------|
| **入口** [1][2][3] | 节点链接里的「服务器地址」，客户端连的就是它 | 节点全 `-1`、IPv4 被封、IPv6 换线路 |
| **出站** [4][5] | 服务端访问网站时 v4/v6 的 DNS 优先级 | 解锁流媒体 |

**症状**：节点生成完，客户端测速全部 `-1` / 超时，但 `ss -tlnp` 显示端口明明在监听。

**原因**：NAT LXC 容器、或宿主机已接管 WARP 出站的机器，脚本自动探测到的公网 IP 是**出口 IP**（典型是 Cloudflare 段 `104.16-104.31.x` / `2a09:bac1:`），跟服务商面板分配的**入口 IP / 端口映射 IP** 不是同一个。把出口 IP 写进分享链接，客户端当然连不进来。

| 选项 | 说明 |
|:-----|:-----|
| [1] 设置/修改入口 IP | 持久化写入 `/usr/local/etc/sing-box/.server_ip`，之后生成的节点/订阅都用它 |
| [2] 清除入口 IP | 删除该文件，恢复自动探测 |
| [3] 一键切换 IPv6 入口 | **IPv4 被封 / 延迟高得离谱时用**，自动自检并切换（见下节） |
| [4] 出站启用 IPv6 优先 | 只影响服务端访问网站，与客户端怎么连进来无关 |
| [5] 出站恢复 IPv4 优先 | 恢复默认 |

**怎么判断中招**：

```bash
ip -4 addr show | grep inet      # 网卡是 10.x / 172.16-31.x / 192.168.x → 无公网网卡 IP
curl -4 ip.sb                    # 探测结果是 104.16-104.31.x 等 → 是 WARP 出口，不是入口
```

两者同时成立就是中招了，去服务商面板找这台实例的真实入口 IP（端口映射 IP）填进菜单 11 → [1]。

> 探测到 WARP 出口段时，脚本会在状态栏和生成节点时自动告警（不阻断流程，少数地区入口确实在 WARP 段内）。
> 也可用环境变量临时覆盖：`export SERVER_IP_OVERRIDE=1.2.3.4 && sb`

### 选项 [3]：改用 IPv6 入口（IPv4 链路被封的绕行方案）

**适用症状**：节点本来是通的，某天开始全部超时；或延迟突然从几十 ms 涨到几百上千 ms（客户端到 VPS 的 IPv4 被封锁 / 绕路，国内家宽尤其常见）。

> ⚠️ 菜单 11 里 [4][5]（出站）改的是*服务端访问网站*时优先用 IPv6 的 **DNS 解析顺序**，跟客户端用什么地址连进来**没有任何关系**；要换入口地址用同菜单的 [1][2][3]（入口）。

选 [3] 会先跑一轮自检，四项全绿才允许切换：

| 检查项 | 为什么重要 |
|:-------|:-----------|
| 网卡公网 IPv6 | `fd`/`fc` 开头是内网 ULA，`fe80` 是链路本地，都不能入站 |
| 出站 IPv6 与网卡一致 | 不一致说明出站走了隧道，那个地址不是本机入口 |
| 入站 `listen` 为 `::` | 写了 `0.0.0.0` 的 inbound 收不到 IPv6 连接 |
| ip6tables / ufw 放行 | 很多 VPS 只配了 IPv4 防火墙，IPv6 端口被默认策略挡掉（本脚本只提示，不自动改规则） |

自检通过后写入 `.server_ip`，然后去菜单 **[5] 查看节点链接** 重新导入客户端即可（链接里会自动带方括号 `[2001:db8::1]:50001`）。

**前置条件**：客户端本机也要有 IPv6，本地跑一下确认：

```bash
curl -6 ip.sb      # 有输出才能用 IPv6 节点
```

**实测效果**：香港机 IPv4 延迟 500~1100ms（绕路），换 IPv6 入口后降到 73~96ms。

> 建议保留原来的 IPv4 节点做备用，两边对照哪个稳用哪个。

---

## 端口转发（中转菜单 6）

基于 iptables DNAT 的内核级端口转发，支持 TCP/UDP/双栈。

- 添加规则时自动持久化（systemd/Alpine local.d），重启不丢失
- 支持查看和按端口删除规则

---

## 文件结构

### 服务端（安装后）

```
/usr/local/etc/sing-box/
├── config.json          # 主配置（含 dns / route / ntp）
├── metadata.json        # 节点元数据（含 Reality public_key 等）
├── certs/               # 自签证书
├── pf.json              # 端口转发规则
├── relay.json           # 中转路由元数据
├── argo/                # Argo 固定隧道 Token（权限 600）
├── argo_metadata.json   # Argo 隧道元数据
├── warp-meta.json       # WARP 域名分流元数据
├── .ipv6_dns_enabled    # IPv6 DNS 状态标记
├── .server_ip           # 入口 IP 覆盖（菜单 11 写入）
├── .streaming_dns       # 流媒体 DNS 地址缓存
├── .server_info         # VPS 状态面板缓存（60 分钟有效）
└── .backup.*/           # sb upgrade 自动备份目录
```

> sing-box 本体、Argo（cloudflared）、WARP（warp-plus）的可执行文件均安装在 `/usr/local/bin/`。

### 运行时

```
/var/log/sing-box.log                       # sing-box 运行日志
journalctl -u argo-tunnel@<端口>            # Argo 临时隧道日志（systemd）
journalctl -u argo-fixed@<端口>             # Argo 固定隧道日志（systemd）
journalctl -u warp-plus                     # WARP 日志（systemd）
```

### 系统配置

```
/etc/systemd/system/sing-box.service        # sing-box 服务（Restart=on-failure）
/etc/systemd/system/argo-tunnel@.service    # Argo 临时隧道模板（Restart=always）
/etc/systemd/system/argo-fixed@.service     # Argo 固定隧道模板（Restart=always）
/etc/systemd/system/warp-plus.service       # WARP 服务（Restart=always）
/etc/logrotate.d/sing-box                   # 日志轮转（保留 7 天，自动压缩）
```

### 项目源文件

```
singbox-pro/
├── sb.sh              # 主入口（CLI 命令 + 面板启动）
├── install.sh         # 一键安装脚本
├── README.md          # 本文件
├── lib/
│   ├── core.sh        # 核心工具（颜色/网络/JSON/版本号 SSOT）
│   ├── singbox.sh     # sing-box 安装/配置/健康检查/升级
│   ├── protocols.sh   # 5 种协议生成/URI/删除
│   ├── argo.sh        # Argo 隧道管理
│   ├── warp.sh        # WARP 安装 & 域名分流
│   ├── relay.sh       # 中转 & 端口转发
│   └── ui.sh          # 交互面板界面
```

## 系统要求

- OS: Debian 11+ / Ubuntu 20+ / CentOS 7+ / Alpine / Fedora
- 架构: x86_64 / aarch64
- 权限: root

## 国内加速

```bash
export GH_MIRROR="https://ghproxy.com/"
bash -c "$(curl -fsSL https://raw.githubusercontent.com/BradMa1/Singbox-Pro/refs/heads/main/install.sh || wget -qO- https://raw.githubusercontent.com/BradMa1/Singbox-Pro/refs/heads/main/install.sh)"
```

> `GH_MIRROR` 会作为 GitHub 镜像前缀使用（默认值 `https://ghproxy.net/`），可替换为任意可用镜像。该变量同时作用于安装脚本与各模块的下载回退逻辑。

## 注意事项

- VLESS Reality outbound 自动配置 `utls: chrome` 指纹（sing-box 要求）
- 中转 Token 生成时自动读取落地机 metadata.json 获取 `public_key`
- VMess WebSocket 使用服务端自签证书。**同时输出两种分享格式**：① 完整 Xray 配置 JSON（用 `pinnedPeerCertificateChainSha256` 证书固定，`allowInsecure: false`，无需跳过证书验证，Xray 8/1 禁用 allowInsecure 后仍可连），粘贴到 v2rayN / v2rayNG / NekoBox「从剪贴板导入」；② 标准 `vmess://base64` 链接（含 `tls` 字段，无法携带指纹），可导入**小火箭 / 通用客户端**，小火箭需保留「跳过证书验证」（它非 Xray，8/1 不受影响）。Clash 系（FlClash/Stash）对自签证书使用 `skip-cert-verify: true`
- AnyTLS / Hysteria2 使用服务端自签证书，URI 用 `insecure=1` 跳过验证（`insecure` 是 sing-box 与 mihomo/小火箭都认的字段，两系通用）。**TUIC 链接不携带任何证书跳过参数**（原因见下条），证书验证交给客户端自身开关（v2rayN「跳过证书验证」+ 小火箭「允许不安全」，用户均已开启）。`pinned_cert_sha256` 字段因 sing-box / Xray 两系语义分裂（公钥哈希 vs 证书哈希）且在 v2rayN 等客户端解析时语义不确定，已弃用，避免连不通。纯 Xray 客户端请改用 VLESS-Reality（免验证）/ VMess（证书哈希固定），不要依赖 insecure
- **v2rayN 必须将节点的「配置项」下拉框选为 `sing_box`**（选 `xray` 或留空都会连不通）。原因：v2rayN 内置 Xray 不支持 AnyTLS 出站；切到 sing_box 内核处理这些协议即正常。**VLESS-Reality 节点无此限制**（任何内核都支持）
- **TUIC v5 分享链接已含 `version=5`，但绝对不能带 `allow_insecure=1`**：`allow_insecure` 是 **sing-box 内核 TUIC 专属字段**（`tls.insecure`），而 mihomo / 小火箭的 TUIC 结构体只有 `skip-cert-verify`、**根本没有 `allow_insecure`**。该非标准参数会干扰小火箭对 TUIC 版本的解析，导致导入后默认回退 **v4**（实际应为 v5）而连不通——这正是「导入小火箭显示 v4、手动改 v5 才通」的根因。故 TUIC 链接保持标准 v5 格式（`version=5&congestion_control=bbr&udp_relay_mode=native&alpn=h3`），证书跳过由客户端开关负责。anytls / hy2 用 `insecure=1` 不受影响（小火箭认该字段）
- **Argo 隧道仅支持 VLESS-WS**：Cloudflare Tunnel（cloudflared）只代理 HTTP/HTTPS（七层），因此 Argo 节点功能限定为 VLESS-WS。TUIC / Hysteria2 / VLESS-Reality / VMess 是裸 TCP/UDP 协议，无法通过 Argo 暴露（CF 侧显示隧道活跃但流量不通），这类节点请走直连或真实 IP
- **已运行的 Argo 隧道在升级/改配置后需手动重启**：`systemctl daemon-reload && systemctl restart argo-tunnel@<端口>`（或 `argo-fixed@<端口>`），否则仍使用旧 unit 的 `localhost` origin
- **固定隧道必须在 Cloudflare Dashboard 配置 Public Hostname Service**：固定(named)隧道的 ingress 路由由云端控制，脚本无法设置。添加固定隧道后，需到 Dashboard 把对应域名的 Service 设为 `http://127.0.0.1:<端口>`（明文 http、非 localhost），否则小火箭等客户端会超时（CF 侧隧道显示活跃但流量不通）
- **v2.0.6 升级后需重启 argo-fixed@ 隧道**：v2.0.6 移除了固定隧道 unit 里无效的 `--url` 死参数。新部署会自动生效；**已有固定隧道的用户需手动执行 `systemctl daemon-reload && systemctl restart argo-fixed@<端口>`** 让当前 cloudflared 进程采用新 unit（仅清理，启动方式与之前等价，无功能影响）
- WARP 域名分流通过 DNS 规则确保 AI 域名走 WARP 通道解析
- `sb upgrade` 自动备份当前版本到 `.backup.时间戳/`，升级失败自动回滚
- 安装脚本自动配置 logrotate 日志轮转（Logrotate 未安装时跳过）
- **协议/传输/flow 兼容性自动校验（v2.1.9）**：`ws / tuic / hysteria2 / anytls / vmess` 等协议**绝不能带 `flow`**；`vless` 带 `flow`（xtls-rprx-vision）必须 `tls.reality.enabled=true` 且传输为 TCP（ws/grpc 不支持 vision）。脚本在「添加节点」「重启前」「`sb validate`」「`sb health`」四处自动校验，命中矛盾配置即阻止写入/重启（sing-box 自身能启动这类矛盾配置但客户端必连不通）。手动排查：`sb validate`，或 `jq '.inbounds[] | select(.users[].flow != null)' /usr/local/etc/sing-box/config.json`

---

## 更新日志

### v2.2.18 (2026-12-03)
**修 Alpine/musl 系统下载 glibc 核心 → sing-box 段错误**

- **根因**：sing-box 官方 release 分 glibc / musl 两种包（`linux-amd64.tar.gz` 是 glibc 版，
  `linux-amd64-musl.tar.gz` 才是 musl 版）。旧脚本对 Alpine 的判断有缺陷：
  - `install.sh` 用 `[ "$OS" == "alpine" ]`，但 `OS` 变量依赖 `_step_deps` 的副作用、且可能被覆盖 → 首次安装永远下成 glibc 版；
  - `singbox.sh` 用 `[ -f /etc/alpine-release ]`，只认 Alpine 文件，其他 musl 发行版（Void/VyOS/某些容器）会漏判。
- **表现**：Alpine 容器上 `sing-box version` / `check` 直接 `Segmentation fault`（退出码 139），
  `ldd` 报 `Not a valid dynamic program`（glibc 二进制跑在 musl 加载器上）。
- **修法**：新增 `_is_musl()`（SSOT，`lib/core.sh`），按「动态加载器 `/lib/ld-musl-*.so.1` → `ldd --version` 输出含 musl → `/etc/alpine-release`」三级探测，
  可靠且不依赖 `/etc/os-release`；`install.sh` / `singbox.sh` 下载核心时统一改用 `_is_musl()` 判断，
  命中就下 `-musl` 包。`install.sh` 补了 `_is_musl` 兜底定义（curl 管道首次安装、core 未下载场景）。
- 自测 62 项全过（新增 `_is_musl` 用例：glibc/macOS 环境不得误判为 musl）。

### v2.2.17 (2026-11-12)
**修「证书到期当天，AnyTLS/Hy2/TUIC 同时连不上」：续期成功了，但没有落到 cert.pem**

- **事故现场**（RN 实测）：`config.json` 里 3 个 TLS inbound 都引用 `${SINGBOX_DIR}/cert.pem`，
  而 acme.sh 续期只写 `${SINGBOX_DIR}/acme/<域名>/`，两者靠 renew hook 同步。
  那张 `cert.pem` 是 8 月老版本脚本签的，**conf 里 `Le_RenewHook` / `Le_ReloadCmd` 都是空**
  → 10-28 自动续期成功、trojan（直接引用 acme 路径）一直正常，
  但 `cert.pem` 停在旧证书，11-11 23:59 一过，三个协议同时握手失败。
  客户端只会报 TLS 错误，服务器端口全在监听，极难定位。
- **第二个更隐蔽的坑（香港机实测）**：最小化镜像**没有 cron 守护进程**，
  acme.sh 的 `--install-cronjob` 静默失败 → 自动续期任务从未存在，
  证书到期后一切 TLS 协议静默失效，任何日志都不报错。
- **新增 `_cert_ensure_renew_schedule()`**：续期调度三态检测（cron / systemd timer / none）；
  没有就装 `acme-renew.timer`（每天 03:17，`Persistent=true`），不依赖 cron 包；
  装不上再回退 `acme.sh --install-cronjob`。签发和手动续期结束时都会自动调用。
- **新增 `_cert_ensure_hook()`**：幂等重注册 `--install-cert --renew-hook`
  （ECC 目录 `<域名>_ecc/` 会自动加 `--ecc` 重试），用来给**老脚本签的证书**补 hook。
- **新增 `sb cert sync`**：把 acme 证书同步到 `cert.pem/key.pem` 并重启，修「续了没生效」。
- **新增 `sb cert fix`**（菜单 [13] → [4]）：补调度 + 补 hook + 同步证书，一条命令修全。
- **健康检查（菜单 [16]）新增「证书」段**：每个域名报剩余天数（<15 天黄、过期红）、
  `cert.pem` 与 acme 证书的 serial 是否一致、renew hook 是否注册。
  之前这三样坏了，`sb health` 全绿——这是本次事故能潜伏 3 个月的原因。
- **`sb cert status`** 增加自动续期状态提示；`sb cert list` 增加 `[剩 N 天]` / `[已过期]` 标记。
- **顺手修掉一个一直没生效的功能**：网卡 IPv4 探测里的 `grep -v 'lo'` 想排掉回环，
  但正常地址行都带 `scope global`，`global` 里含 `lo` → **整行被一起过滤**，
  `_get_public_ip()` 的「网卡优先、避免被 WARP 出口劫持」从来没起作用，每次都退到 API 探测。
  改为按接口名整词跳过（`lo|docker|br-|veth|wgcf|...`），与 IPv6 那套逻辑统一。
  真机验证：RN 上旧写法输出空、rc=1，新写法正确取到 `64.188.27.28` 并跳过 4 个 docker 网桥。
- `tools/selftest.sh` 新增 10 项（剩余天数 / 调度三态 / `_ecc` 布局 / 自检输出格式 /
  hook 缺失识别 / `sb cert fix` 路径 / 网卡 IP 取出 / docker 网桥跳过等），共 **51 项**。

### v2.2.16 (2026-11-08)
**修「Token 有效、插件也装上了，签发仍失败」：账号邮箱撞上 Let's Encrypt 保留域名**

- **根因**：脚本把出厂默认邮箱 `admin@example.com` 透传给 acme.sh（`--accountemail`），而 `example.com` 是 RFC 2606 保留域名，LE 在**注册账号**这一步就 400：
  `invalidContact: contact email has forbidden domain "example.com"`。
  所以现象很迷惑——`Token 有效`、`Token 可管理 Zone`、`已补装 DNS 插件` 全绿，最后一句 `DNS 模式签发失败`。
- **默认邮箱改为 `acme@<签发域名>`**（`_cert_default_email`）：域名是用户自己的，能过校验，也不需要真能收信。
  可用环境变量 `CERT_EMAIL=you@xx.com` 或交互输入换成真实邮箱（用来收到期提醒）。
- **`--accountemail` 从 `--issue` 参数里删掉**：该参数对 `--issue` 不生效，反而会被当成账号邮箱去注册。
  改为签发前显式 `_cert_acme_register()`（`--register-account --server letsencrypt -m` + 一次 `--update-account`，幂等）。
- **自愈重试**：若输出里是 `invalidContact` / `forbidden domain`（老账号还绑着 example.com），自动换邮箱重注册并重试一次；失败提示也从「Token 无权限」改成「换邮箱重试」这一条准确原因。
- **顺带修 pipefail 隐患**：判断「Skipping（已签发跳过）」原来用 `echo | grep -qiE`，`grep -q` 提前退出会让 echo 收 SIGPIPE，把幂等路径误判成失败。改为 `case` 匹配（`_cert_out_reuse`）。
- `tools/selftest.sh` 新增 6 项（默认邮箱推导 / 输出判定 / 端到端「被拒→换邮箱→重试成功」并校验不再带 `--accountemail`），共 **41 项**。
- 界面文案：域名示例从 `hk.example.com` 改成 `hk.yourdomain.com`，避免用户照抄 `example.com`。

### v2.2.15 (2026-11-08)
**修「填了 Token 却说无法确定插件」+ 单文件安装缺 dnsapi + 默认 CA 换 Let's Encrypt**

- **根因一：`env | grep -q` 在 `pipefail` 下的 SIGPIPE**。刚 `export CF_Token` 完，`env` 还在往管道写、`grep -q` 一命中就退出 → `env` 收到 SIGPIPE（141）→ pipefail 让整条管道返回非 0 → 判定"没有凭证" → 报「检测到 DNS API 变量但无法确定插件」。改为新增 `_cert_dns_plugin()`，直接用 `${CF_Token:-}` 等变量判断，无子进程、无管道、也不怕 `set -u`。
- **根因二：单文件安装的 acme.sh 不含 `dnsapi/` 目录**。修好识别后仍会卡在 `Cannot find DNS API hook for: dns_cf`。新增 `_cert_ensure_dns_plugin()`，按需只补一个几 KB 的插件文件（同一套 9 个镜像），并顺带把 `ACME_HOME` 对齐到二进制的实际位置（插件、`<域名>/` 证书都在它旁边）。
- **默认 CA 从 ZeroSSL 换成 Let's Encrypt**。acme.sh 出厂是 ZeroSSL，必须注册账号绑邮箱（EAB），而本脚本默认邮箱是 `admin@example.com`，到那步必被拒（`Please update your account with an email address first`）。LE 不需要 EAB。
- **新增 Cloudflare 预检** `_cert_cf_preflight()`：先 `user/tokens/verify` 验 Token 是否有效，再逐级查 Zone 归属。原来这三种完全不同的原因都只报一句 `invalid domain`：Token 失效 / Token 没勾 `Zone:DNS:Edit` / Token 限制在别的域名。
- Token 提示更正：带 `cfut_` 前缀是新版 CF Token 的正常格式；只有 32 位纯十六进制才是 Account ID。另加长度下限校验。
- `tools/selftest.sh` 新增 2 项（有 `CF_Token` 必须识别为 `dns_cf`／无凭证必须为空），共 **35 项**。

### v2.2.14 (2026-11-08)
**修「正在安装 → 直接失败」的真正原因：错信了安装器的退出码**

- **根因**：`get.acme.sh` 下载归档包失败时只 `echo "Install error / 中国大陆用户请参考 …"`，**没有 `exit 1`**，脚本退出码仍是 0。旧代码据此 `ok=1`，后面 4 档回退全部被 `if [ $ok -ne 1 ]` 跳过 —— 所以界面上「正在安装」的下一行就是「安装失败」，中间连一条 `[注意]` 都没有，日志里也只有那句 Install error。
- **改判据**：不再看退出码，只认「磁盘上有没有可执行且能 `--version` 的 acme.sh」。每一档结束都重新探测一次。
- **重排回退顺序**：单文件直取提到第 1 位（acme.sh 本就是独立脚本，不需要安装器也不需要 github 归档包，9 个镜像：jsDelivr ×4 / gitmirror / ghfast / gh-proxy / ghproxy / raw），官方安装器排第 2、镜像安装器第 3、git clone 收尾。
- **单文件校验换掉脆弱写法**：原来用 `head -1 | grep -q '^#!'`，在 `pipefail` 下 `grep -q` 提前退出会让 `head` 收到 SIGPIPE、整条管道返回非零，好文件也会被判成坏文件。改成按体积（≥50KB）+ 落地后 `--version` 实跑验证。
- **失败不再一句话交代**：打印机型化的分档诊断表（每个镜像/每个安装器各一行，带 curl 原始报错），并给出 `curl -sI https://cdn.jsdelivr.net` 自检命令和手动安装单行命令。
- `--install` 只在首次落盘后补跑一次（注册 90 天续期 cron），失败不影响使用，也不会再覆盖诊断日志。
- `tools/selftest.sh` 新增第 5 组 3 项：「安装器假成功必须判失败」「诊断表要记原因」「已装则直接返回 0」，共 33 项。

### v2.2.13 (2026-11-08)
**修复 acme.sh「明明装上了却报安装失败」+ 新增镜像直取**

- **根因一：只认 `$HOME/.acme.sh/acme.sh` 一个位置**。安装器实际会落到 `/home/xxx/.acme.sh`（`sudo` 没带 `-H`）、`/usr/local/bin/acme.sh`（包管理器版）等地，脚本却只看 `$HOME`，于是打完「[信息] 正在安装」后直接跳到「[错误] 安装失败」，中间一条提示都没有。新增 `_cert_find_acme()`，依次检查 `$ACME_BIN`、`$HOME/.acme.sh`、`/root/.acme.sh`、`/usr/local/bin`、`/usr/bin`、`command -v acme.sh`，命中即回填 `ACME_BIN`。
- **根因二：安装器要拉 github 归档包**。NAT / 纯 IPv6 / 出口绕路的机器上 `master.tar.gz` 最容易超时。新增「单文件直取」一档：acme.sh 本身就是独立脚本，直接从 jsDelivr / fastly / ghfast.top / gh-proxy 下载 300KB 文本落到 `~/.acme.sh/acme.sh`，再补跑 `--install` 注册续期 cron。实测 jsDelivr 与 fastly 均返回 200 / 304KB。
- **失败时不再无声**：除了保留每一档的 `[注意]`，最后会打印安装日志末尾三行，并直接给出可复制的单行手动安装命令。
- 证书状态页（`[2]`）也改用同一套探测，不再因为路径不同而显示「未安装」。

### v2.2.12 (2026-11-08)
**无 IPv6 的机器不再列出用不了的选项**

- 当 `网卡 IPv6 = 无` 时，在【功能】列表顶部加一行提示：`⚠ 这台检测不到公网 IPv6：[3] 用不了，[4] 没有意义`。
  起因是 RackNerd 这类纯 IPv4 机器上，`[3]` 按下去必然自检失败、`[4]` 开了也没有实际出口，用户只能靠试才知道。
- 只有真的检测不到 v6 才显示，有原生 v6 的机器（如香港 `2a0e:97c0:3f0:1::175b`）列表保持原样。

### v2.2.11 (2026-11-08)
**菜单 `[11]` 说明区改写：面向第一次用的人**

- **说明区从 4 行扩到 20 行**，按「是什么 → 按现象选哪个键」组织，不再是术语堆叠：
  - 先画一条方向线 `你的电脑 ──[入口]──> 这台机器 ──[出口]──> 网站`，一句话说清入口管「连不连得上」、出口管「网站看到谁」。
  - 入口三档症状：从没通过 → `[1]`；本来能通突然挂 → `[3]`；改坏了想回默认 → `[2]`。
  - 出口两档症状：解锁失败/某站打不开 → `[4]`；开了更慢 → `[5]`，并明确「节点全 -1 时不要动 [4][5]」。
- **NAT 提示讲人话**：不只说「NAT 机器」，补一句「服务商把公网 IP 分给多台机共用，只转给你一段端口」，并指出「现在的入口是从出口探测猜的，可能和面板给的对不上」。
- **「现状」标题加注「看不懂可以跳过，不影响操作」**，降低新手的阅读压力——这一块只是诊断数据，不按也能用。

### v2.2.10 (2026-11-08)
**菜单信息分层：功能只放选项，注释单独成段**

- **菜单改名**：`[11] IPv6 管理` → **`[11] 入口 IP/出站`**（子菜单标题 `入口 IP 与出站优先级`）。原名字只写了 IPv6，但里面 60% 是「入口地址设置」（NAT / IPv4 被封时改服务器地址），导致要找入口的人根本不知道点哪里。
- **重排 `[11]`：现状 / 功能 / 说明 三段分离**。原来「症状索引」和「入口/出站操作」穿插在三处，选项被注释包着，看不出到底有几个可选项、按哪个键。现在：
  - `── 现状 ──` 只放数据（入口地址 / 网卡 v4+出口探测 / 网卡 v6 / 出站优先）
  - `── 功能（共 5 项）──` 只放编号选项，**编号连续**，明确标出总数
  - `── 说明 ──` 只放概念解释与「从来没通 / 突然断」的症状指引，并明确「这里不需要按任何键」
  - NAT / 内网提示从「现状」移到「说明」，现状区回到纯数据。
- **选项重编号为显示顺序**：`[1]` 设/改入口 IP、`[2]` 清除入口、`[3]` 一键切 IPv6 入口、`[4]` 出站 IPv6 优先、`[5]` 出站 IPv4 优先（原来入口是 3/4/5、出站在前，编号跳跃）。所有交叉引用（状态栏、`core.sh` 告警、README）同步更新为 `[11] → [1]`。
- **主菜单【系统维护】右列对齐**：该区块原来单独用 34 宽 hardcode，右列比上面三块右移 11 列，看着像错位；改为与【节点管理】【服务控制】【进阶功能】统一到显示列 32，文案精简为 `更新核心(sing-box)` / `卸载脚本(清空配置)` / `健康检查(端口/配置)` / `升级脚本(拉取最新)`。
- **README 界面预览更新**：原样图还停在 15 项旧编号（`[10] IPv6 优化`），已换成当前 17 项真实菜单。

### v2.2.9 (2026-11-08)
**NAT 入口判定加固 + 静态检查 + 冒烟测试**

- **弃用 `grep -oP`（Alpine 上的隐形雷）**：`_get_public_ip` 取网卡 IPv4 原来用 `grep -oP 'inet \K[\d.]+'`，BusyBox / BSD grep 不支持 `-P`，在 Alpine 上会**静默返回空** → 退回 API 探测 → NAT 机器于是拿到「出口 IP」当入口，节点全部 -1。改用 `awk '{print $2}' | cut -d/ -f1`，GNU / BusyBox / BSD 都能跑。菜单 11 里的同一段也一起换了。
- **新增 `_is_private_ip`**：覆盖 RFC1918、`100.64.0.0/10`（运营商级 NAT，部分 NAT VPS 网卡就在这个段）、`169.254/16`、IPv6 ULA(`fc00::/7`) 与链路本地(`fe80::/10`)。
- **NAT 机器主动告警**：网卡是内网地址、入口地址取自出口探测时，明确提示「出口 ≠ 入口，连不上就去菜单 `11 → [3]` 填面板给的入口 IP / 域名」；探测到内网/CGNAT 地址、或完全不达时也有对应提示。之前这种情况是静默生成一条必然连不通的链接。
- **状态栏红字提示**：入口地址是内网/CGNAT 时，主菜单顶部直接标红并给出按键指引。
- **修 `sni` 空值隐患**：`_proto_vless_ws_uri` 里 `local ... sni="${4:-$server_ip}"` 与 `server_ip` 写在同一个 `local` 语句里——`local` 的参数在赋值前就已展开，省略第 4 个参数时 SNI 取到的是外层旧值（通常为空），生成的节点连不上。已拆成两行赋值。
- **可选参数补默认值**：Reality / VLESS-WS / VMess 链接生成函数的第 5–8 位参数改为 `${N:-}`，`set -u` 下少传参数不再直接闪退。
- **修顶层 `local`**：`protocols.sh` 独立运行分支在函数外用了 `local`，会打印 `local: can only be used in a function`；已去掉。
- **新增 `tools/selftest.sh`（28 项）**：用假 `ip`/`curl`/`timeout` 在临时目录里跑，不碰真机配置。覆盖语法检查、内网/CGNAT 判定、入口 IP 探测四条路径、`set -e` 不闪退、链接生成（缺省 SNI / IPv6 方括号）。`bash tools/selftest.sh`，退出码 0 = 全过。
- **静态检查结论**：`shellcheck -S warning` 的 3 处 `SC2168`（函数外 `local`）与 1 处 `SC2318`（同 `local` 内引用未赋值变量）已清零；其余 352 处 `SC2155`（`local x=$(...)` 声明与赋值同行）属风格问题，会在 `set -e` 下掩盖返回值，但不影响当前逻辑，暂不批量改。

**菜单排版（同日追加）**
- **主菜单两列对齐**：`[11] IPv6 管理(出站+入口)` 文案过长，把 `[12]` 顶歪了。新增 `_ui_two_col` 按「标签+名称」的**整体显示宽度**补齐（旧写法只 pad 名称，而 `[9]` 占 3 列、`[11]` 占 4 列，必然错位）；【服务控制】【进阶功能】与【节点管理】右列统一到同一列；`[11]`/`[13]` 文案去掉括号说明，细节移到子菜单。
- **主菜单提示修正**：选项只到 17，输入提示却写 `[0-18]`。
- **IPv6 菜单重排**：原来是「状态 → 出站说明 → 出站选项 → 入口说明 → 症状 → 入口选项」来回跳。改成四段：`现状`（含 NAT 提示）→ `连不上？按症状选按键`（症状→按键，一行一条）→ `【入口】`三个操作 → `【出站】`两个操作 → 返回。入口操作放在前面，因为改的频率高得多。

### v2.2.8 (2026-11-06)
**服务健康判定 + 自动回滚（修「面板说正常、节点全 -1」的误判）**
- **重启后改为验证「端口真的在监听」**：原来只 `systemctl is-active`，而 `Restart=always` 在崩溃重启的间隙里仍可能返回 active，实际一个端口都没有（2026-10-03 的香港机器就是这样，误判「服务正常」排查了很久）。现在要求「进程在 + 端口数 > 0」双条件，并检测 `NRestarts` 增长直接判定崩溃循环（1 秒内失败，不必等满 15 秒）。
- **重启失败自动回滚**：每次验证通过才把配置记为 `config.json.lastgood`；下次改坏导致重启后不健康，自动把坏配置留档成 `config.json.failed.<时间戳>` 并回滚，再重启验证一次。
- **备份轮转**：`config.json.backup.*` 只保留最近 10 份、`.failed.*` 保留 5 份，长期使用不再堆几百个小文件。
- **卸载加判空保护**：`rm -rf` 前检查目录变量，为空或是 `/` `/etc` `/usr` 等系统目录时直接跳过。

**其他修复**
- `protocols.sh`：重生成证书后重启走统一服务管理，修掉硬编码 `systemctl` —— Alpine（OpenRC）上原来换了证书但服务没重启，新证书永不生效。
- `core.sh`：`_get_public_ip` 里网卡 IP 取值的管道补上兜底，纯 IPv6 机器 / 无 `ip` 命令时不再因 `pipefail + set -e` 把面板带走。
- `cert.sh`：acme.sh 下载补 `--connect-timeout 15 --max-time 120`（原来网络卡住会无限等待）；镜像从已停服的 `ghproxy.com` 改为与其他模块一致的 `${GH_PROXY:-https://ghproxy.net/}`。
- `install.sh`：首装启动验证同样改为「端口在监听」判定；OpenRC 分支不再无条件报「已设置」，服务没起来会明确告警。

### v2.2.7 (2026-11-05)
**安装路径加固**
- **`install.sh` 模块清单改为单一数据源**：不再手工维护第二份白名单，改为从刚下载的 `sb.sh` 的 `_SB_LIB_MODULES` 解析；解析失败（如 `sb.sh` 下载失败）自动回退内置清单，保证裸安装仍可继续。
  历史上曾因白名单漏加 `cert.sh`，导致安装后启动即缺模块。
- **`install.sh` 版本号同步**：`SCRIPT_VERSION` 之前停留在 `2.2.5`，会让首装用户误以为装到旧版。

### v2.2.6 (2026-11-04)
**稳定性(修复 9 处 `set -e` 导致的静默闪退) — 重要**
- **背景**：`sb.sh` 使用 `set -euo pipefail`，一条失败的命令会让整个面板无声退出。凡是「命令替换赋值」里带 `curl` / `jq` / `grep` / `openssl` 的，失败即杀进程。
- **修复清单**：
  - `argo.sh`：等临时隧道域名时 `grep` 无匹配（隧道刚启动时必然发生）→ 闪退
  - `argo.sh`：从日志文件取域名同样加固
  - `singbox.sh`：查 sing-box 最新版本时 `curl` 失败 → 闪退，走不到 fallback 分支
  - `singbox.sh`：升级时版本号相同给出明确提示（仍会覆盖刷新，不是"无需更新"）
  - `cert.sh`：`openssl` 读证书过期时间失败 → 闪退
  - `relay.sh`：`jq` 解析 reality 公钥失败 → 闪退
  - `protocols.sh`：生成自签证书取公网 IP 时 `curl` 8s 超时 → 闪退（下一行的 `hostname -I` 兜底永远走不到）
  - `core.sh`：`_get_public_ip` / `_get_ipv6` 全部探测源失败时不再触发退出
  - `protocols.sh`：`pub_ip` 增加 IPv4/IPv6 字面量校验，避免把 curl 错误文本写进证书 SAN
- **版本号**：`PROJECT_VERSION_FALLBACK` 2.2.5 → 2.2.6；此前 39 个提交未打 tag，banner 一直显示 2.2.5（banner 版本取自 `git describe`），这是"看起来一直没更新"的原因。

### 2026-10-04 (v2.2.5+)
**修复(启动崩循环导致节点全部 -1) — 重要**
- **现象**：HK 机器 5 个节点全 -1，`ss -tlnp` 无监听，`systemctl` 日志 `restart counter is at 2054`。
- **根因**：`route.rule_set` 为 `type=remote`，sing-box 每次启动都要联网下载 geosite/geoip；DNS 或 GitHub 不通 → `FATAL initialize rule-set: ... context deadline exceeded` → 进程退出 → systemd 无限重启 → 端口永远起不来。**（与 IPv6 / 防火墙封锁无关）**
- **修复**：新增 `_sb_localize_rule_sets()`，把远程规则集下载到 `/usr/local/share/sing-box/rule-set/*.srs` 并改写成 `type=local`，去掉启动期网络依赖；`_sb_restart_and_verify` 与 install 均自动调用，幂等，下载失败保持原状并告警。

**修复(IPv6 DNS 被切成 "2400" + port 3200)**
- `_sb_fix_legacy_dns` 原来只要 server 含冒号就按 `:` 拆分，把 IPv6 DNS `2400:3200::1` 切成 `server=2400 / server_port=3200` → sing-box 报 `missing domain resolver` 启动失败（IPv6 优化菜单必踩）。
- 现在只在 `ip:port` / `host:port` / `[ipv6]:port` 形式下拆分，纯 IPv6 地址原样保留。

**新增(一键切换 IPv6 入口，初版挂在菜单 18)**
- **场景**：客户端到 VPS 的 IPv4 被封/绕路（节点超时，或延迟从几十 ms 暴涨到几百上千 ms）。若 VPS 有原生公网 IPv6，把节点地址换成 IPv6 即可绕开 IPv4 链路。
- **新增自检函数**（`lib/core.sh`）：`_nic_ipv6_list` / `_nic_ipv6_preferred`（排除 `fd`/`fc` ULA、`fe80`、docker/wgcf 接口，**优先返回静态地址**，SLAAC 的 `dynamic`/`temporary` 次之）、`_ipv6_egress_ip`、`_ipv6_inbound_dualstack`（`listen` 必须是 `::`）、`_ipv6_firewall_note`（只提示，不自动改 ip6tables）。
- **一键切换选项**：四项自检全绿才允许切换，写入 `.server_ip` 后提示去菜单 [5] 重新生成链接。
- **菜单加澄清**：明确写出「这里改的是服务端出站 DNS 顺序，与客户端连接方式无关」—— 修掉最容易踩的概念混淆。
- **实测**：香港机 IPv4 入口 500~1100ms → 换 IPv6 入口后 73~96ms。
- **注意**：客户端本机也必须有 IPv6（本地 `curl -6 ip.sb` 有输出才行）；隧道出口（出站 v6 ≠ 网卡 v6）会被自检拦下。

**重构(菜单 11 与 18 合并为「IPv6 管理」+ set -e 全面加固)**
- **菜单合并**：原 [11]「IPv6 优化」与 [18]「入口 IP 设置」合并为主菜单 [11]「IPv6 管理」，分【出站】([1][2] DNS 优先级) 与【入口】([3] 手动设入口 IP / [4] 清除 / [5] 一键切 IPv6) 两区，删除 [18]。
- **修复「菜单进去就弹回 shell」**：sb.sh 是 `set -euo pipefail`，菜单里 `nic_ip=$(ip ... | grep -oP ...)` 一旦 grep 无匹配（网卡无公网 v4 等）→ pipefail 非零 → set -e 把整个面板退出。所有 IPv6 检测函数与菜单赋值均已加 `|| true` / if 化防护；`_dns_ipv6_enable/disable` 调用同步加固。
- **状态栏**：手动指定 IPv6 入口时显示 `入口(IPv6): ...`，不再错标成 IPv4。

### 2026-10-03 (v2.2.5+)
**新增/修复(NAT VPS 节点全部超时)**
- **根因**：NAT LXC / 宿主机 WARP 出站的机器，自动探测的公网 IP 是 WARP 出口 IP（`104.16-104.31.x`、`2a09:bac1:`），与面板给的入口 IP 不同 → 生成的节点全部连不上。
- **新增入口 IP 设置（初版为菜单 [18]，后并入 [11]）**：把真实入口 IP 持久化到 `${SINGBOX_DIR}/.server_ip`，优先级高于自动探测（环境变量 `SERVER_IP_OVERRIDE` 最高）。
- **新增 WARP 出口识别告警**：探测结果落在 WARP 段且网卡是内网时，红字提示「很可能无法入站」并指向菜单 11（仅告警，不阻断）。
- **IPv6 优化菜单**：顶部显示本机公网 IPv6（排除 `fd`/`fc` 内网 ULA），未检测到公网 IPv6 时启用前二次确认——避免在无 v6 的机器上改坏 DNS 配置。

### v2.0.9 (2026-07-24)
**修复(TUIC 链接在小火箭被识别成 v4) — 重要**
- **根因**：TUIC 分享链接之前带 `allow_insecure=1`。该字段是 **sing-box 内核 TUIC 专属**（`tls.insecure`），而 mihomo / 小火箭的 TUIC 结构体只有 `skip-cert-verify`、**根本没有 `allow_insecure`**。这个非标准参数干扰了小火箭对 TUIC 版本的解析，导入后默认回退 v4（应为 v5）导致连不通。对比：anytls / hy2 用 `insecure=1`（小火箭认该字段）不受影响，唯独 TUIC 中招——差别正是 `insecure` vs `allow_insecure`。
- **修复**：TUIC 链接去掉 `allow_insecure=1`，回归标准 v5 格式（`version=5&congestion_control=bbr&udp_relay_mode=native&alpn=h3`）。自签证书跳过验证交给客户端自身开关（v2rayN「跳过证书验证」+ 小火箭「允许不安全」，用户均已开启），无需链接里塞字段。
- **影响**：生成链接后需重导客户端；v2rayN(sing_box 模式) 与小火箭均靠各自开关兜证书，不受影响。

### v2.0.8 (2026-07-27)
**翻转(share link 证书策略) — 重大**
- **结论**：AnyTLS / TUIC / Hysteria2 分享链接**统一改用 `insecure=1` / `allow_insecure=1` 跳过验证**，不再使用 `pinned_cert_sha256`。
- **为何翻转**：v2.0.7 的 pinned 方案（填公钥哈希）在配置层实测能连（sing-box 1.13.14 真机 HTTP 200），但 share link 经 v2rayN 等客户端解析时，`pinned_cert_sha256` 的语义在 sing-box 系（公钥哈希）与 Xray 系（证书哈希）之间分裂、且解析结果不确定，导致填公钥哈希却被按证书哈希校验 → 永远对不上 → 握手失败且不回退 insecure。这正是「还是不通」的真凶。
- **8/1 影响范围澄清**：Xray 8/1 禁用的是 **Xray 内核**的 `allowInsecure`。sing-box 内核的 `tls.insecure` 字段是独立机制，**不受 8/1 影响**。v2rayN 选 `sing_box` 模式即走 sing-box 内核，`insecure=1` 长期合法可用。
- **纯 Xray 客户端（v2rayNG 等）**：8/1 后不能依赖 insecure，请改用 **VLESS-Reality（免验证）+ VMess（已带 `pinnedPeerCertificateChainSha256` 证书哈希固定）**。AnyTLS / TUIC / Hysteria2 在 Xray 上支持不全，建议换 sing-box 内核客户端（NekoBox / Hiddify / SFA）。

### v2.0.7 (2026-07-27) — 已被 v2.0.8 纠正
**修复尝试(证书固定 / 8-1 兼容) — 方向错误**
- 曾尝试把 AnyTLS / TUIC / Hysteria2 链接的 `pinned_cert_sha256=` 填「公钥 SHA-256 的 base64」，VMess 走 Xray 的 `pinnedPeerCertificateChainSha256`（证书哈希 hex）。配置层真机握手验证通过，但 share link 跨客户端解析语义分裂导致实际连不通，故在 v2.0.8 翻转回 `insecure`。

### v2.0.6 (2026-07-23)
**清理(Argo 固定隧道)**
- **去掉无效死参数**：固定隧道 systemd unit（`argo-fixed@.service`）原本带 `--url http://127.0.0.1:%i`，但 named tunnel 模式会忽略该参数（路由 100% 由 Cloudflare 云端 Dashboard 控制），属于误导性死参数。已从 unit 和 `_argo_start_nohup_fixed` 启动命令中移除。

**小白友好强化(Argo 全模块)**
- **添加固定隧道** / **临时转固定隧道**：完成后给出 7 步详细 Dashboard 引导（带框线警告、颜色标注每一步），小白跟着点也不会漏
- **查看隧道日志**：之前进入就直接提示"请指定端口"（其实是 bug，UI 层没传 port）。改为先列节点让用户选，再查看对应日志
- **删除 Argo 节点**：加二次确认 `确认删除？[y/N]`，并显示会同时停 cloudflared + 删 sing-box 入站
- **停止所有隧道**：加二次确认（之前一键就停所有，危险）
- **安装/更新 cloudflared**：已安装时显示当前版本号 + 询问 `是否重新安装最新版本？[y/N]`
- **菜单底部"获取 Token"说明**：从 4 行扩成 5 行详细步骤，明确写 Type/URL/Path 应填什么、不应填什么

**修复(Argo 教程误导)**
- 之前临时隧道转固定隧道后**完全没有**提示用户去 Dashboard 改 Service URL（最大坑）。现在和"添加固定隧道"一样给出完整 7 步引导

### v2.0.5 (2026-07-23)
- **修正(Argo 固定隧道)**: 撤销 v2.0.4 中"本地 `config.yml` 覆盖 Dashboard ingress"的无效实现。经两次实测验证：named tunnel 的 ingress 由 Cloudflare 云端控制，本地 `--config` / credentials 文件均无法覆盖云端配置。固定隧道恢复为 `--token` 直连启动，并在菜单中明确要求用户到 Cloudflare Dashboard 把 Public Hostname 的 Service 设为 `http://127.0.0.1:<端口>`（明文 http、非 localhost），否则客户端超时。

### v2.0.4 (2026-07-23)
- **修复**: 固定隧道添加/转换时透传域名给启动函数（之前漏传 `tunnel_domain`）。
- ⚠️ 注: 本版本曾尝试用本地 `config.yml` 覆盖 CF Dashboard 的 ingress，实测对 named tunnel 无效（云端 ingress 优先级高于本地配置），已在 v2.0.5 撤销。固定隧道仍须在 Dashboard 手动设置 Public Hostname Service 为 `http://127.0.0.1:<端口>`。

### v2.0.3 (2026-07-23)

**修复**
- **TUIC v5 分享链接**：生成的 `tuic://` 链接补充 `version=5` 参数。此前缺该参数导致小火箭 / v2rayN 等客户端默认按 v4 解析，需手动重设才能用。服务端 sing-box 始终跑 v5，本次仅修正分享链接字段。
- **Argo 隧道超时**：cloudflared 原 `--url` 使用 `localhost`，而 sing-box 的 Argo 入站监听 `127.0.0.1`。部分 VPS 上 `localhost` 优先解析为 IPv6 `::1`，导致 cloudflared 连不上本地 origin —— 表现为 Cloudflare 侧隧道「活跃」，但代理请求全部超时。已将全部 `--url` 改为 `127.0.0.1`，并修正兜底 `pkill` 匹配规则。

**注意**
- Argo 隧道由脚本自动生成 systemd unit（`if-not-exist` 守卫已移除，改为每次重写），因此 `sb upgrade` 或重跑 Argo 菜单后会自动采用新 origin 地址；**已在运行的旧隧道需手动重启**（见下方「注意事项」）。

### v2.0.2 (2026-07-16)

**优化**
- 一键安装脚本与脚本内部下载全面支持 **wget 兜底**：系统没有 `curl` 时（仅装了 `wget` 的精简镜像）也能正常安装
  - README 一键安装 / 国内加速命令改为 `curl ... || wget -qO- ...` 双兜底
  - 依赖检查（`_check_deps`）放宽为 `curl` / `wget` 二选一
  - 公网 IP 探测（`_get_public_ip`）增加 `wget` 回退路径

### v2.0.1 (2026-07-16)

**修复**
- 修复「修改节点」功能因缺少用户输入导致永远返回「未修改」的 Bug
- 修复中转 Token 保存到文件时只保留最后一个节点的 Token
- 修复删除节点时端口号从 tag 名称猜测（`grep -oE`），改为从 config.json 提取真实端口

**新增功能**
- `sb health` — 深度健康检查（6 大项：依赖/进程/端口/DNS/系统资源/扩展服务）
- `sb upgrade` — 一键升级所有管理脚本到最新版（自动备份 + 回滚）
- 交互面板新增 **[14] 健康检查**、**[15] 升级脚本** 菜单项，小白用户无需记 CLI 命令
- 安装脚本自动配置 logrotate 日志轮转（保留 7 天，自动压缩）

**重构 / 优化**
- `SB_VERSION` 统一到 `core.sh`（SSOT 原则），`install.sh` 不再硬编码版本号
- 首次安装即生成含 `dns` / `route` / `ntp` 的完整配置，修复菜单 [9]/[10]/[11]（WARP / IPv6 DNS / 流媒体 DNS）因缺 dns 段而失效的问题
- sing-box 版本升级至 **1.13.14**
- Argo 隧道与 WARP 改为 **systemd 托管**（`Restart=always`），VPS 重启后自动恢复
- 安装阶段补装 DNS 工具（`dnsutils` / `bind-tools` / `bind-utils`），健康检查 DNS 项不再误报
- 中继线路机安装脚本自动识别 sing-box 安装路径（优先 `/usr/local`，回退官方 `/usr`）
- 修复 README 文档漂移：配置路径、被夸大的 `sb keepalive` 看门狗、未实际保存的 `uris.txt`、`GH_MIRROR` 环境变量现已生效
- `GH_MIRROR` 环境变量现已真正生效（作为 GitHub 镜像前缀）
- 健康检查版本号取值统一；DNS 解析判定统一为单一工具 + 明确成功/失败
- 清理冗余：`_download` 重复 curl、`sb restart` 双重启、`export -f` 多余导出
