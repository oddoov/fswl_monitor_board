import SwiftUI

struct Snapshot: Decodable {
    let now: Int64
    let hosts: [Node]
    struct Node: Decodable, Identifiable {
        let id, name, state: String
        let time: Int64
        let metrics: Metrics?
        let issues: [String]
        var online: Bool { state == "正常" || state == "告警" }
        var description: String {
            var s = name + "  " + state
            if online, let m = metrics {
                s += String(format: "  CPU %.1f%%  内存 %.1f%%  磁盘 %.1f%%", m.cpu, m.ram, m.storage)
            }
            return s
        }
    }
    struct Metrics: Decodable {
        let cpu, memory, memoryTotal, disk, diskTotal: Double
        var ram: Double { 100 * memory / max(1, memoryTotal) }
        var storage: Double { 100 * disk / max(1, diskTotal) }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class Probe: ObservableObject {
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var connected = false
    @Published private(set) var message = ""
    @Published var showLogin = false
    private var token = ""
    private var generation = UUID()
    private let session: URLSession
    init(config: URLSessionConfiguration = .ephemeral) {
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 8
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }
    func host(_ id: String) -> Snapshot.Node? { snapshot?.hosts.first { $0.id == id } }

    @MainActor func login(_ username: String, _ password: String) async throws {
        struct Login: Decodable { let accessToken, role: String }
        var req = URLRequest(url: URL(string: "https://\(Site.domain)/api/auth/login")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["username":username, "password":password])
        let (data,response) = try await session.data(for: req)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("7DG 登录失败，请检查账号和服务状态。") }
        let user = try JSONDecoder().decode(Login.self, from: data)
        guard user.role == "ADMIN", !user.accessToken.isEmpty else { throw Failure("需要 7DG 管理员权限。") }
        generation = UUID()
        token = user.accessToken
        connected = true
        message = "正在读取探针…"
        showLogin = false
    }

    @MainActor func logout() {
        generation = UUID()
        token = ""
        connected = false
        snapshot = nil
        message = ""
    }

    @MainActor @discardableResult func refresh() async -> Snapshot? {
        guard connected else { return nil }
        let current = generation
        var req = URLRequest(url: URL(string:"https://\(Site.domain)/monitor/api/status?id=local&minutes=15")!)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data,response) = try await session.data(for: req)
            guard current == generation, !Task.isCancelled else { return nil }
            let code = (response as? HTTPURLResponse)?.statusCode
            if code == 401 || code == 403 {
                logout()
                message = "登录已失效或无权限"
                return nil
            }
            guard code == 200 else { throw Failure("探针服务不可用") }
            let next = try JSONDecoder().decode(Snapshot.self, from: data)
            if next.now >= (snapshot?.now ?? 0) { snapshot = next }
            message = ""
            return next
        } catch {
            if current == generation && !Task.isCancelled {
                snapshot = nil
                message = "暂时无法读取探针，将自动重试"
            }
            return nil
        }
    }

    @MainActor func checkAfterDeploy(_ id: String) async -> String {
        let current = generation
        var baseline: Int64?
        for _ in 0..<5 {
            guard current == generation else { break }
            if let reading = await refresh() {
                if baseline == nil { baseline = reading.now }
                if let node = reading.hosts.first(where: { $0.id == id }), node.online, node.time > baseline! {
                    return "发布后 · " + node.description
                }
            }
            try? await Task.sleep(for: .seconds(5))
        }
        return "未确认发布后的新采样，请在监控面板核对节点。"
    }
}
