import SwiftUI

struct ProbeLogin: View {
    @ObservedObject var probe: Probe
    @State private var user = ""
    @State private var password = ""
    @State private var error = ""
    @State private var login: Task<Void, Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("连接 FUTSU 探针", systemImage: "waveform.path.ecg").font(.title2.bold())
            Text(Site.configured ? "使用 \(Site.domain) 管理员账号读取节点状态。登录仅在本次打开期间有效。" : "尚未配置主面板域名。请填写 deploy/site.local.json 后重新构建发布台。").foregroundStyle(.secondary).lineSpacing(3)
            TextField("7DG 管理员账号", text: $user)
            SecureField("7DG 登录密码", text: $password)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                if login != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { login?.cancel(); probe.showLogin = false }.keyboardShortcut(.cancelAction)
                Button("连接") {
                    login = Task {
                        do { try await probe.login(user,password) }
                        catch { self.error = error.localizedDescription }
                        password = ""
                        login = nil
                    }
                }.keyboardShortcut(.defaultAction).disabled(!Site.configured || login != nil || user.isEmpty || password.isEmpty)
            }
        }.controlSize(.large).textFieldStyle(.roundedBorder).padding(26).frame(width: 394)
    }
}
