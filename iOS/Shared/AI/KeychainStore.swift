// Khoá API trong Keychain, chia sẻ giữa app và bàn phím qua access group dùng chung.
// Access group thật có tiền tố Team ID ở đầu ("<TEAM>.com.seiko.viettelex.shared") và Team ID
// thay đổi theo cách ký app (App Store / sideload), nên không viết cứng: dò tiền tố lúc chạy
// bằng một mục "probe" ở access group mặc định, rồi thử các ứng viên theo thứ tự.
// Không bao giờ ghi khoá ra log hay đưa vào chuỗi chẩn đoán.
import Foundation
import Security

enum KeychainStore {
    private static let service = "com.seiko.viettelex.ai"
    private static let probeService = "com.seiko.viettelex.ai.probe"
    private static let sharedGroupSuffix = "com.seiko.viettelex.shared"
    private static let cachedGroupKey = "aiKeychainGroup"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppFlavor.appGroup) ?? .standard
    }

    // MARK: - Dò access group

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cachedTeamPrefix: String?
    private nonisolated(unsafe) static var teamPrefixProbed = false

    /// Tiền tố Team ID, đọc từ access group mặc định của một mục probe tự tạo.
    private static func teamPrefix() -> String? {
        lock.lock()
        defer { lock.unlock() }
        if teamPrefixProbed { return cachedTeamPrefix }
        teamPrefixProbed = true

        func probeAttributes() -> [String: Any]? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: probeService,
                kSecAttrAccount as String: "probe",
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let attrs = item as? [String: Any] else {
                return nil
            }
            return attrs
        }

        if probeAttributes() == nil {
            let add: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: probeService,
                kSecAttrAccount as String: "probe",
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                kSecValueData as String: Data("probe".utf8),
            ]
            _ = SecItemAdd(add as CFDictionary, nil)
        }

        guard let group = probeAttributes()?[kSecAttrAccessGroup as String] as? String,
              let dot = group.firstIndex(of: ".") else {
            return nil
        }
        let prefix = String(group[..<dot])
        cachedTeamPrefix = prefix.isEmpty ? nil : prefix
        return cachedTeamPrefix
    }

    /// Các access group ứng viên, theo thứ tự thử: nhóm đã cache lần trước (đã chứng minh
    /// dùng được), nhóm dùng chung suy từ Team ID, cuối cùng nil = access group mặc định
    /// (không chia sẻ được với bàn phím nhưng ít nhất app vẫn lưu/đọc được khoá).
    private static func candidateGroups() -> [String?] {
        var groups: [String?] = []
        if let cached = defaults.string(forKey: cachedGroupKey), !cached.isEmpty {
            groups.append(cached)
        }
        if let team = teamPrefix() {
            let shared = "\(team).\(sharedGroupSuffix)"
            if !groups.contains(where: { $0 == shared }) {
                groups.append(shared)
            }
        }
        groups.append(nil)
        return groups
    }

    private static func rememberWorkingGroup(_ group: String?) {
        guard let group, !group.isEmpty else { return }
        defaults.set(group, forKey: cachedGroupKey)
    }

    private static func baseQuery(account: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }

    // MARK: - API

    /// Lưu khoá cho một nhà cung cấp. Chuỗi rỗng = xoá khoá. Trả true nếu lưu/xoá xong.
    @discardableResult
    static func setKey(_ key: String, for id: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            deleteKey(for: id)
            return true
        }
        let data = Data(trimmed.utf8)
        for group in candidateGroups() {
            // Xoá bản cũ trong nhóm này trước để không kẹt errSecDuplicateItem.
            _ = SecItemDelete(baseQuery(account: id, group: group) as CFDictionary)
            var add = baseQuery(account: id, group: group)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecValueData as String] = data
            let status = SecItemAdd(add as CFDictionary, nil)
            if status == errSecSuccess {
                rememberWorkingGroup(group)
                return true
            }
            if status == errSecDuplicateItem {
                let update: [String: Any] = [kSecValueData as String: data]
                let updateStatus = SecItemUpdate(
                    baseQuery(account: id, group: group) as CFDictionary,
                    update as CFDictionary
                )
                if updateStatus == errSecSuccess {
                    rememberWorkingGroup(group)
                    return true
                }
            }
            // Nhóm này không dùng được (thiếu entitlement…) — thử ứng viên tiếp theo.
        }
        return false
    }

    /// Đọc khoá của một nhà cung cấp; nil nếu chưa lưu.
    static func key(for id: String) -> String? {
        for group in candidateGroups() {
            var query = baseQuery(account: id, group: group)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data,
               let value = String(data: data, encoding: .utf8), !value.isEmpty {
                rememberWorkingGroup(group)
                return value
            }
        }
        return nil
    }

    static func deleteKey(for id: String) {
        for group in candidateGroups() {
            _ = SecItemDelete(baseQuery(account: id, group: group) as CFDictionary)
        }
    }

    /// Khoá che bớt để hiện trên giao diện: "••••" + 4 ký tự cuối. nil nếu chưa có khoá.
    static func maskedKey(for id: String) -> String? {
        guard let value = key(for: id) else { return nil }
        guard value.count > 4 else { return "••••" }
        return "••••" + String(value.suffix(4))
    }

    /// Chuỗi chẩn đoán cho màn hình cài đặt/hỗ trợ: nhóm đã dò được chưa, và một vòng
    /// ghi → đọc → xoá bằng giá trị giả. Không chứa giá trị khoá thật nào.
    static func diagnostics() -> String {
        var lines: [String] = []
        if let team = teamPrefix() {
            lines.append("Access group dùng chung: \(team).\(sharedGroupSuffix)")
        } else {
            lines.append("Access group dùng chung: chưa dò được Team ID (dùng nhóm mặc định)")
        }
        if let cached = defaults.string(forKey: cachedGroupKey), !cached.isEmpty {
            lines.append("Nhóm đã cache: \(cached)")
        }

        let account = "__diagnostics__"
        let dummy = "diag-\(UUID().uuidString)"
        let wrote = setKey(dummy, for: account)
        let readBack = wrote ? key(for: account) : nil
        deleteKey(for: account)
        let deleted = key(for: account) == nil
        if wrote && readBack == dummy && deleted {
            lines.append("Thử ghi/đọc/xoá Keychain: OK")
        } else {
            lines.append("Thử ghi/đọc/xoá Keychain: LỖI (ghi: \(wrote ? "OK" : "hỏng"), "
                + "đọc lại: \(readBack == dummy ? "OK" : "hỏng"), xoá: \(deleted ? "OK" : "hỏng"))")
        }
        return lines.joined(separator: "\n")
    }
}
