# FUTSU 服务器监控

独立的 React 19、TypeScript、Vite 前端与 Java 17、Spring Boot 服务。参考哪吒的多节点上报方式，沿用 7DG 的湖光主题、站内账号和权限。香港主机由面板直接采集，其他 Linux 和 Windows Server 节点可安装独立探针。支持只读监控、站内告警，以及经管理员二次确认后向已配对在线节点发送固定的系统重启动作。没有远程终端、任意命令执行或外部消息推送。

![FUTSU 监控总览的本机预览](preview/desktop.png)

## 从源码构建

在 macOS 或 Linux 上准备 JDK 17、Maven、Node.js 20.19+（含 npm）、Python 3 和 `shasum`，然后在项目根目录执行以下命令。

```sh
bash deploy/build.sh
shasum -a 256 -c release/SHA256SUMS
```

构建会安装前端依赖、运行 Java 测试并生成 `release/fswl-monitor-hk.tar.gz`、`release/fswl-monitor.pyz` 和两种探针。首次构建会从 [配置模板](deploy/monitor.env.example) 生成本地 `deploy/monitor.env`。真实节点密钥只在服务器的 `/etc/fswl-monitor.env` 中设置。修改探针后请重新运行完整构建，让网页安装命令中的 SHA-256 同步更新。

仓库保留香港站点的部署地址和 SSH **主机公钥**，本地配置、监控数据和发布包由 Git 忽略。macOS 发布工具的构建与操作见 [FUTSU 发布台](publisher/README.md)。

## 香港机发布

**宝塔单文件安装**。用香港机宝塔「文件」将 `release/fswl-monitor.pyz` 上传到 `/root/`，无需解压。在已有管理员权限的宝塔终端或云厂商控制台中执行以下命令。

```sh
python3 /root/fswl-monitor.pyz
```

程序会先验证内嵌部署包，再运行同一份安装脚本。只校验安装包可在命令末尾加 `--check`。请勿上传到网站公开目录。若宝塔终端也要求 SSH 登录，可使用云厂商提供的服务器控制台。宝塔面板的登录密码和 Linux 系统密码可能不同。

**Mac SSH 发布**。如果使用下面的方式，无需再运行宝塔安装包。遇到 Permission denied (password) 表示登录未被接受，请停止重复尝试。Broken pipe 表示连接断开，若已开始安装，先在服务器用 `systemctl status fswl-monitor` 检查状态。

在 Mac 上双击项目根目录的 **部署到香港.command**。保持文件夹结构不变。脚本直连香港主机 `38.76.197.174`，跳过本机 SSH 别名配置，使用项目的 `deploy/hk.known_hosts` 固定 ED25519 公钥。请先在云厂商控制台执行 `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`，确认结果与脚本显示的 `SHA256:WyP63xiiTJLylTSTGzK8654CRoZfCMOFUcJez4o1DqY` 完全一致后再继续。无法核对时请取消。SSH 直接在终端提示输入密码，输入时没有回显。原 SSH 记录不变。

1. 脚本校验 release/fswl-monitor-hk.tar.gz，使用一次 SSH 连接上传，并在服务器复核 SHA-256。
2. 服务器需要 systemd、/usr/bin/java 17+、Python 3、Nginx、curl、可用的 HTTPS 站点与同机的 7dg 后端（默认 127.0.0.1:8080）。会查找宝塔及常规 Nginx 的站点配置，读取真实网站根目录。若找不到唯一匹配、端口冲突或 7dg 检查失败会停止。无需新增数据库或对外开放端口。
3. 脚本备份站点配置与首页，用独立的 fswl-monitor 用户启动服务，验证采样落盘、页面、匿名拒绝、Nginx 配置和 HTTPS 访问。只在匹配的站点加 /monitor/ 代理和一个首页脚本标签，保留现有的成绩系统资源及后端。部署失败会尝试回滚，手工回滚可使用终端输出的 bash /var/backups/fswl-monitor/对应时间/rollback.sh。手工回滚会恢复该次备份的完整首页与站点配置，请先核对是否有更新。
4. 登入 https://7dg.itfswl.top/ 的管理员账号。在总览的指标栏下查看服务器状态，点“查看监控”进入 https://7dg.itfswl.top/monitor/ 。线上登录和采样需在部署后验证。

