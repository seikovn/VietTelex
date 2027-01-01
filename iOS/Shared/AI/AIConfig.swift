// Cấu hình AI người dùng đã chọn — lưu JSON trong App Group để app và bàn phím cùng đọc.
// Khoá API KHÔNG nằm ở đây (xem KeychainStore); file này chỉ giữ lựa chọn nhà cung cấp/model.
import Foundation

/// Cấu hình riêng của một nhà cung cấp.
struct AIProviderConfig: Codable, Equatable {
    /// Vùng máy chủ đã chọn (ProviderRegion.id); nil = vùng đầu tiên của preset.
    var regionID: String?
    /// Địa chỉ máy chủ người dùng tự nhập (nhà cung cấp "Tuỳ chỉnh", hoặc sửa IP máy nhà).
    /// Có giá trị thì thắng địa chỉ của preset/vùng.
    var customBaseURL: String?
    /// Tên resource Azure OpenAI (chỉ dùng cho preset azure-openai).
    var azureResource: String?
    /// Model cho việc nhanh/nhẹ (sửa lỗi, dịch ngắn…).
    var fastModel: String = ""
    /// Model cho việc cần chất lượng (viết lại, email, giải thích ngữ pháp…).
    var strongModel: String = ""
    /// Ghim lên đầu danh sách nhà cung cấp.
    var pinned: Bool = false

    init(
        regionID: String? = nil,
        customBaseURL: String? = nil,
        azureResource: String? = nil,
        fastModel: String = "",
        strongModel: String = "",
        pinned: Bool = false
    ) {
        self.regionID = regionID
        self.customBaseURL = customBaseURL
        self.azureResource = azureResource
        self.fastModel = fastModel
        self.strongModel = strongModel
        self.pinned = pinned
    }

    // Giải mã khoan dung: JSON cũ thiếu trường mới vẫn đọc được, lấy giá trị mặc định.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        regionID = try c.decodeIfPresent(String.self, forKey: .regionID)
        customBaseURL = try c.decodeIfPresent(String.self, forKey: .customBaseURL)
        azureResource = try c.decodeIfPresent(String.self, forKey: .azureResource)
        fastModel = try c.decodeIfPresent(String.self, forKey: .fastModel) ?? ""
        strongModel = try c.decodeIfPresent(String.self, forKey: .strongModel) ?? ""
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    }
}

extension AIProviderConfig {
    /// Địa chỉ máy chủ thực dùng cho preset này, đã bỏ dấu "/" ở cuối.
    /// Thứ tự ưu tiên: địa chỉ tự nhập > resource Azure > vùng đã chọn > địa chỉ mặc định của preset.
    func resolvedBaseURL(preset: ProviderPreset) -> String {
        func cleaned(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            while t.hasSuffix("/") { t.removeLast() }
            return t
        }

        if let custom = customBaseURL, !cleaned(custom).isEmpty {
            return cleaned(custom)
        }
        if preset.adapter == .azureOpenAI {
            let resource = (azureResource ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !resource.isEmpty else { return "" }
            // Người dùng có thể dán cả URL đầy đủ thay vì chỉ tên resource.
            if resource.hasPrefix("http://") || resource.hasPrefix("https://") {
                return cleaned(resource)
            }
            return "https://\(resource).openai.azure.com/openai/v1"
        }
        if let regionID,
           let region = preset.regions.first(where: { $0.id == regionID }) {
            return cleaned(region.baseURL)
        }
        return cleaned(preset.baseURL)
    }

    /// Model cho một tốc độ việc; ô trống thì mượn ô còn lại.
    func model(for speed: AITaskSpeed) -> String {
        let fast = fastModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let strong = strongModel.trimmingCharacters(in: .whitespacesAndNewlines)
        switch speed {
        case .fast: return fast.isEmpty ? strong : fast
        case .strong: return strong.isEmpty ? fast : strong
        }
    }
}

/// Lệnh AI người dùng tự tạo (tên + câu lệnh mẫu).
struct AICustomCommand: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var prompt: String

    init(id: String = UUID().uuidString, title: String, prompt: String) {
        self.id = id
        self.title = title
        self.prompt = prompt
    }
}

/// Toàn bộ cấu hình AI.
struct AIConfig: Codable, Equatable {
    /// Nhà cung cấp chính (ProviderPreset.id).
    var primaryID: String?
    /// Nhà cung cấp dự phòng khi chính lỗi.
    var fallbackID: String?
    /// Cấu hình theo từng nhà cung cấp, khoá = ProviderPreset.id.
    var providers: [String: AIProviderConfig] = [:]
    var customCommands: [AICustomCommand] = []

    init(
        primaryID: String? = nil,
        fallbackID: String? = nil,
        providers: [String: AIProviderConfig] = [:],
        customCommands: [AICustomCommand] = []
    ) {
        self.primaryID = primaryID
        self.fallbackID = fallbackID
        self.providers = providers
        self.customCommands = customCommands
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        primaryID = try c.decodeIfPresent(String.self, forKey: .primaryID)
        fallbackID = try c.decodeIfPresent(String.self, forKey: .fallbackID)
        providers = try c.decodeIfPresent([String: AIProviderConfig].self, forKey: .providers) ?? [:]
        customCommands = try c.decodeIfPresent([AICustomCommand].self, forKey: .customCommands) ?? []
    }

    /// Cấu hình của một nhà cung cấp; chưa từng chỉnh thì trả mặc định rỗng.
    func config(for providerID: String) -> AIProviderConfig {
        providers[providerID] ?? AIProviderConfig()
    }
}

/// Đọc/ghi AIConfig trong App Group defaults.
enum AIConfigStore {
    private static let key = "aiProviderConfig.v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppFlavor.appGroup) ?? .standard
    }

    static func load() -> AIConfig {
        guard let data = defaults.data(forKey: key),
              let config = try? JSONDecoder().decode(AIConfig.self, from: data) else {
            return AIConfig()
        }
        return config
    }

    static func save(_ config: AIConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: key)
    }
}
