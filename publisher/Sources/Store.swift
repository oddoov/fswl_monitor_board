import SwiftUI

final class Store: ObservableObject {
    @Published var sites = [Site]()
    @Published var selection: UUID?
    @Published var editor: Site?
    @Published var problem: String?
    @Published var active: UUID?
    @Published var reports = [UUID: Report]()
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FUTSU Publisher/sites.json")
    private var loadFailed = false
    var busy: Bool { active != nil }
    var current: Site? { sites.first { $0.id == selection } }

    init() {
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                sites = try JSONDecoder().decode([Site].self, from: Data(contentsOf: file))
            } else {
                let path = Bundle.main.object(forInfoDictionaryKey: "InitialProject") as? String ?? ""
                sites = Site.defaults(root: URL(fileURLWithPath: path, isDirectory: true))
            }
            selection = sites.first?.id
        } catch {
            loadFailed = true
            problem = "无法加载 \(file.path)，已停止写入。\n\(error.localizedDescription)"
        }
    }

    private func persist(_ updated: [Site]) throws {
        if loadFailed { throw Failure("请先修复网站配置文件。") }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        sites = updated
    }

    let probe = Probe()

    func bind(_ node: String, to site: Site) {
        guard let i = sites.firstIndex(where: { $0.id == site.id }) else { return }
        var next = sites
        next[i].node = node
        do { try persist(next) } catch { problem = error.localizedDescription }
    }

    func save(_ draft: Site, password: String) throws {
        var site = draft
        try site.validate()
        if let key = site.keyData { site.key = "ssh-ed25519 " + key.base64EncodedString() }
        let old = sites.first { $0.id == site.id }
        if site.usePassword {
            if !password.isEmpty { try Vault.save(password, site.account) }
            else if old?.account != site.account || old?.hasPassword != true { throw Failure("请填写这个 SSH 账号的密码。") }
            site.hasPassword = true
        } else { site.hasPassword = false }
        var updated = sites
        if let i = updated.firstIndex(where: { $0.id == site.id }) {
            if old?.identity != site.identity || old?.folder != site.folder { site.last = "" }
            if old?.host != site.host { site.node = "" }
            updated[i] = site
        } else { updated.append(site) }
        try persist(updated)
        if let old, old.hasPassword && (old.account != site.account || !site.usePassword) {
            do { try Vault.remove(old.account) } catch { problem = "旧密码未能移除。\(error.localizedDescription)" }
        }
        reports[site.id] = nil
        selection = site.id
        editor = nil
    }

    func delete(_ site: Site) {
        do {
            if site.hasPassword { try Vault.remove(site.account) }
            try persist(sites.filter { $0.id != site.id })
            reports[site.id] = nil
            selection = sites.first?.id
        } catch { problem = error.localizedDescription }
    }

    func run(_ job: Job, on site: Site) {
        guard !busy else { return }
        active = site.id
        reports[site.id] = Report(job: job, step: job == .test ? 2 : 0)
        if job == .deploy, let node = probe.host(site.node) {
            reports[site.id]?.append("发布前 · " + node.description + "\n")
        }
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "FUTSU 网站发布")
        DispatchQueue.global(qos: .userInitiated).async {
            let engine = Engine(site: site, job: job, log: { message in
                DispatchQueue.main.async {
                    self.reports[site.id]?.append(message)
                }
            }, progress: { step in
                DispatchQueue.main.async { self.reports[site.id]?.step = step }
            })
            let result = Result { try engine.run() }
            DispatchQueue.main.async {
                ProcessInfo.processInfo.endActivity(activity)
                self.active = nil
                switch result {
                case .success(let message):
                    self.reports[site.id]?.outcome = true
                    self.reports[site.id]?.append("\n✓  " + message + "\n")
                    if job == .deploy, let i = self.sites.firstIndex(where: { $0.id == site.id }) {
                        if self.probe.connected && !site.node.isEmpty {
                            let reportID = self.reports[site.id]?.id
                            self.reports[site.id]?.append("等待发布后的探针采样…\n")
                            Task { @MainActor in
                                let line = await self.probe.checkAfterDeploy(site.node)
                                if reportID == self.reports[site.id]?.id { self.reports[site.id]?.append(line + "\n") }
                            }
                        }
                        var updated = self.sites
                        updated[i].last = Date.now.formatted(date: .numeric, time: .shortened) + "  ·  " + message
                        do { try self.persist(updated) }
                        catch { self.problem = "发布成功，但记录写入失败。\(error.localizedDescription)" }
                    }
                case .failure(let error):
                    self.reports[site.id]?.outcome = false
                    self.reports[site.id]?.append("\n✕  " + error.localizedDescription + "\n")
                }
            }
        }
    }
}

struct Report {
    let id = UUID()
    var job: Job
    var step: Int
    var outcome: Bool?
    var output = ""
    mutating func append(_ message: String) {
        output += message
        if output.utf8.count > 180000 { output = "…\n" + output.suffix(80000) }
    }
    var steps: [Int] {
        switch job {
        case .build: return [0,1]
        case .test: return [2]
        case .deploy: return [0,1,2,3]
        }
    }
}
