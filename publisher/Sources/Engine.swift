import Foundation
import CryptoKit

enum Job: String {
    case build = "仅构建"
    case test = "测试连接"
    case deploy = "发布"
}

// Bundle.main retains the launch path after a Finder move. Ask the kernel
// where this running executable lives each time we need a sibling file.
enum PublisherTool: String {
    case package = "Resources/package.sh"
    case remote = "Resources/remote.sh"
    case askPass = "MacOS/AskPass"

    func location() throws -> URL {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(getpid(), &path, UInt32(path.count)) > 0 else {
            throw Failure("无法定位正在运行的发布台。请退出后从新的安装位置重新打开。")
        }
        let contents = URL(fileURLWithPath: String(cString: path))
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = contents.appendingPathComponent(rawValue)
        let fm = FileManager.default
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              fm.isReadableFile(atPath: file.path),
              self != .askPass || fm.isExecutableFile(atPath: file.path) else {
            throw Failure("无法使用发布台组件 \(file.lastPathComponent)。请退出并重新打开完整的 FUTSU 发布台.app。若仍失败，请重新安装。")
        }
        return file
    }
}

struct Engine {
    let site: Site
    let job: Job
    let log: (String) -> Void
    let progress: (Int) -> Void
    var environment: [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let env = ["PATH":path, "HOME":home, "LANG":"en_US.UTF-8", "USER":NSUserName(), "TMPDIR":NSTemporaryDirectory()]
        return env
    }

    func run() throws -> String {
        try site.validate(localOnly: job == .build)
        if job == .deploy && site.kind.builtIn && !Site.configured {
            throw Failure("请填写 deploy/site.local.json 并重新构建发布台。")
        }
        let fm = FileManager.default
        let work = URL(fileURLWithPath: "/private/tmp/futsu-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        var archive: URL?
        var digest = ""
        // Keep the remote script in memory for the whole build, even if the
        // application is moved again while npm or Maven is running.
        let install = job == .deploy ? try String(contentsOf: PublisherTool.remote.location(), encoding: .utf8) : nil
        if job != .test {
            progress(0)
            log("正在构建  \(site.folder)\n")
            let package = work.appendingPathComponent("package.sh")
            try fm.copyItem(at: PublisherTool.package.location(), to: package)
            let command = [package.path, site.kind.rawValue, work.path, site.command, site.output, site.jar]
            try execute("/bin/bash", command, in: URL(fileURLWithPath: site.folder), env: environment)
            progress(1)
            let file = work.appendingPathComponent("bundle.tgz")
            let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
            digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            let size = ByteCountFormatter.string(fromByteCount: Int64(bytes.count), countStyle: .file)
            log("打包完成  \(size)\nSHA-256  \(digest)\n")
            if job == .build { return "本地构建通过，未连接服务器" }
            archive = file
        }
        progress(2)
        log("连接  \(site.endpoint)\n")
        let known = work.appendingPathComponent("known_hosts")
        try site.knownHost.write(to: known, atomically: true, encoding: .utf8)
        var env = environment
        var options = ["-F","/dev/null","-T","-p",site.port,"-o","ConnectTimeout=20","-o","ServerAliveInterval=15",
                       "-o","ServerAliveCountMax=4","-o","StrictHostKeyChecking=yes","-o","HostKeyAlgorithms=ssh-ed25519",
                       "-o","GlobalKnownHostsFile=/dev/null","-o","UserKnownHostsFile=\(known.path)","-o","UpdateHostKeys=no",
                       "-o","NumberOfPasswordPrompts=1","-o","ForwardAgent=no"]
        var password: String?
        var listener: Int32 = -1
        defer { if listener >= 0 { close(listener) } }
        if site.usePassword {
            let askPass = try PublisherTool.askPass.location()
            password = try Vault.load(site.account)
            let socket = work.appendingPathComponent("prompt").path
            listener = begin_prompt(socket)
            guard listener >= 0 else { throw Failure("无法创建本机密码通道。") }
            env["SSH_ASKPASS"] = askPass.path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = "local"
            env["FUTSU_PROMPT"] = socket
            options += ["-o","PreferredAuthentications=password","-o","PubkeyAuthentication=no"]
        } else {
            env["SSH_AUTH_SOCK"] = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]
            options += ["-o","BatchMode=yes","-o","PreferredAuthentications=publickey"]
        }
        options += ["\(site.user)@\(site.host)"]
        if let install {
            options.append(remoteCommand(install, digest))
        } else {
            options.append("printf 'SSH OK\\n'")
        }
        try execute("/usr/bin/ssh", options, in: work, env: env, input: archive, listener: listener, password: password)
        return job == .test ? "SSH 连接成功" : "发布成功 · " + digest.prefix(12)
    }

    func remoteCommand(_ script: String, _ digest: String) -> String {
        let args = [script, "--", site.kind.rawValue, digest, site.kind.usesWeb ? site.webRoot : "",
                    site.kind.usesJar ? site.remoteJar : "", site.kind.usesJar ? site.unit : "", site.kind.usesJar ? site.health : "", Site.domain]
        return "bash -c " + args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    }

    private func execute(_ path: String, _ args: [String], in directory: URL, env: [String:String],
                         input: URL? = nil, listener: Int32 = -1, password: String? = nil) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.environment = env
        task.currentDirectoryURL = directory
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = try input.map { try FileHandle(forReadingFrom: $0) } ?? FileHandle.nullDevice
        try task.run()
        let group = DispatchGroup()
        if let password {
            let pid = task.processIdentifier
            DispatchQueue.global().async(group: group) {
                answer_prompt(listener, pid, password)
                shutdown(listener, SHUT_RDWR)
            }
        }
        var pending = Data()
        func output(_ data: Data) {
            var line = String(decoding: data, as: UTF8.self)
            if let password { line = line.replacingOccurrences(of: password, with: "••••") }
            if input != nil && line.contains("传输校验通过") { progress(3) }
            log(line)
        }
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            if let end = pending.lastIndex(of: 10) {
                output(pending[...end])
                pending.removeSubrange(...end)
            } else if pending.count > 65536 {
                output(pending)
                pending = Data()
            }
        }
        if !pending.isEmpty { output(pending) }
        task.waitUntilExit()
        if listener >= 0 { shutdown(listener, SHUT_RDWR); group.wait() }
        if task.terminationStatus == 255 && path == "/usr/bin/ssh" {
            throw Failure("SSH 未正常结束。请检查主机指纹及登录方式。若已开始安装，请先核对远端状态。")
        }
        guard task.terminationStatus == 0 else { throw Failure("操作失败，退出码 \(task.terminationStatus)。请查看上方日志。") }
    }
}
