# FUTSU 发布台

面向 macOS 的 SwiftUI 发布工具，用于从本机源码构建 Linux 网站、通过 SSH 更新服务，并对比发布前后的监控读数。可独立构建应用，登录探针需要已经可用的 7DG 与 FUTSU 面板。

[返回主项目](../README.md) · [站点配置模板](../deploy/site.example.json) · [AGPL-3.0](../LICENSE)

## 构建应用

在安装了 Xcode、命令行工具和 Python 3 的 Mac 上构建。应用最低运行版本为 macOS 14。监控和成绩系统的构建还需要 JDK 17、Maven 与 Node.js。以下命令从仓库根目录运行。

```bash
# 首次设置时复制模板，已有本机配置会保留
cp -n deploy/site.example.json deploy/site.local.json
# 编辑 site.local.json，设置自己的 7DG HTTPS 域名
python3 -B deploy/site_config.py domain
bash publisher/build.sh
open "publisher/dist/FUTSU 发布台.app"
```

- `domain` 用于探针管理员登录、打开监控面板和 7DG 站点校验。使用默认的 `.invalid` 地址时可以编译和测试，正式登录与内置站点发布会被禁用。
- 如果已按[主项目说明](../README.md#deploy)设置 `sshHost`、`sshFingerprint` 和 `deploy/hk.known_hosts`，构建时会验证公钥并写入应用的初始配置。也可留空两个 SSH 字段，启动后逐站填写。
- `gradesRoot` 只用于首次创建 7DG 预设。如果留空，默认取 `/www/wwwroot/域名/dist`。请按真实站点检查静态目录、服务名和 JAR 路径。
- 构建产物采用本机临时签名，未做 Apple 公证。可在退出旧版本后把整个应用复制到「应用程序」。更改域名后需重新构建，已有网站设置会从本机配置读取。

> [!IMPORTANT]
> 应用会嵌入本机项目路径、站点域名及可选的初始 SSH 主机公钥。发布开源代码时，请保留 `publisher/dist/`、`publisher/.build/`、`deploy/site.local.json` 和 `deploy/hk.known_hosts` 的忽略规则。不要把自己的构建产物当作通用安装包分发。

## 首次发布

1. 选择「服务器监控」或「7DG 成绩中心」，打开「网站设置」。检查项目目录。7DG 预设默认指向本项目同级的 `7day_grades` 目录，按实际情况修改。
2. 点击「仅构建」检查编译和打包，不连接服务器。首次访问项目目录时，macOS 可能会提示授予文件访问权限。
3. 在可信的服务器控制台读取主机公钥和指纹。只复制 `.pub` 公钥。

   ```bash
   cat /etc/ssh/ssh_host_ed25519_key.pub
   ssh-keygen -E sha256 -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

4. 填入 SSH 主机、端口、账号与 ED25519 公钥。核对应用计算的 SHA-256 指纹与控制台一致，再勾选确认。密码方式使用系统登录密码，密钥方式使用默认密钥或已加载到 SSH 代理的密钥。
5. 保存后点「测试连接」。测试只检查 SSH 登录。确认部署目标、备份和构建结果后，再点「更新并重启」。

发布读取所选目录的当前内容，**包含未提交的变更**。应用没有自动拉取、自动监听或自动部署。SSH 使用实际主机名或 IPv4 地址，忽略本机 SSH 别名配置。远端命令以指定 SSH 账号的权限执行，不会自动提权。

## 注册站点

| 类型 | 构建与发布行为 | 注意事项 |
| --- | --- | --- |
| 服务器监控 | 调用 `deploy/build.sh` 和包内 `install.sh`，安装面板并验证 Nginx 与 HTTPS | 需要已经可用的 7DG 站点和 root 权限。应用和打包项目的站点域名必须一致 |
| 7DG 成绩中心 | 构建前端和后端，校验线上首页，更新静态资源与 JAR 并重启服务 | 重启会中断正在进行的同步，Flyway 可能迁移数据库，发布前先备份 |
| 静态网站 | 默认执行 `npm run build` 并上传 `dist`，先替换资源再更新入口文件 | 输出目录需包含 `index.html`。未覆盖的旧文件会保留 |
| Java 服务 | 按给定命令构建 JAR，核对服务启动路径后替换并重启 | 填写现有 JAR 的绝对路径和 systemd 服务名，可指定健康检查 URL |
| 自定义安装包 | 打包独立的输出目录，在远端临时目录运行其中的 `install.sh` | 安装、自检与回滚由自定义脚本负责。只运行可信的脚本 |

Linux 目标需要 Bash、tar、sha256sum 及常用 GNU 工具。其他网站也可以通过「添加网站」加入列表。请避免把源码根目录、数据库、配置密钥或 SSH 私钥作为构建产物。

## 登录探针

点击「连接探针」，核对显示的站点域名后输入 7DG 管理员账号。应用请求 `/api/auth/login` 与 `/monitor/api/status`，登录令牌仅保存在当前进程内存中。可从右上角菜单退出登录。

监控与 7DG 预设默认关联 `local`。其他站点可以通过「选择节点」绑定服务器。绑定仅影响展示，不修改 SSH 目标。连接后约每 10 秒更新一次指标，发布时记录已有读数，并尝试等到新的采样到达。探针离线或未出现新采样时仍需检查目标业务本身。

## 本机数据与回滚

- 网站设置位于 `~/Library/Application Support/FUTSU Publisher/sites.json`。构建命令会写入该文件，请勿在命令中嵌入凭据。
- SSH 密码按站点、主机、端口、账号和指纹保存在 macOS 钥匙串。切换到密钥登录或删除站点时，会尝试移除对应密码。应用重新签名后，钥匙串可能再次要求授权。
- 监控模板沿用 `/var/backups/fswl-monitor/`，手动回滚命令见部署日志。静态、7DG 与 Java 模板在远端登录用户的主目录创建 `futsu-backup-*`，`paths.txt` 记录文件编号和目标路径。
- 安装失败时脚本会尝试恢复文件和服务。若发布中途断线，请先在服务器检查服务与备份状态。文件回滚不会撤销数据库迁移。请定期检查备份占用。

## 测试

```bash
bash publisher/build.sh
bash publisher/Tests/test.sh
bash publisher/Tests/remote.sh
bash publisher/Tests/channel.sh
bash publisher/Tests/vault.sh
```

`test.sh` 使用临时的应用副本和模拟 HTTP 服务，检查资源定位、应用移动、权限与探针回报。`remote.sh` 在本机临时目录模拟校验、更新、重启失败和回滚。`channel.sh` 使用虚构密码，`vault.sh` 在钥匙串创建、读取、更新并移除随机测试项。

若同级存在 7DG 源码，使用 `bash publisher/Tests/test.sh --build` 额外执行两个项目的实际构建。测试已安装的应用资源可指定 `PUBLISHER_TEST_APP="/Applications/FUTSU 发布台.app"`，脚本会复制测试资源，不移动安装版本。
