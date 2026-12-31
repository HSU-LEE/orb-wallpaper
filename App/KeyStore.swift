import Foundation
import Security

/// 키와 로그인 정보를 macOS 키체인에 보관한다. 다른 어디에도 저장하지 않는다.
struct KeyStore {
    var service = "dev.orb-wallpaper.OrbWallpaper"
    var account = "anthropic-api-key"

    private var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    func load() -> String? {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// 성공하면 nil, 실패하면 이유.
    func save(_ key: String) -> String? {
        if let problem = delete() { return problem }
        var query = item
        query[kSecValueData] = Data(key.utf8)
        return problem(SecItemAdd(query as CFDictionary, nil))
    }

    func delete() -> String? {
        let status = SecItemDelete(item as CFDictionary)
        return status == errSecItemNotFound ? nil : problem(status)
    }

    private func problem(_ status: OSStatus) -> String? {
        status == errSecSuccess ? nil : SecCopyErrorMessageString(status, nil) as String? ?? "키체인 오류 \(status)"
    }
}
