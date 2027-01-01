// "Két" thông tin dùng thường xuyên: số điện thoại, địa chỉ, mẫu câu… để chèn nhanh từ bàn phím.
// Lưu JSON trong vùng chứa App Group (vault.json) để app và bàn phím cùng đọc/ghi;
// không có vùng chứa (chưa cấp quyền App Group) thì lùi về App Group defaults.
import Foundation

struct VaultItem: Codable, Identifiable, Equatable {
    var id: String
    var label: String
    var value: String
    var category: String
    var pinned: Bool
    /// Che bớt khi hiện trên bàn phím (chỉ hiện vài ký tự cuối), vẫn chèn đầy đủ khi chạm.
    var masked: Bool
    var sortOrder: Int
    /// Thời điểm sửa lần cuối (giây từ 1970).
    var updatedAt: Double

    init(
        id: String = UUID().uuidString,
        label: String,
        value: String,
        category: String = "Khác",
        pinned: Bool = false,
        masked: Bool = false,
        sortOrder: Int = 0,
        updatedAt: Double = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.category = category
        self.pinned = pinned
        self.masked = masked
        self.sortOrder = sortOrder
        self.updatedAt = updatedAt
    }

    // Giải mã khoan dung: JSON cũ thiếu trường mới vẫn đọc được.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Khác"
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        masked = try c.decodeIfPresent(Bool.self, forKey: .masked) ?? false
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    }
}

enum VaultStore {
    static let categories = ["Cá nhân", "Địa chỉ Nhật", "Công việc", "Mẫu câu", "Khác"]

    private static let defaultsKey = "vaultItems.v1"
    private static let legacyTemplatesKey = "userTemplates"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppFlavor.appGroup) ?? .standard
    }

    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppFlavor.appGroup)?
            .appendingPathComponent("vault.json")
    }

    static func load() -> [VaultItem] {
        if let url = fileURL,
           let data = try? Data(contentsOf: url),
           let items = try? JSONDecoder().decode([VaultItem].self, from: data) {
            return items
        }
        if let data = defaults.data(forKey: defaultsKey),
           let items = try? JSONDecoder().decode([VaultItem].self, from: data) {
            return items
        }
        return []
    }

    static func save(_ items: [VaultItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        if let url = fileURL {
            do {
                try data.write(to: url, options: [.atomic])
                // Đã ghi file thành công: bỏ bản dự phòng cũ để không "hồi sinh" dữ liệu cũ.
                defaults.removeObject(forKey: defaultsKey)
                return
            } catch {
                // Ghi file hỏng (hết dung lượng, quyền…) — lùi về defaults bên dưới.
            }
        }
        defaults.set(data, forKey: defaultsKey)
    }

    /// Chuyển mẫu câu cũ ("userTemplates" trong App Group) thành mục Vault, một lần duy nhất:
    /// chỉ chạy khi Vault đang trống. Định dạng cũ là [["label": …, "text": …]];
    /// cũng chấp nhận dạng mảng hai phần tử [label, text] cho chắc.
    static func migrateIfNeeded() {
        guard load().isEmpty else { return }
        guard let raw = defaults.object(forKey: legacyTemplatesKey) as? [Any], !raw.isEmpty else {
            return
        }
        var items: [VaultItem] = []
        for entry in raw {
            let label: String
            let text: String
            if let dict = entry as? [String: String] {
                label = dict["label"] ?? ""
                text = dict["text"] ?? ""
            } else if let pair = entry as? [String], pair.count >= 2 {
                label = pair[0]
                text = pair[1]
            } else {
                continue
            }
            let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { continue }
            items.append(VaultItem(
                label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                value: text,
                category: "Mẫu câu",
                sortOrder: items.count
            ))
        }
        guard !items.isEmpty else { return }
        save(items)
    }

    /// Thay các chỗ trống ngày/giờ trong mẫu bằng thời điểm hiện tại:
    /// {ngày} → 01/01/2027, {giờ} → 17:54, {date} → 2027-01-01.
    static func render(_ value: String) -> String {
        render(value, now: Date())
    }

    static func render(_ value: String, now: Date) -> String {
        func formatted(_ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = pattern
            return formatter.string(from: now)
        }
        return value
            .replacingOccurrences(of: "{ngày}", with: formatted("dd/MM/yyyy"))
            .replacingOccurrences(of: "{giờ}", with: formatted("HH:mm"))
            .replacingOccurrences(of: "{date}", with: formatted("yyyy-MM-dd"))
    }
}
