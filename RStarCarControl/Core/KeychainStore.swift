import Foundation
import Security

/// 通用 Keychain 持久化封装（kSecClassGenericPassword）。
/// 默认 service 为 `rstar_lic`（授权票据、卡密、卡号与在线时间戳），
/// 属性 kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly 保证绑定本机、不随备份迁移。
final class KeychainStore {
    static let shared = KeychainStore()

    let defaultService = "rstar_lic"
    private let lock = NSLock()

    private init() {}

    private func baseQuery(service: String, account: String) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    @discardableResult
    func setString(_ value: String?, account: String, service: String? = nil) -> Bool {
        let svc = service ?? defaultService
        lock.lock()
        defer { lock.unlock() }
        guard let value = value else {
            return delete(account: account, service: svc)
        }
        guard let data = value.data(using: .utf8) else { return false }
        let query = baseQuery(service: svc, account: account)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
        ]
        var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    func getString(account: String, service: String? = nil) -> String? {
        let svc = service ?? defaultService
        lock.lock()
        defer { lock.unlock() }
        var query = baseQuery(service: svc, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func getInt64(account: String, service: String? = nil) -> Int64 {
        guard let s = getString(account: account, service: service), let v = Int64(s) else { return 0 }
        return v
    }

    @discardableResult
    func setInt64(_ value: Int64, account: String, service: String? = nil) -> Bool {
        return setString(String(value), account: account, service: service)
    }

    @discardableResult
    func delete(account: String, service: String? = nil) -> Bool {
        let svc = service ?? defaultService
        lock.lock()
        defer { lock.unlock() }
        let query = baseQuery(service: svc, account: account)
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    func clearService(_ service: String? = nil) {
        let svc = service ?? defaultService
        lock.lock()
        defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svc,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