每次读数都通过本机 7dg 的 /api/auth/permissions 校验 ADMIN 身份。监控服务不保存站内令牌。7dg 不可用时面板会停止授权新的读取，监控服务仍在本地采样。需要在 7dg 故障期间独立登录时需另配鉴权。7dg 源码仅在 frontend/index.html 引入 /monitor/7dg-status.js，后续发布 7dg 时保留该标签即可。网站总览每 15 秒读取一次 /monitor/api/summary，完整面板每 5 秒读取一次 /monitor/api/status。网站摘要展示香港主机负载、在线数量及告警和离线节点。

## 指标和存储

- Linux 采集系统 CPU、MemAvailable、根分区、系统运行时长和网卡收发字节差值。排除回环与常见容器网桥，其他虚拟接口仍可能重复计数。首个网络样本没有差值，显示横线。容量和速率按 1024 进制换算。macOS 预览将空闲页及文件缓存视为可回收内存。
- 任一资源使用率达到 90% 或 20 秒无上报，在面板内显示告警和恢复记录。最多展示最近 24 小时的 200 次变化。历史按小时写入 /var/lib/fswl-monitor 的 JSONL，保存 24 小时及边界小时。重启可恢复历史。长时间图表按时间段取最后一次采样，短时峰值可能未显示。
- 在线的已配对 Linux 和 Windows 节点可由管理员输入完整服务器名称确认后重启。每个节点两分钟内最多接受一次请求，指令两分钟过期。面板显示排队、探针已接收、重启后重新上线、失败或过期状态。
- Linux 探针使用独立控制密钥拉取固定 `reboot` 动作。服务账户只获准通过 sudo 执行 `systemctl reboot`。Windows 探针计划任务以 SYSTEM 身份运行，只调用系统 `shutdown.exe` 的重启参数。探针通过开机时间或 Linux boot ID 确认重启结果，无法确认时不会报告成功。
- 香港主机本身由面板直接采集，不通过远端探针控制，因此面板不提供重启香港主机的按钮。重启远端服务器会中断该机服务，请在操作前确认没有重要任务运行。
- 配置文件 /etc/fswl-monitor.env，服务文件 /etc/systemd/system/fswl-monitor.service。查看服务可用 systemctl status fswl-monitor 和 journalctl -u fswl-monitor -n 80。调整配置后运行 systemctl restart fswl-monitor。生产环境保持 MONITOR_PREVIEW=false。

## 为其他服务器安装探针

1. 在香港主机用本次生成的 `release/fswl-monitor.pyz` 安装或升级面板。香港主机由面板直接采集，无需再装探针。部署脚本保留已有的节点和数据文件。
2. 使用 7DG 管理员登录 https://7dg.itfswl.top/monitor/ ，打开「服务器 → 添加服务器」，填写容易辨认的名称，点击「生成配对码」。只在香港面板生成正式配对码，本机预览的配对码不可跨面板使用。
3. 选择 Linux 或 Windows，将该页的安装命令复制到要监控的服务器。命令会从 7DG 下载探针，核对 SHA-256 再运行。根据提示单独粘贴一次性配对码。安装命令中没有密钥。配对码有效期 15 分钟，请勿公开或转发给他人。
4. 约 5 至 15 秒后在列表确认「在线」和实时读数，点击节点查看历史。每台机器单独添加一次，无需填写公网 IP。远端只需能访问 `https://7dg.itfswl.top` 的 443 端口。没有配对的节点显示「待接入」，不会触发离线告警。

### Linux

