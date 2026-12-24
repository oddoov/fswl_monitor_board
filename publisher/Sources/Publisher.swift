import SwiftUI

@main
struct Publisher: App {
    @StateObject private var store = Store()
    var body: some Scene {
        Window("FUTSU 发布台", id: "main") {
            Workspace(store: store, probe: store.probe)
                .frame(minWidth: 850, minHeight: 610)
                .environment(\.locale, Locale(identifier: "zh-Hans"))
        }.defaultSize(width: 980, height: 698)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加网站") { store.editor = Site() }.keyboardShortcut("n").disabled(store.busy)
            }
        }
    }
}

struct Workspace: View {
    @ObservedObject var store: Store
    @ObservedObject var probe: Probe
    @State private var remove = false
    var body: some View {
        NavigationSplitView {
            List(selection: $store.selection) {
                Section("我的网站") {
                    ForEach(store.sites) { site in
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(site.name).fontWeight(.medium)
                                Text(site.host).font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 6)
                        } icon: {
                            Image(systemName: site.kind.icon)
                        }.tag(site.id)
                        .badge(store.active == site.id ? "进行中" : "")
                    }
                }
            }.listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                Button { store.editor = Site() } label: {
                    Label("添加网站", systemImage: "plus.circle.fill").frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }.buttonStyle(.borderless).disabled(store.busy).padding(10)
            }.navigationSplitViewColumnWidth(min: 195, ideal: 224, max: 300)
        } detail: {
            if let site = store.current {
                Dashboard(store: store, probe: probe, site: site)
                    .id(site.id)
                    .toolbar {
                        Button { store.editor = site } label: { Label("网站设置", systemImage: "slider.horizontal.3") }
                            .disabled(store.busy).help("网站设置")
                        Menu {
                            Button("在访达中显示项目") { NSWorkspace.shared.open(URL(fileURLWithPath: site.folder)) }
                            Link("打开监控面板", destination: URL(string:"https://\(Site.domain)/monitor/")!)
                            Link("项目源码 · AGPL-3.0", destination: URL(string:"https://github.com/oddoov/fswl_monitor_board")!)
                            if probe.connected { Button("退出探针登录") { probe.logout() } }
                            Divider()
                            Button("移除网站…", role: .destructive) { remove = true }.disabled(store.busy)
                        } label: { Label("更多", systemImage: "ellipsis.circle") }
                    }
            } else {
                ContentUnavailableView {
                    Label("选择网站", systemImage: "globe")
                } actions: { Button("添加网站") { store.editor = Site() }.disabled(store.busy) }
            }
        }
        .sheet(item: $store.editor) { site in Editor(store: store, draft: site) }
        .sheet(isPresented: $probe.showLogin) { ProbeLogin(probe: probe) }
        .alert("移除“\(store.current?.name ?? "")”？", isPresented: $remove) {
            Button("取消", role: .cancel) {}
            Button("移除",role: .destructive) { if let site = store.current { store.delete(site) } }
        } message: { Text("将删除本机配置和此网站的钥匙串密码。项目文件和线上网站会保留。") }
        .alert("发布台", isPresented: Binding(get: {store.problem != nil}, set: {_ in store.problem = nil})) {
            Button("好") {}
        } message: { Text(store.problem ?? "") }
        .task(id: probe.connected) {
            while probe.connected && !Task.isCancelled {
                await probe.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

struct Panel: ViewModifier {
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceTransparency) var solid
    func body(content: Content) -> some View {
        content.padding(.horizontal,18).padding(.vertical,15)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(solid ? 1 : 0.83), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.085)))
    }
}

