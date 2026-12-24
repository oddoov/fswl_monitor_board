import Foundation
@main struct CheckVault {
    static func main() throws {
        let account = "local-test-" + UUID().uuidString
        let value = UUID().uuidString
        try Vault.save(value, account)
        defer { try? Vault.remove(account) }
        let first = try Vault.load(account)
        precondition(first == value)
        try Vault.save(value + "-2",account)
        let second = try Vault.load(account)
        precondition(second == value + "-2")
        try Vault.remove(account)
        precondition((try? Vault.load(account)) == nil)
        print("PASS temporary Keychain entry, update, cleanup")
    }
}