适用于带 systemd、/usr/bin/python3（3.6+）的发行版，安装命令还使用 curl 和 sha256sum。请确保已安装 sudo，且可用 visudo 校验重启规则。可在该机的宝塔 root 终端执行。也可直接将 release/fswl-agent.py 上传到 /root/，运行 `python3 /root/fswl-agent.py`。脚本创建低权限服务用户 fswl-probe，配置保存在 /etc/fswl-probe.env，开机自动启动。查看日志用 `journalctl -u fswl-probe -n 30`。卸载用 `python3 /opt/fswl-probe/fswl-agent.py uninstall`。

### Windows

面向 Windows Server 2016+ 的 Windows PowerShell 5.1。使用管理员身份打开 Windows PowerShell，按网页提示操作。也可把 release/fswl-agent.ps1 复制到当前用户主目录，再执行 `& "$HOME\fswl-agent.ps1"`。如组织要求脚本签名，请按本机策略审批或签名。探针使用本机 CIM 和 .NET 读取 CPU、物理内存、系统盘、开机时长和网卡吞吐量。计划任务名为 FUTSU Host Metrics，开机后使用 SYSTEM 身份运行。查看状态用 `Get-ScheduledTask -TaskName 'FUTSU Host Metrics'`。卸载用 `& "$env:ProgramFiles\FUTSU Probe\fswl-agent.ps1" -Uninstall`。

### 配对管理

- 节点的「管理」按钮支持改名、重新生成配对码及移除。新码会替换尚未使用的旧码，现有探针在新码成功配对后失去权限。若关闭配对窗口或配对超时，可在管理中重新生成。请勿为两台不同的服务器重复使用同一个节点。
- 节点注册信息在香港机 /var/lib/fswl-monitor/agents.json，服务端保存随机配对码和上报密钥的 SHA-256 摘要。备份时请一并保留这个文件。移除后立刻撤销上报，磁盘上的旧采样按历史保留时间清理。面板不会在远端执行卸载命令，请在远端单独卸载探针。
- 服务器列表的联调截图使用本机与模拟数据，见 preview/servers.png、preview/servers-mobile.png。

## 旧版 Java 探针兼容配置

原有环境变量节点继续工作，标记为「配置文件」。仅此方式需要手工修改香港机配置，新节点推荐从网页添加。

在香港机 /etc/fswl-monitor.env 设置 MONITOR_AGENTS。每项写成 节点ID:显示名称:独立随机密钥，多项用英文逗号分隔，例如 `edge1:边缘节点:替换成独立随机密钥`。ID 仅小写字母、数字、短横线，最长 32 位。每个节点使用独立的至少 32 位随机密钥，可在服务器上用 openssl rand -hex 32 生成，文件权限设为 600。重启面板服务。

在其他 Linux 主机安装 Java 17+，复制 JAR 到 /opt/fswl-monitor/fswl-monitor.jar，将 agent/fswl-agent.service 复制到 /etc/systemd/system/。创建 root 所有、权限 600 的 /etc/fswl-agent.env，内容如下，替换 ID 与密钥。

```ini
AGENT_URL=https://7dg.itfswl.top/monitor/api/report/edge1
AGENT_KEY=替换为与该节点对应的随机密钥
```

执行 systemctl daemon-reload 和 systemctl enable --now fswl-agent。代理只通过 HTTPS 发出指标，不监听端口。每个节点约每 5 秒上报一次，断网时不补传。

## 本地开发

需要 Java 17、Maven、Node 20+。执行 bash deploy/build.sh 可重新构建前端、运行后端测试并生成部署包。仅在本机可使用下列预览命令，打开 http://127.0.0.1:8796/monitor/ 。预览模式跳过鉴权，切勿通过代理公开。

```sh
java -jar backend/target/fswl-monitor.jar --monitor.preview=true --monitor.name=本机预览
```

前端开发可在 frontend 下运行 npm run dev。配置测试用 python3 -B -m unittest discover -s deploy。deploy/ui-check.cjs 和 deploy/integration.cjs 是本机 Chrome、Playwright 测试，后者需要先将相邻 7dg 前端用 Vite 构建到 /tmp/fswl-7dg-preview。测试使用模拟权限与真实本机指标。

预览图见 preview/desktop.png、preview/mobile.png、preview/dark.png、preview/7dg.png。
