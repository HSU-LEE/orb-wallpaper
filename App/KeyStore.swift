import Foundation
import Security

/// API 키를 macOS 키체인에 보관한다. 키는 다른 어디에도 저장하지 않는다.
enum KeyStore {
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "dev.orb-wallpaper.OrbWallpaper",
        kSecAttrAccount: "anthropic-api-key",
    ]

    static func load() -> String? {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// 성공하면 nil, 실패하면 이유.
    static func save(_ key: String) -> String? {
        if let problem = delete() { return problem }
        var query = item
        query[kSecValueData] = Data(key.utf8)
        return problem(SecItemAdd(query as CFDictionary, nil))
    }

    static func delete() -> String? {
        let status = SecItemDelete(item as CFDictionary)
        return status == errSecItemNotFound ? nil : problem(status)
    }

    private static func problem(_ status: OSStatus) -> String? {
        status == errSecSuccess ? nil : SecCopyErrorMessageString(status, nil) as String? ?? "키체인 오류 \(status)"
    }
}
