import Foundation
import CryptoKit
import Security

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Kind: String, Codable, CaseIterable {
    case monitor, grades, web, java, custom
    var title: String {
        switch self {
        case .monitor: return "FUTSU 监控"
        case .grades: return "7DG 前后端"
        case .web: return "静态网站"
        case .java: return "Java 服务"
        case .custom: return "自定义安装包"
        }
    }
    var icon: String {
        switch self {
        case .monitor: return "waveform.path.ecg"
        case .grades: return "graduationcap.fill"
        case .web: return "globe"
        case .java: return "server.rack"
        case .custom: return "shippingbox.fill"
        }
    }
    var usesWeb: Bool { self == .web || self == .grades }
    var usesJar: Bool { self == .java || self == .grades }
    var builtIn: Bool { self == .grades || self == .monitor }
}

struct Site: Identifiable, Codable {
    var id = UUID()
    var name = ""
    var kind: Kind = .web
    var folder = ""
    var host = ""
    var port = "22"
    var user = "root"
    var key = ""
    var confirmed = false
    var usePassword = true
    var hasPassword = false
    var command = "npm run build"
    var output = "dist"
    var jar = "target/app.jar"
    var webRoot = ""
    var remoteJar = ""
    var unit = ""
    var health = ""
    var last = ""
    var node = ""
    var endpoint: String { "\(user)@\(host):\(port)" }
    var ready: Bool { confirmed && (!usePassword || hasPassword) }
    var identity: String { endpoint + " " + fingerprint }
    var account: String { id.uuidString + " " + identity }
    var keyData: Data? {
        let fields = key.split(whereSeparator: { $0.isWhitespace })
        guard fields.count >= 2, fields[0] == "ssh-ed25519",
              let data = Data(base64Encoded: String(fields[1])), data.count == 51,
              data.starts(with: [0,0,0,11] + Array("ssh-ed25519".utf8) + [0,0,0,32]) else { return nil }
        return data
    }
    var fingerprint: String {
        guard let data = keyData else { return "" }
        return "SHA256:" + Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
    var knownHost: String {
        let address = port == "22" ? host : "[\(host)]:\(port)"
        return "\(address) ssh-ed25519 \(keyData?.base64EncodedString() ?? "")\n"
    }

    static let domain = Bundle.main.object(forInfoDictionaryKey: "MonitorDomain") as? String ?? "monitor.example.invalid"
    static var configured: Bool { !domain.hasSuffix(".invalid") }

    static func defaults(root: URL) -> [Site] {
        var board = Site()
        board.name = "服务器监控"
        board.kind = .monitor
        board.host = Bundle.main.object(forInfoDictionaryKey: "InitialHost") as? String ?? ""
        board.key = Bundle.main.object(forInfoDictionaryKey: "InitialHostKey") as? String ?? ""
        board.folder = root.path
        board.unit = "fswl-monitor"
        board.node = "local"
        var grades = board
        grades.id = UUID()
        grades.name = "7DG 成绩中心"
        grades.kind = .grades
        grades.folder = root.deletingLastPathComponent().appendingPathComponent("7day_grades").path
        grades.output = "frontend/dist"
        grades.jar = "backend/target/seven-dg-backend-0.0.1-SNAPSHOT.jar"
        grades.webRoot = Bundle.main.object(forInfoDictionaryKey: "GradesRoot") as? String ?? "/var/www/grades/dist"
        grades.remoteJar = "/www/wwwroot/7dg-backend/" + grades.jar
        grades.unit = "seven-dg"
        grades.health = "http://127.0.0.1:8080/api/site-content"
        return [board, grades]
    }

    func validate(localOnly: Bool = false) throws {
        func match(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
        }
        func relative(_ s: String) -> Bool {
            !s.isEmpty && !s.hasPrefix("/") && !s.hasPrefix("-") &&
            !s.components(separatedBy: "/").contains(where: { $0 == ".." || $0 == "." || $0.isEmpty })
        }
        func remote(_ s: String) -> Bool {
            match(s, "^/[a-zA-Z0-9_./+-]+$") && relative(String(s.dropFirst())) && s.dropFirst().contains("/")
        }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, folder.hasPrefix("/"),
              FileManager.default.fileExists(atPath: folder + "/.") else { throw Failure("请填写名称并选择本机项目目录。") }
        if kind.usesWeb || kind == .custom {
            guard relative(output) else { throw Failure("产物目录请填写项目内的相对路径，如 dist。") }
        }
        if kind.usesJar && (!relative(jar) || !jar.hasSuffix(".jar")) { throw Failure("请填写项目内的 JAR 相对路径。") }
        if !kind.builtIn && command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Failure("请填写本机构建命令。") }
        if localOnly { return }
        guard match(host, "^[a-zA-Z0-9][a-zA-Z0-9.-]*$"), match(user, "^[a-zA-Z_][a-zA-Z0-9_.-]*$"),
              let number = UInt16(port), number > 0, String(number) == port else { throw Failure("请核对 SSH 主机名、用户名和端口。") }
        guard keyData != nil && confirmed else { throw Failure("请填写服务器 ED25519 公钥，并核对指纹。") }
        if kind.usesWeb && !remote(webRoot) { throw Failure("请填写服务器静态目录的完整路径，末尾不加斜线。") }
        if kind.usesJar {
            guard remote(remoteJar), remoteJar.hasSuffix(".jar"), match(unit, "^[a-zA-Z0-9][a-zA-Z0-9@._-]*$") else {
                throw Failure("请核对服务器 JAR 完整路径和 systemd 服务名。")
            }
            if !health.isEmpty && !match(health, "^https?://[a-zA-Z0-9.:/_-]+$") { throw Failure("健康检查地址需为不含参数的 HTTP 或 HTTPS 地址。") }
        }
    }
}

enum Vault {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "top.itfswl.publisher.ssh",
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }
    static func check(_ code: OSStatus) throws {
        if code != errSecSuccess { throw Failure("钥匙串操作失败（\(code)），请检查授权或重新保存密码。") }
    }
    static func save(_ password: String, _ account: String) throws {
        guard !password.isEmpty, password.utf8.count < 1024, !password.contains(where: { $0.isNewline || $0 == "\0" }) else {
            throw Failure("SSH 密码不能为空或包含换行符。")
        }
        var item = query(account)
        let data = [kSecValueData as String: Data(password.utf8)]
        item.merge(data) { _, value in value }
        let code = SecItemAdd(item as CFDictionary, nil)
        if code == errSecDuplicateItem { try check(SecItemUpdate(query(account) as CFDictionary, data as CFDictionary)) }
        else { try check(code) }
    }
    static func load(_ account: String) throws -> String {
        var item = query(account)
        item[kSecReturnData as String] = true
        var value: CFTypeRef?
        try check(SecItemCopyMatching(item as CFDictionary, &value))
        guard let data = value as? Data, let password = String(data: data, encoding: .utf8) else { throw Failure("无法读取已存密码。") }
        return password
    }
    static func remove(_ account: String) throws {
        let code = SecItemDelete(query(account) as CFDictionary)
        if code != errSecItemNotFound { try check(code) }
    }
}
