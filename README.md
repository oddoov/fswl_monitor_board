<div align="center">

<img src="frontend/public/mark.svg" width="66" alt="FUTSU">

# FUTSU 服务器监控

用一个面板查看多台 Linux 和 Windows 服务器的负载、流量与在线状态，在 7DG 首页发现异常。

[本地体验](#quickstart) · [生产部署](#deploy) · [接入探针](#agents) · [故障排查](#troubleshooting) · [macOS 发布台](publisher/README.md) · [AGPL-3.0](LICENSE)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="preview/dark.png">
  <img src="preview/desktop.png" alt="桌面监控总览，含 CPU、内存、磁盘和网络速率卡片及历史曲线">
</picture>

> [!IMPORTANT]
> **想先看界面？** 在 Linux 或 macOS 上运行本地预览即可，无需 7DG、域名或数据库。
> **准备上线？** 当前生产版复用同机 7DG 的管理员鉴权与 HTTPS 站点。仓库包含监控系统、两种探针、7DG 嵌入脚本和发布台。[7DG 成绩系统](https://github.com/oddoov/7day_grades) 也已开源，首次建站请先看 [7DG 部署指南](https://github.com/oddoov/7day_grades/blob/main/DEPLOYMENT.md)。

## 可以做什么

| 场景 | 操作与结果 |
| --- | --- |
| 查看主机负载 | 切换节点，对比最近 15 分钟、1 小时、6 小时或 24 小时的 CPU、内存、磁盘与上下行速率 |
| 接入新服务器 | 在网页生成一次性配对码。探针主动访问面板，目标机无需开放入站监控端口 |
| 排查故障 | 查看在线、告警、离线、待接入等状态，按时间回看告警和恢复事件 |
| 远程重启 | 管理员输入完整节点名称，在线探针领取一次固定重启请求，面板跟踪执行结果 |
| 在 7DG 内查看 | 总览页展示主机负载、在线数量和异常节点，点击「查看监控」进入完整面板 |
| 从 Mac 发布 | 通过 `.command` 或 [FUTSU 发布台](publisher/README.md) 构建、上传、备份并验证发布 |

<details>
<summary>展开查看多节点列表、手机界面和 7DG 嵌入效果</summary>

![服务器列表中的本机、配置节点、Linux 与 Windows 测试节点](preview/servers.png)

<p align="center">
  <img src="preview/mobile.png" width="30%" alt="手机端监控总览">
  <img src="preview/servers-mobile.png" width="30%" alt="手机端服务器列表">
  <img src="preview/reboot-mobile.png" width="30%" alt="重启前需要输入服务器名称">
</p>

![7DG 总览页指标下方的服务器状态栏](preview/7dg.png)

截图来自本机预览和模拟节点。重启示例仅演示确认流程。

</details>

<a id="quickstart"></a>

## 本地体验

准备 Git、Bash、JDK 17、Maven 3.9、Node.js 20.19+、npm、Python 3、`tar` 和 `shasum`。首次构建需要下载 npm 和 Maven 依赖。macOS 会优先通过 `/usr/libexec/java_home -v 17` 选择 JDK。

```bash
git clone https://github.com/oddoov/fswl_monitor_board.git
cd fswl_monitor_board
bash deploy/build.sh
java -jar backend/target/fswl-monitor.jar \
  --monitor.preview=true --monitor.name=本机预览 --monitor.data=./data/preview
```

访问 [http://127.0.0.1:8796/monitor/](http://127.0.0.1:8796/monitor/)。第一次采样后会出现主机读数，网络速率需要两次采样才能计算。按 `Ctrl+C` 结束预览。

> [!WARNING]
> 预览模式跳过管理员鉴权。保留 `127.0.0.1` 监听，不要把预览服务通过反向代理、端口映射或隧道暴露到公网。请在正式面板生成生产配对码。

没有本机站点配置时，构建使用保留域名 `monitor.example.invalid`。此时可以预览、运行测试和检查安装包，安装器会拒绝对实际站点进行修改。

## 工作原理

```mermaid
flowchart LR
    U["管理员浏览器"] -->|HTTPS| N["Nginx · 443"]
    L["Linux 探针"] -->|HTTPS 上报和领取请求| N
    W["Windows 探针"] -->|HTTPS 上报和领取请求| N
    N -->|"/ 与 /api/"| G["7DG 网站与权限服务"]
    N -->|"/monitor/"| B["Spring Boot · 127.0.0.1:8796"]
    B -->|"验证 ADMIN 身份"| G
    B --> H["主机本地采样"]
    B --> D["按小时存储的 JSONL 与节点注册表"]
```

- **面板主机**由 Java 服务直接采样，对应 `local`，不需要再装探针。生产服务通过 systemd 以 `fswl-monitor` 用户运行。
- **其他服务器**每台安装一个独立探针。它主动连接面板，约每 5 秒上报一次，约每 10 秒查询一次控制请求。网络中断时会退避重试，缺失的样本不补传。
- **管理员页面**每 5 秒读取完整状态，7DG 首页每 15 秒读取摘要。访问管理接口时后端会向本机 7DG 校验管理员身份。7DG 不可用时，本地采样和探针上报仍能继续。
- **数据存储**使用本地文件。历史曲线保留约 24 小时，长时间窗口按时间段取最后一个样本，瞬时峰值可能不显示。告警页最多列出最近 24 小时内的 200 条状态变化。

<a id="deploy"></a>

## 生产部署

### 1. 检查主机与站点

| 位置 | 运行条件 |
| --- | --- |
| 构建机 | 与本地体验相同。可以在自己的 Mac 或 Linux 电脑上打包 |
| 面板主机 | Linux、systemd、`/usr/bin/java` 17+、Python 3、Nginx、curl、tar、sha256sum 和管理员权限 |
| 现有站点 | 可正常访问的 HTTPS 域名。Nginx 的 TLS 站点须有明确的 `server_name`、443 监听和静态根目录。`/monitor/` 路径可用 |
| 7DG 后端 | 与面板同机，默认 `http://127.0.0.1:8080`。站点信息和权限接口正常 |
| 网络 | 对外使用 HTTPS 443。保留 8796 在回环地址。仅通过 SSH 发布时需要从构建机访问主机 SSH |

站点自动发现会检查 `/www/server/panel/vhost/nginx`、`/etc/nginx/sites-enabled` 和 `/etc/nginx/conf.d`。找不到唯一匹配、`/monitor/` 已被其他配置占用、7DG 接口异常或端口冲突时，先处理相应错误再发布。

### 2. 填写站点配置并打包

仅首次使用时复制模板。已有 `deploy/site.local.json` 的机器请直接编辑现有文件。

```bash
cp -n deploy/site.example.json deploy/site.local.json
```

编辑 `deploy/site.local.json`。下面是文档示例，替换成自己的真实 HTTPS 域名。宝塔上传方式只需要 `domain`。

```json
{
  "domain": "status.example.org",
  "sshHost": "",
  "sshFingerprint": "",
  "gradesRoot": ""
}
```

| 字段 | 用途 |
| --- | --- |
| `domain` | 小写主机名，不带 `https://`、端口、路径或结尾斜杠。用于网页安装命令、探针上报、Nginx 检查和发布台 |
| `sshHost` | 可选。Mac SSH 发布使用的 IPv4 地址或主机名，与本地固定公钥文件的第一列一致 |
| `sshFingerprint` | 可选。通过可信控制台核对的 ED25519 指纹，包含 `SHA256:` 前缀 |
| `gradesRoot` | 可选。macOS 发布台首次创建 7DG 站点时使用的静态目录。监控安装器从现有 Nginx 配置识别目录 |

```bash
python3 -B deploy/site_config.py domain
bash deploy/build.sh
shasum -a 256 -c release/SHA256SUMS
python3 release/fswl-monitor.pyz --check
```

| 产物 | 用途 |
| --- | --- |
| `release/fswl-monitor.pyz` | 宝塔或云控制台使用的单文件安装包 |
| `release/fswl-monitor-hk.tar.gz` | SSH 与 macOS 发布台使用的安装包。文件名保留历史命名，发布目标由配置决定 |
| `release/fswl-agent.py`、`release/fswl-agent.ps1` | 已写入本站域名的探针，与网页提供的下载文件一致 |
| `backend/target/fswl-monitor.jar` | 包含监控服务、前端、探针和许可文本的 Spring Boot JAR |

修改站点域名或探针源码后请重新构建，网页中的 SHA-256 会同步更新。`agent/` 下是构建模板，手动安装请使用 `release/` 中生成的文件。安装包会带入 `deploy/monitor.env` 的初始配置，请勿在构建机写入生产密钥。

### 3. 选择一种发布方式

#### 宝塔文件管理或云控制台

将 `release/fswl-monitor.pyz` 上传到目标主机的 `/root/`。在该机的 root 终端执行下面两行。第一行只校验，第二行才安装。

```bash
python3 /root/fswl-monitor.pyz --check
python3 /root/fswl-monitor.pyz
```

安装包无需解压。请放在网站公开目录之外。宝塔面板账号和 Linux 系统账号可以使用不同的凭据。

#### Mac 双击部署

1. 在云厂商可信控制台读取 SSH **主机公钥**和指纹。保留 `.pub` 后缀，切勿复制私钥。

   ```bash
   cat /etc/ssh/ssh_host_ed25519_key.pub
   ssh-keygen -E sha256 -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

2. 将目标主机和指纹分别写入 `sshHost`、`sshFingerprint`。在本机创建 `deploy/hk.known_hosts`，只保存一行，三个字段用空格分开，去掉公钥末尾的注释。

   ```text
   192.0.2.10 ssh-ed25519 替换为控制台中的完整公钥Base64字段
   ```

3. 在项目根目录运行校验，然后双击 [部署到香港.command](部署到香港.command) 或在终端执行脚本。

   ```bash
   python3 -B deploy/site_config.py ssh
   bash ./部署到香港.command
   ```

4. 再次核对指纹后输入 `yes`。脚本使用 `root` 和 SSH 22 端口，严格校验主机公钥、上传包并复核摘要。SSH 提示输入密码时不会回显。自定义账号或端口可使用 [macOS 发布台](publisher/README.md)。

### 4. 验证部署

安装器会备份站点配置与首页，安装并重启 `fswl-monitor`，检查采样写入、匿名访问拒绝、Nginx 配置以及站点 HTTPS 响应。随后为站点加入 `/monitor/` 代理和首页状态脚本。可在面板主机验证以下项目。

```bash
systemctl is-active fswl-monitor
journalctl -u fswl-monitor -n 40 --no-pager -l
curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8796/monitor/api/status
```

预期服务状态是 `active`，未携带登录信息访问状态接口返回 `401`。用 7DG 管理员账号登录，在总览页点击「查看监控」，确认主机读数和采样时间持续更新。

<a id="agents"></a>

## 接入 Linux 与 Windows 服务器

### 添加节点

1. 用管理员账号打开正式站点的 `/monitor/`，进入「服务器 → 添加服务器」。
2. 输入唯一名称，例如「新加坡 · 应用服务器」。名称最长 40 个字符。生成配对码后选定 Linux 或 Windows。
3. 在**目标服务器**执行弹窗显示的安装命令。它会从本站下载探针，核对 SHA-256，再运行安装程序。
4. 根据提示单独粘贴配对码。配对码仅能使用一次，有效期 15 分钟。不要把它写进命令、工单或截图。
5. 通常 5 至 15 秒内出现首条读数。确认状态为「在线」或「告警」，点击服务器查看详情。每台机器使用独立节点。

### Linux 探针

目标机需要 systemd、`/usr/bin/python3`、sudo、visudo 和 useradd。网页命令还会使用 curl 和 sha256sum。可在该机的宝塔 root 终端执行。若已从可信构建机复制生成的探针到 `/root/`，可手动安装。

```bash
python3 /root/fswl-agent.py
systemctl status fswl-probe --no-pager -l
journalctl -u fswl-probe -n 40 --no-pager -l
```

安装器创建低权限账号 `fswl-probe` 和权限为 `0700` 的 `/var/lib/fswl-probe`。配置在 `/etc/fswl-probe.env`，服务脚本在 `/opt/fswl-probe/`。重启权限由 `/etc/sudoers.d/fswl-probe` 精确限定为系统的 `systemctl reboot`。安装时会用 `visudo` 检查临时规则。

### Windows 探针

目标环境为 Windows Server 2016+ 和 Windows PowerShell 5.1。以管理员身份运行面板给出的命令。若已将生成的 `fswl-agent.ps1` 放到用户主目录，可以手动安装。组织要求脚本签名时，请按本机策略审批或签名。

```powershell
& "$HOME\fswl-agent.ps1"
Get-ScheduledTask -TaskName 'FUTSU Host Metrics'
Get-ScheduledTaskInfo -TaskName 'FUTSU Host Metrics'
```

探针安装在 `%ProgramFiles%\FUTSU Probe`，通过计划任务以 SYSTEM 身份启动。它使用 CIM 和 .NET 读取 CPU、物理内存、系统盘、开机时间和网卡流量，重启时调用系统 `shutdown.exe`。请保护安装目录中的 `node.json`。

### 更换配对、升级与移除

- **换机或升级**。在原节点的「管理」中生成新配对码，在对应机器重新运行新版安装命令。看到替换提示时，确认机器无误再输入 `YES`。生成新码会使尚未使用的旧码失效，原探针在新配对成功后失去授权。
- **迁移域名**。构建并发布包含新域名的版本，再逐台更新探针。旧探针仍会访问旧域名。
- **移除**。面板移除节点会撤销授权并停止展示该节点，旧采样按保留周期清理。卸载程序需在对应机器上单独执行。

```bash
# Linux，使用 root 终端
python3 /opt/fswl-probe/fswl-agent.py uninstall
```

```powershell
# Windows，使用管理员 PowerShell
& "$env:ProgramFiles\FUTSU Probe\fswl-agent.ps1" -Uninstall
```

## 远程重启与安全边界

> [!CAUTION]
> 重启会中断这台服务器上的所有业务。Windows 重启会强制关闭应用。请先保存数据，确认维护窗口，并准备可用的云厂商控制台。

打开「服务器 → 管理 → 重启服务器」，输入完整名称后点击「确认并重启」。主面板自身的 `local`、旧版配置文件节点、未配对或离线节点无法执行。旧版探针若缺少控制密钥，需要升级并重新配对。

| 状态 | 含义 | 建议 |
| --- | --- | --- |
| `queued` | 面板已创建请求，等待探针领取 | 约每 10 秒查询一次，超过 2 分钟未领取则过期 |
| `dispatched` | 控制接口已发出请求，同一请求不再重复发出 | 等待机器重新启动和回报。连接中断时先检查云控制台 |
| `completed` | 探针发现 Linux 启动标识或 Windows 开机时间发生变化并回报 | 继续检查目标应用的健康状态 |
| `failed` | 重启命令失败，或探针约 60 秒后观察到启动标识仍未变化 | 检查探针日志、sudo 或计划任务权限 |
| `expired` | 请求超过领取期限 | 确认节点在线且之前未重启，再决定是否重试 |

面板每 3 秒刷新弹窗状态。通常同一节点两分钟内的重复请求会被拒绝，失败和过期请求可重试。上报密钥与控制密钥相互独立，控制接口仅支持固定的 `reboot` 动作。项目不提供远程 Shell 或任意命令输入框。面板收到开机确认后，仍需单独检查应用是否恢复。

## 与 7DG 对接

### 登录与首页状态栏

- 正式模式下，面板从同源站点的 `localStorage` 读取 `seven-dg-token`。后端携带 Bearer 令牌调用本机 `GET /api/auth/permissions`，只允许返回 `role = ADMIN` 的用户读写管理接口。
- [首页脚本](frontend/public/7dg-status.js) 还会读取 `seven-dg-profile` 的角色，在 `.dashboard-page > .metric-strip` 后插入状态栏。它从 `/monitor/api/summary` 获取数据。
- 安装器需要 `GET /api/site-content` 返回含 `brandNameZh` 的 JSON，未登录访问权限接口应返回 401 或 403。默认鉴权地址为 `http://127.0.0.1:8080`。
- 使用 [7DG 开源版](https://github.com/oddoov/7day_grades) 时，可在 7DG 的 `frontend` 目录运行 `VITE_MONITOR_ENABLED=true npm run build`。这个选项会在构建时加入状态栏脚本。只在监控服务和同站点 `/monitor/` 反代配置好后启用。
- 如果使用自行维护的 7DG 前端，请检查生成的 `index.html`，确保在 `</body>` 之前只加载一次以下脚本。

```html
<script defer src="/monitor/7dg-status.js"></script>
```

### 接口速查

下表路径均相对于 `/monitor/api`。管理接口依赖 7DG 管理员登录。探针接口使用自己的 Bearer 凭据。完整协议见 [BoardController.java](backend/src/main/java/top/itfswl/monitor/BoardController.java)。

| 方法与路径 | 凭据 | 用途 |
| --- | --- | --- |
| `GET /summary` | 管理员 | 主页负载、告警与节点状态摘要 |
| `GET /status?id=local&minutes=15` | 管理员 | 所有节点、选中节点的采样及事件。分钟数可选 15、60、360、1440 |
| `POST /agents` | 管理员 | 以 `{"name":"边缘节点"}` 创建节点并获取一次性配对码 |
| `PUT /agents/{id}`、`DELETE /agents/{id}` | 管理员 | 改名或撤销节点 |
| `POST /agents/{id}/invite` | 管理员 | 重新生成配对码 |
| `POST /agents/{id}/reboot` | 管理员 | 用 `confirmName` 确认节点，成功提交返回 202 |
| `GET /agents/{id}/command` | 管理员 | 查询最近一次重启状态 |
| `POST /pair` | 配对码 | 换取节点 ID、上报密钥与控制密钥 |
| `POST /report/{id}` | 上报密钥 | 提交一条采样，成功返回 204 |
| `GET /control/{id}/command` | 控制密钥 | 领取一次请求，无任务时返回 204 |
| `POST /control/{id}/command/{commandId}/complete` | 控制密钥 | 提交 `completed` 或 `failed` 结果 |

## 运维、数据与回滚

### 配置与数据

| 路径或变量 | 说明 |
| --- | --- |
| `/etc/fswl-monitor.env` | 正式环境配置。首次安装从初始模板创建，后续升级保留已有文件。权限应为 `0600` |
| `MONITOR_NAME` | 主机显示名称，建议使用易于辨认且不与其他节点重复的名称 |
| `MONITOR_DATA` | 默认 `/var/lib/fswl-monitor`。安装器按此路径检查写入，建议保留默认值 |
| `MONITOR_AUTH_BASE` | 同机 7DG 的地址。安装器只接受 `http://127.0.0.1:端口` |
| `MONITOR_PREVIEW` | 正式环境必须为 `false` |
| `MONITOR_AGENTS` | 兼容旧版手工节点。网页添加的节点无需设置此项 |
| `/var/lib/fswl-monitor/agents.json` | 配对信息、密钥摘要和最近一次控制状态。备份时与历史数据一并保留 |
| `/var/lib/fswl-monitor/*.jsonl` | 每小时一个采样文件，保留 24 小时及边界小时。重启后重新加载近期样本 |
| `/etc/systemd/system/fswl-monitor.service` | 面板服务定义。修改服务文件后先执行 `systemctl daemon-reload` |

CPU、内存或磁盘使用率达到 90% 时记录告警。已接入节点超过 20 秒无上报会被标为离线，尚未配对的节点不触发离线告警。Linux 内存优先读取 `MemAvailable`，磁盘读取根分区。网络速率基于网卡计数差值，复杂虚拟网络可能重复统计。告警只在站内展示。

<details>
<summary>兼容旧版 Java 只上报节点</summary>

在主机的 `/etc/fswl-monitor.env` 配置 `MONITOR_AGENTS`。每项格式为 `节点ID:名称:随机密钥`，多项用英文逗号分隔。ID 使用小写字母、数字和短横线，最长 32 位。每台机器分别用 `openssl rand -hex 32` 生成随机密钥。修改后重启监控服务。

旧版 Linux 节点使用 Java 17 和本项目 JAR，启动进程时通过受保护的环境文件传入以下变量。

```ini
AGENT_URL=https://status.example.org/monitor/api/report/edge1
AGENT_KEY=替换为对应节点的独立随机密钥
```

启动 `java -jar /opt/fswl-monitor/fswl-monitor.jar` 时检测到 `AGENT_URL` 即进入仅上报模式。此模式不监听端口、不执行重启。新节点推荐使用网页登录配对的 Python 或 PowerShell 探针。

</details>

### 更新与回滚

1. 备份 `/etc/fswl-monitor.env` 和 `/var/lib/fswl-monitor/`，尤其是 `agents.json`。备份文件应与源码仓库分开存放。
2. 更新源码后运行 `bash deploy/build.sh`，按首次发布方式重新安装。已有节点和历史记录会保留。仅升级面板无需让所有节点重新配对。
3. 部署脚本在 `/var/backups/fswl-monitor/` 下创建带时间标记的备份。安装过程中出现错误会尝试恢复。手动回滚请使用部署日志输出的准确路径。

```bash
# 仅在确认该次备份之后没有其他站点变更时执行
bash /var/backups/fswl-monitor/替换为本次备份目录名/rollback.sh
```

回滚会还原该次备份的完整首页、Nginx 站点配置及已有的服务与 JAR，监控数据和环境文件保留。调整环境文件后使用 `systemctl restart fswl-monitor` 让配置生效。

<a id="troubleshooting"></a>

## 故障排查

| 现象 | 优先检查 |
| --- | --- |
| 网页提示需要登录或接口返回 401 / 403 | 检查站点同源、7DG 登录状态与 ADMIN 角色。若是探针上报被拒绝，请检查是否已经换机、重新配对或移除节点 |
| 面板接口返回 503 | 检查 `MONITOR_AUTH_BASE` 及本机 7DG 权限服务是否可达。不要开启预览模式绕过鉴权 |
| 7DG 首页没有状态栏 | 检查首页脚本标签、`/monitor/7dg-status.js` 的响应、管理员资料和页面挂载点 |
| 节点一直是「待接入」 | 确认使用正式面板的配对码，15 分钟内只用一次，并检查目标机的 DNS、系统时间、证书和 443 出站连接 |
| 下载提示 SHA-256 不匹配 | 重新构建并发布完整包，刷新安装弹窗，确认网页和探针来自同一版本。保留校验步骤 |
| `visudo` 提示找不到 `/etc/sudoers.d/fswl-probe` | 升级到当前安装器，当前版本先校验 `fswl-probe.new`。确认已安装 sudo。不要手工创建空白授权文件 |
| Linux 探针启动后循环退出 | 运行 `journalctl -u fswl-probe -n 40 --no-pager -l`。若报错定位到创建状态目录，按下方修复 |
| Windows 探针离线 | 检查 `FUTSU Host Metrics` 任务状态、任务历史、系统时间、脚本策略及目标域名 |
| `Permission denied (password)` | 核对目标主机、SSH 账号和认证方式。不要重复尝试密码。可以改用宝塔上传安装包 |
| `Broken pipe` | 网络中断。若已进入远程安装阶段，先检查 `systemctl status fswl-monitor` 和备份目录，再决定是否重试 |
| 重启按钮不可用或返回 409 / 429 | 确认是已配对的在线远端探针，具备独立控制密钥，且未触发两分钟冷却。已领取的请求先核实执行结果 |

**旧版 Linux 探针的状态目录修复**

如果日志明确显示 `state.mkdir` 触发 `PermissionError`，且服务账号 `fswl-probe` 已存在，可在目标服务器的 root 终端执行以下命令。此操作只修正目录权限并重启探针服务，保留原配对。

```bash
install -d -o fswl-probe -g fswl-probe -m 700 /var/lib/fswl-probe
systemctl restart fswl-probe
systemctl status fswl-probe --no-pager -l
```

## 开发与测试

| 目录 | 内容 |
| --- | --- |
| [frontend/](frontend/) | React 19、TypeScript、Vite，含多节点界面、趋势图和首页嵌入组件 |
| [backend/](backend/) | Java 17、Spring Boot，含鉴权、采集、历史、配对和控制接口 |
| [agent/](agent/) | Linux Python、Windows PowerShell 探针源码 |
| [deploy/](deploy/) | 站点配置模板、Nginx、systemd、打包、回滚与测试工具 |
| [publisher/](publisher/README.md) | macOS SwiftUI 发布台、SSH 辅助程序与测试 |
| [preview/](preview/) | 预览和演示截图 |

### 前端调试

保持本地预览后端运行，另开终端执行以下命令。访问 [http://127.0.0.1:5176/monitor/](http://127.0.0.1:5176/monitor/)。Vite 将 `/monitor/api` 代理到本机 8796。

```bash
cd frontend
npm ci
npm run dev
```

### 单元测试与打包检查

```bash
# 从项目根目录执行
python3 -B -m unittest discover -s deploy -v
bash deploy/build.sh
shasum -a 256 -c release/SHA256SUMS
python3 release/fswl-monitor.pyz --check
```

`deploy/build.sh` 会执行 Maven 的 `clean package`，包含 Java 测试。只跑后端测试可以使用 `mvn -f backend/pom.xml test`。Mac 发布台的构建和测试见[独立说明](publisher/README.md)。

### 浏览器联调

需要 Playwright 和 Chromium 或 Chrome。下面将测试依赖放进临时目录，不改变前端锁文件。

```bash
tools_dir="$(mktemp -d)"
npm install --prefix "$tools_dir" --no-save playwright
export NODE_PATH="$tools_dir/node_modules"
"$tools_dir/node_modules/.bin/playwright" install chromium
node deploy/integration.cjs
```

测试使用本机 18797 端口、模拟权限服务和隔离数据目录，覆盖登录权限、两种下载文件的校验值、一次性配对、重启请求和移除节点。测试会模拟领取与回报，不会重启机器。可设置 `CHROME_BIN` 指向现有浏览器，或设置 `FSWL_7DG_DIST` 指向已构建且带首页脚本的 7DG 前端目录。

若已启动本地预览，可在同一测试终端运行响应式界面检查。

```bash
PREVIEW=http://127.0.0.1:8796/monitor/ node deploy/ui-check.cjs
```

## 贡献与许可证

欢迎通过 [Issues](https://github.com/oddoov/fswl_monitor_board/issues) 提交功能建议或可复现的问题。请附上操作系统、版本、复现步骤和脱敏日志。不要贴 SSH 密码、私钥、登录令牌、配对码或节点配置。提交 Pull Request 前，请运行对应测试并检查 `git diff --cached`。

Copyright © 2026 oddoov。项目自有代码、部署脚本、探针、发布台和随附的自有素材采用 [GNU Affero General Public License 第 3 版](LICENSE)（`AGPL-3.0-only`）。

- 允许使用、修改、分发和商用，须遵守许可证的版权、授权与对应源码交付要求。
- 如果修改程序并让用户通过网络与修改版交互，须按第 13 条显著提供免费取得该版本对应源码的方式。应包含构建、安装和运行所需的相关脚本，不要公开线上密钥。
- 面板底部「项目源码」默认指向本仓库。部署修改版时，请在构建前将 `FSWL_SOURCE_URL` 设为实际版本的公开 HTTPS 源码地址，例如可访问的分支、提交或源码归档。发布前请验证该链接可以取得完整对应源码。
- 第三方依赖保留原有许可证，参见 [第三方许可声明](THIRD_PARTY_NOTICES.txt) 和 [Maven 依赖](backend/pom.xml)。界面和多节点设计参考了 [哪吒监控](https://github.com/nezhahq/nezha) 的使用方式。
