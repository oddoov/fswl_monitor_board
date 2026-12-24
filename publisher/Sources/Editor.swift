import SwiftUI

struct Editor: View {
    @ObservedObject var store: Store
    @State var draft: Site
    @State private var password = ""
    @State private var error = ""
    @State private var page = 0
    @Environment(\.dismiss) private var dismiss
    var old: Site? { store.sites.first { $0.id == draft.id } }
    var stored: Bool { old?.hasPassword == true && old?.account == draft.account }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(old == nil ? "添加网站" : "网站设置").font(.title2.bold())
                Spacer()
                Picker("配置", selection: $page) {
                    Text("项目").tag(0)
                    Text("SSH 连接").tag(1)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 225)
            }.padding(22)
            Form {
                if page == 0 { project } else { connection }
            }.formStyle(.grouped)
            HStack(spacing: 12) {
                if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if page == 0 && (!draft.ready || old == nil) {
                    Button("下一步") {
                        do { try draft.validate(localOnly: true); page = 1 }
                        catch { self.error = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction)
                } else {
                    Button("保存") {
                        do { try store.save(draft, password: password) }
                        catch { self.error = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(20)
        }
        .frame(width: 636, height: 602)
        .onChange(of: draft.identity) { _, _ in draft.confirmed = false; password = "" }
        .onChange(of: draft.kind) { old, new in
            if new == .java && draft.command == "npm run build" { draft.command = "mvn clean package" }
            if old == .java && draft.command == "mvn clean package" { draft.command = "npm run build" }
        }
        .onChange(of: page) { _, _ in error = "" }
    }

    @ViewBuilder var project: some View {
        Section("本机项目") {
            TextField("网站名称", text: $draft.name, prompt: Text("例如  公司官网"))
            Picker("发布方式", selection: $draft.kind) {
                ForEach(Kind.allCases.filter { !$0.builtIn || $0 == old?.kind }, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }.disabled(old?.kind.builtIn == true)
            LabeledContent("项目目录") {
                Text(draft.folder.isEmpty ? "尚未选择" : draft.folder).lineLimit(1).truncationMode(.middle).help(draft.folder)
                Button("选择…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url { draft.folder = url.path }
                }
            }
        }
        if !draft.kind.builtIn {
            Section("本机构建") {
                TextField("构建命令", text: $draft.command, axis: .vertical).lineLimit(1...4)
                if draft.kind != .java { TextField("输出目录", text: $draft.output, prompt: Text("dist")) }
                if draft.kind == .java { TextField("JAR 文件", text: $draft.jar, prompt: Text("target/app.jar")) }
                Text(draft.kind == .custom ? "请使用独立的产物目录。服务器将在该目录运行 bash install.sh，重启和回滚由脚本负责。" : "命令在所选项目中执行，产物路径相对于项目目录。请勿在命令中填写密码。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        if draft.kind.usesWeb || draft.kind.usesJar {
            Section("服务器目标") {
                if draft.kind.usesWeb { TextField("静态目录", text: $draft.webRoot, prompt: Text("/var/www/example/dist")) }
                if draft.kind.usesJar {
                    TextField("现有 JAR", text: $draft.remoteJar, prompt: Text("/opt/example/app.jar"))
                    TextField("systemd 服务", text: $draft.unit, prompt: Text("example"))
                    TextField("健康检查", text: $draft.health, prompt: Text("可选，例 http://127.0.0.1:8080/health"))
                }
            }
        }
        if draft.kind.builtIn {
            Section("更新内容") {
                Text(draft.kind == .monitor ? "重新构建监控面板，使用项目自带的安装脚本备份并更新 \(Site.domain) 的 /monitor/，重启 fswl-monitor 并检查站点。" : "重新构建网页和后端，保留服务器 .env。重启可能中断成绩同步，Flyway 可能更新数据库，发布前请确认已有数据库备份。")
                    .foregroundStyle(.secondary).lineSpacing(3)
            }
        }
    }

    @ViewBuilder var connection: some View {
        Section("SSH 登录") {
            TextField("主机", text: $draft.host, prompt: Text("IP 或域名"))
            TextField("端口", text: $draft.port)
            TextField("用户名", text: $draft.user)
            Picker("登录方式", selection: $draft.usePassword) {
                Text("密码 · macOS 钥匙串").tag(true)
                Text("SSH 密钥 / 代理").tag(false)
            }
            if draft.usePassword {
                SecureField("SSH 密码", text: $password, prompt: Text(stored ? "已保存，留空沿用" : "保存在这台 Mac 的钥匙串"))
            } else if old?.hasPassword == true {
                Text("保存后会移除此网站的钥匙串密码。").foregroundStyle(.secondary)
            }
        }
        Section("服务器身份") {
            TextField("ED25519 主机公钥", text: $draft.key, prompt: Text("ssh-ed25519 AAAA…")).lineLimit(1)
            VStack(alignment: .leading, spacing: 5) {
                Text("在云厂商控制台查看主机公钥和指纹").foregroundStyle(.secondary)
                Text("cat /etc/ssh/ssh_host_ed25519_key.pub\nssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            }
            if !draft.fingerprint.isEmpty {
                Text(draft.fingerprint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Toggle("我已核对，指纹与目标服务器一致", isOn: $draft.confirmed).toggleStyle(.checkbox)
            } else if !draft.key.isEmpty {
                Text("请粘贴完整的 ED25519 公钥，不要粘贴私钥。").foregroundStyle(.red)
            }
        }
    }
}
