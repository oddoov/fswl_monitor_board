import Foundation

final class Fixture: URLProtocol {
    static var code = 200
    static var now = 100000
    static var role = "ADMIN"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == Site.domain && url.scheme == "https")
        let body: String
        if url.path == "/api/auth/login" {
            precondition(request.httpMethod == "POST")
            body = #"{"accessToken":"sample","role":"\#(Self.role)"}"#
        } else {
            precondition(url.path == "/monitor/api/status" && request.value(forHTTPHeaderField:"Authorization") == "Bearer sample")
            Self.now += 5000
            body = """
            {"now":\(Self.now),"hosts":[{"name":"主节点","id":"local","state":"正常","time":\(Self.now),"issues":[],"metrics":{"cpu":14.3,"memory":10,"memoryTotal":20,"disk":50,"diskTotal":200}},{"name":"节点二","id":"edge","state":"离线","time":0,"metrics":null,"issues":[]}]}
            """
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url:url, statusCode: Self.code, httpVersion:nil, headerFields:nil)!, cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct Checks {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let original = Bundle.main.bundleURL
        precondition(original.lastPathComponent == "移动前 发布台.app")
        let cached = Bundle.main.resourceURL!.appendingPathComponent("package.sh")
        let moved = original.deletingLastPathComponent().appendingPathComponent("移动后 \(UUID()).app")
        precondition(fm.fileExists(atPath: cached.path))
        try fm.moveItem(at: original, to: moved)
        defer { try? fm.moveItem(at: moved, to: original) }
        precondition(!fm.fileExists(atPath: cached.path))
        for tool in [PublisherTool.package, .remote, .askPass] {
            let file = try tool.location()
            // proc_pidpath resolves /var to /private/var on macOS, while Bundle may preserve it.
            let expected = moved.appendingPathComponent("Contents/" + tool.rawValue)
            precondition(file.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path)
        }
        let package = try PublisherTool.package.location()
        let hidden = package.appendingPathExtension("missing")
        try fm.moveItem(at: package, to: hidden)
        do {
            _ = try PublisherTool.package.location()
            fatalError("Expected missing resource error")
        } catch let error as Failure {
            precondition(error.localizedDescription.contains("package.sh"))
        }
        try fm.moveItem(at: hidden, to: package)
        print("PASS running bundle move, both scripts, AskPass, missing file diagnostic")

        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).deletingLastPathComponent()
        var sites = Site.defaults(root:root)
        // Test a standalone checkout without relying on local SSH keys or a sibling 7DG checkout.
        for i in sites.indices {
            sites[i].host = "192.0.2.5"
            var fixtureKey = Data([0,0,0,11] + Array("ssh-ed25519".utf8) + [0,0,0,32])
            fixtureKey.append(Data(repeating: 42, count: 32))
            sites[i].key = "ssh-ed25519 " + fixtureKey.base64EncodedString()
            if i == 1 && !fm.fileExists(atPath: sites[i].folder) {
                if CommandLine.arguments.contains("--build") {
                    throw Failure("完整构建需要同级的 7DG 项目。")
                }
                sites[i].folder = root.path
            }
            precondition(sites[i].fingerprint.hasPrefix("SHA256:") && sites[i].fingerprint.count == 50)
            precondition(!sites[i].ready && (try? sites[i].validate()) == nil)
            sites[i].confirmed = true
            try sites[i].validate()
            let engine = Engine(site:sites[i],job:.build,log:{ print($0, terminator:"") },progress:{ _ in })
            let script = try String(contentsOf:PublisherTool.remote.location(),encoding:.utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath:"/bin/bash")
            process.arguments = ["-n","-c",engine.remoteCommand(script,"abc")]
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            if CommandLine.arguments.contains("--build") { print(try engine.run()) }
        }
        sites[1].webRoot = "/www/../etc"
        precondition((try? sites[1].validate()) == nil)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let probe = Probe(config:config)
        Fixture.role = "TEACHER"
        do { try await probe.login("sample","test"); fatalError("nonadmin login") } catch {}
        Fixture.role = "ADMIN"
        try await probe.login("sample","test")
        await probe.refresh()
        precondition(probe.host("local")?.metrics?.ram == 50 && probe.host("edge")?.online == false)
        let message = await probe.checkAfterDeploy("local")
        precondition(message.contains("14.3%") && message.contains("25.0%"))
        Fixture.code = 503
        await probe.refresh()
        precondition(probe.snapshot == nil && probe.connected)
        Fixture.code = 401
        await probe.refresh()
        precondition(!probe.connected)
        print("PASS profiles, command quoting, admin check, nodes, fresh sample, retry, expiry")
    }
}