struct Dashboard: View {
    @ObservedObject var store: Store
    @ObservedObject var probe: Probe
    let site: Site
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var report: Report? { store.reports[site.id] }
    var node: Snapshot.Node? { probe.host(site.node) }
    var primary: String {
        if !site.ready { return "设置 SSH" }
        if site.kind == .web { return "更新网站" }
        if site.kind == .custom { return "构建并安装" }
        return "更新并重启"
    }
    var destination: String {
        switch site.kind {
        case .monitor: return "\(Site.domain)/monitor/  ·  fswl-monitor"
        case .grades: return site.webRoot + "  ·  " + site.unit
        case .java: return site.unit + "  ·  " + site.remoteJar
        case .web: return site.webRoot
        case .custom: return site.output + "/install.sh"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                HStack(spacing: 16) {
                    Image(systemName: site.kind.icon).font(.system(size: 29, weight: .medium))
                        .foregroundStyle(.white).frame(width: 64,height: 64)
                        .background(LinearGradient(colors: site.kind == .grades ? [.indigo,.purple] : [.cyan,.blue], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 17))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(site.name).font(.largeTitle.bold()).tracking(-0.45).lineLimit(1)
                        Text(site.kind.title + "  ·  " + (site.ready ? "已配置" : "待配置 SSH")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if site.ready { store.run(.deploy,on: site) }
                        else { store.editor = site }
                    } label: {
                        Label(primary, systemImage: site.ready ? "arrow.up.circle.fill" : "key.fill").fontWeight(.semibold).padding(.horizontal, 6)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(store.busy)
                }
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text("发布配置").font(.title3.bold())
                        Spacer()
                        Button("编辑") { store.editor = site }.buttonStyle(.link).disabled(store.busy)
                    }
                    VStack(spacing: 12) {
                        row("folder","本机项目", (site.folder as NSString).abbreviatingWithTildeInPath)
                        Divider()
                        row("server.rack","目标主机",site.endpoint)
                        Divider()
                        row("arrow.triangle.2.circlepath","更新内容",destination)
                        if !site.last.isEmpty { Divider(); row("clock","上次发布",site.last) }
                    }.modifier(Panel())
                    HStack {
                        Button("仅构建") { store.run(.build,on: site) }.disabled(store.busy)
                        Button("测试连接") { store.run(.test,on: site) }.disabled(store.busy || !site.ready)
                        Spacer()
                        Label(site.usePassword ? (site.hasPassword ? "密码已存入钥匙串" : "密码仅存于本机钥匙串") : "SSH 密钥", systemImage: "lock.shield")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                probeSection
                if site.kind == .grades {
                    Label("重启会中断进行中的成绩同步。请先备份数据库，文件回滚不会撤销数据库迁移。", systemImage:"exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let report { console(report) }
                else {
                    VStack(alignment: .leading,spacing: 12) {
                        Text("发布流程").font(.title3.bold())
                        steps(nil).modifier(Panel())
                        Text("使用本机目录中的最新代码。构建失败时，线上版本保持不变。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: 780).padding(.horizontal,32).padding(.top,24).padding(.bottom,36).frame(maxWidth:.infinity)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32,dampingFraction: 1), value: report?.step)
    }

    func row(_ icon: String, _ name: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName:icon).frame(width: 18).foregroundStyle(.secondary)
            Text(name).fontWeight(.medium)
            Spacer()
            Text(value).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).textSelection(.enabled).help(value)
        }
    }

    var probeSection: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("服务器探针").font(.title3.bold())
                Spacer()
                if probe.connected {
                    Menu {
                        Button("解除绑定") { store.bind("",to:site) }
                        ForEach(probe.snapshot?.hosts ?? []) { host in
                            Button("\(host.name) · \(host.id)") { store.bind(host.id,to:site) }
                        }
                    } label: { Text(node == nil ? "选择节点" : "切换节点") }.fixedSize().disabled(store.busy)
                }
            }
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right").font(.title2)
                        .foregroundStyle(node == nil ? Color.secondary : node?.state == "正常" ? .green : .orange)
                    if let node {
                        Text(node.name).fontWeight(.semibold)
                        Text(node.state).foregroundStyle(node.state == "正常" ? Color.green : .orange)
                        Spacer()
                        if node.time > 0 {
                            Text("采样于 " + Date(timeIntervalSince1970: Double(node.time)/1000).formatted(date:.omitted,time:.standard))
                                .foregroundStyle(.secondary).font(.callout)
                        }
                    } else {
                        VStack(alignment:.leading,spacing:4) {
                            Text(probe.connected ? "节点监控" : "FUTSU 探针").fontWeight(.medium)
                            Text(probe.message.isEmpty ? (probe.connected ? "选择这个网站所在的服务器" : "连接后可查看实时负载和发布后的新采样") : probe.message)
                                .foregroundStyle(.secondary).font(.callout)
                        }
                        Spacer()
                        if !probe.connected { Button("连接探针") { probe.showLogin = true } }
                    }
                }
                if let node, node.online, let m = node.metrics {
                    HStack(spacing: 18) {
                        meter("CPU",m.cpu)
                        meter("内存",m.ram)
                        meter("磁盘",m.storage)
                    }
                }
            }.modifier(Panel())
        }
    }
    func meter(_ title:String, _ value:Double) -> some View {
        VStack {
            HStack { Text(title); Spacer(); Text(String(format:"%.1f%%",value)).monospacedDigit() }
            ProgressView(value: value,total:100).tint(value >= 90 ? .orange : .blue)
        }
    }
    func steps(_ report: Report?) -> some View {
        let labels = ["构建", "打包", "连接与上传", site.kind == .web ? "更新" : "安装与检查"]
        let visible = report?.steps ?? [0,1,2,3]
        return HStack(spacing: 8) {
            ForEach(visible,id:\.self) { i in
                let finished = report?.outcome == true || i < (report?.step ?? -1)
                let current = report?.step == i && !finished
                let failed = current && report?.outcome == false
                if current && !failed { ProgressView().controlSize(.small) }
                else {
                    Image(systemName: finished ? "checkmark.circle.fill" : failed ? "xmark.circle.fill" : "\(i+1).circle")
                        .foregroundStyle(finished ? Color.green : failed ? .red : .secondary).font(.title3)
                }
                Text(report?.job == .test ? "SSH 连接" : labels[i]).fontWeight(.medium)
                if i != visible.last { Rectangle().fill(.quaternary).frame(height:1) }
            }
        }
    }
    func console(_ report:Report) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(report.job.rawValue + (report.outcome == nil ? "中" : report.outcome == true ? "成功" : "失败")).font(.title3.bold())
                Spacer()
                Button("复制日志") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report.output, forType:.string)
                }.buttonStyle(.link)
            }
            steps(report)
            ScrollViewReader { scroll in
                ScrollView {
                    Text(report.output).font(.system(.callout, design: .monospaced)).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment:.leading).textSelection(.enabled)
                    Color.clear.frame(height:1).id("end")
                }.padding(14).frame(height: 195).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius:14))
                    .onChange(of: report.output,initial:true) { _,_ in scroll.scrollTo("end") }
            }
        }
    }
}
