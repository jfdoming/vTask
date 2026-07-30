import Foundation
import Security

public actor KeychainTokenStore: CredentialStoring {
    private let service: String

    public init(service: String = "me.jfdoming.TaskHUD.vikunja-token") {
        self.service = service
    }

    public func token(for origin: ServerOrigin) throws -> String? {
        var query = baseQuery(for: origin)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  let token = String(data: data, encoding: .utf8),
                  !token.isEmpty
            else {
                throw CredentialStoreError.invalidStoredValue
            }
            return token
        case errSecItemNotFound:
            return nil
        default:
            throw CredentialStoreError.keychain(status)
        }
    }

    public func storeToken(_ token: String, for origin: ServerOrigin) throws {
        let sanitized = try Self.validatedToken(token)

        var attributes = baseQuery(for: origin)
        attributes[kSecValueData] = Data(sanitized.utf8)
        attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        switch addStatus {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let updates: [CFString: Any] = [
                kSecValueData: Data(sanitized.utf8),
                kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(
                baseQuery(for: origin) as CFDictionary,
                updates as CFDictionary
            )
            guard updateStatus == errSecSuccess else {
                throw CredentialStoreError.keychain(updateStatus)
            }
        default:
            throw CredentialStoreError.keychain(addStatus)
        }
    }

    public func removeToken(for origin: ServerOrigin) throws {
        let status = SecItemDelete(baseQuery(for: origin) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychain(status)
        }
    }

    private func baseQuery(for origin: ServerOrigin) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: origin.normalizedString,
            kSecAttrSynchronizable: false,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    nonisolated static func validatedToken(_ token: String) throws -> String {
        let sanitized = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sanitized.hasPrefix("tk_"), sanitized.count > 3 else {
            throw CredentialStoreError.invalidToken
        }
        return sanitized
    }
}
