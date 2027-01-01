// Danh mục nhà cung cấp AI — dữ liệu thuần, dùng chung app + bàn phím.
// Thêm nhà cung cấp mới = thêm một dòng trong `ProviderCatalog.all`, không sửa logic gọi API:
// mọi nhà cung cấp nói một trong ba "phương ngữ" (adapter) và một trong bốn kiểu xác thực (auth).
import Foundation

/// Phương ngữ API của nhà cung cấp.
enum AIAdapter: String, Codable {
    /// Chuẩn OpenAI: POST {base}/chat/completions, GET {base}/models.
    case openAICompatible
    /// Anthropic Messages API: POST {base}/messages, header x-api-key + anthropic-version.
    case anthropic
    /// Azure OpenAI: POST {base}/chat/completions?api-version=…, header api-key, model = tên deployment.
    case azureOpenAI
}

/// Cách gửi khoá API trong header.
enum AIAuthStyle: String, Codable {
    case bearer       // Authorization: Bearer <key>
    case xAPIKey      // x-api-key: <key>
    case apiKeyHeader // api-key: <key> (Azure)
    case none         // chạy trên máy nhà, không cần khoá
}

/// Một vùng máy chủ của cùng một nhà cung cấp (quốc tế / Trung Quốc…).
struct ProviderRegion: Identifiable, Hashable {
    let id: String
    let title: String
    let baseURL: String
}

/// Một nhà cung cấp trong danh mục.
struct ProviderPreset: Identifiable, Hashable {
    let id: String
    let displayName: String
    let group: String
    let adapter: AIAdapter
    let baseURL: String
    let auth: AIAuthStyle
    /// Đường lấy danh sách model (thường "/models"). nil = không có endpoint, dùng `staticModels`.
    let modelsPath: String?
    /// Model cố định khi không lấy được từ máy chủ (hoặc không có endpoint).
    let staticModels: [String]
    /// Trang chính thức để lấy khoá API.
    let getKeyURL: String
    /// Các vùng máy chủ; rỗng = chỉ một địa chỉ `baseURL`.
    let regions: [ProviderRegion]
    let note: String?

    init(
        id: String,
        displayName: String,
        group: String,
        adapter: AIAdapter = .openAICompatible,
        baseURL: String,
        auth: AIAuthStyle = .bearer,
        modelsPath: String? = "/models",
        staticModels: [String] = [],
        getKeyURL: String,
        regions: [ProviderRegion] = [],
        note: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.group = group
        self.adapter = adapter
        self.baseURL = baseURL
        self.auth = auth
        self.modelsPath = modelsPath
        self.staticModels = staticModels
        self.getKeyURL = getKeyURL
        self.regions = regions
        self.note = note
    }
}

enum ProviderCatalog {
    /// Thứ tự nhóm hiện trên giao diện chọn nhà cung cấp.
    static let groups: [String] = [
        "Phổ biến",
        "Nhanh & model mở",
        "Cổng gộp",
        "Trên máy nhà",
        "Tuỳ chỉnh",
    ]

    static func preset(id: String) -> ProviderPreset? {
        all.first { $0.id == id }
    }

    static let all: [ProviderPreset] = [
        // MARK: - Phổ biến
        ProviderPreset(
            id: "openai", displayName: "OpenAI (ChatGPT)", group: "Phổ biến",
            baseURL: "https://api.openai.com/v1",
            getKeyURL: "https://platform.openai.com/api-keys"
        ),
        ProviderPreset(
            id: "gemini", displayName: "Google Gemini", group: "Phổ biến",
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            getKeyURL: "https://aistudio.google.com/apikey"
        ),
        ProviderPreset(
            id: "claude", displayName: "Claude (Anthropic)", group: "Phổ biến",
            adapter: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            auth: .xAPIKey,
            getKeyURL: "https://console.anthropic.com/settings/keys"
        ),
        ProviderPreset(
            id: "deepseek", displayName: "DeepSeek", group: "Phổ biến",
            baseURL: "https://api.deepseek.com",
            getKeyURL: "https://platform.deepseek.com/api_keys"
        ),
        ProviderPreset(
            id: "grok", displayName: "Grok (xAI)", group: "Phổ biến",
            baseURL: "https://api.x.ai/v1",
            getKeyURL: "https://console.x.ai/"
        ),
        ProviderPreset(
            id: "mistral", displayName: "Mistral AI", group: "Phổ biến",
            baseURL: "https://api.mistral.ai/v1",
            getKeyURL: "https://console.mistral.ai/api-keys/"
        ),
        ProviderPreset(
            id: "qwen", displayName: "Qwen (Alibaba)", group: "Phổ biến",
            baseURL: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
            getKeyURL: "https://bailian.console.alibabacloud.com/",
            regions: [
                ProviderRegion(id: "intl", title: "Quốc tế (Singapore)",
                               baseURL: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"),
                ProviderRegion(id: "cn", title: "Trung Quốc (Bắc Kinh)",
                               baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1"),
            ],
            note: "Khoá tạo ở vùng nào thì chọn đúng vùng đó."
        ),
        ProviderPreset(
            id: "kimi", displayName: "Kimi (Moonshot)", group: "Phổ biến",
            baseURL: "https://api.moonshot.ai/v1",
            getKeyURL: "https://platform.moonshot.ai/console/api-keys",
            regions: [
                ProviderRegion(id: "intl", title: "Quốc tế",
                               baseURL: "https://api.moonshot.ai/v1"),
                ProviderRegion(id: "cn", title: "Trung Quốc",
                               baseURL: "https://api.moonshot.cn/v1"),
            ],
            note: "Khoá tạo ở vùng nào thì chọn đúng vùng đó."
        ),
        ProviderPreset(
            id: "glm", displayName: "GLM (Zhipu / Z.ai)", group: "Phổ biến",
            baseURL: "https://api.z.ai/api/paas/v4",
            getKeyURL: "https://z.ai/manage-apikey/apikey-list",
            regions: [
                ProviderRegion(id: "intl", title: "Quốc tế (Z.ai)",
                               baseURL: "https://api.z.ai/api/paas/v4"),
                ProviderRegion(id: "cn", title: "Trung Quốc (BigModel)",
                               baseURL: "https://open.bigmodel.cn/api/paas/v4"),
            ],
            note: "Khoá tạo ở vùng nào thì chọn đúng vùng đó."
        ),
        ProviderPreset(
            id: "minimax", displayName: "MiniMax", group: "Phổ biến",
            baseURL: "https://api.minimax.io/v1",
            getKeyURL: "https://platform.minimax.io/user-center/basic-information/interface-key",
            regions: [
                ProviderRegion(id: "intl", title: "Quốc tế",
                               baseURL: "https://api.minimax.io/v1"),
                ProviderRegion(id: "cn", title: "Trung Quốc",
                               baseURL: "https://api.minimaxi.com/v1"),
            ],
            note: "Khoá tạo ở vùng nào thì chọn đúng vùng đó."
        ),
        ProviderPreset(
            id: "cohere", displayName: "Cohere", group: "Phổ biến",
            baseURL: "https://api.cohere.ai/compatibility/v1",
            getKeyURL: "https://dashboard.cohere.com/api-keys"
        ),
        ProviderPreset(
            id: "perplexity", displayName: "Perplexity", group: "Phổ biến",
            baseURL: "https://api.perplexity.ai",
            modelsPath: nil,
            staticModels: ["sonar", "sonar-pro"],
            getKeyURL: "https://www.perplexity.ai/settings/api"
        ),

        // MARK: - Nhanh & model mở
        ProviderPreset(
            id: "groq", displayName: "Groq", group: "Nhanh & model mở",
            baseURL: "https://api.groq.com/openai/v1",
            getKeyURL: "https://console.groq.com/keys"
        ),
        ProviderPreset(
            id: "cerebras", displayName: "Cerebras", group: "Nhanh & model mở",
            baseURL: "https://api.cerebras.ai/v1",
            getKeyURL: "https://cloud.cerebras.ai/"
        ),
        ProviderPreset(
            id: "together", displayName: "Together AI", group: "Nhanh & model mở",
            baseURL: "https://api.together.xyz/v1",
            getKeyURL: "https://api.together.ai/settings/api-keys"
        ),
        ProviderPreset(
            id: "fireworks", displayName: "Fireworks AI", group: "Nhanh & model mở",
            baseURL: "https://api.fireworks.ai/inference/v1",
            getKeyURL: "https://fireworks.ai/account/api-keys"
        ),
        ProviderPreset(
            id: "nvidia-nim", displayName: "NVIDIA NIM", group: "Nhanh & model mở",
            baseURL: "https://integrate.api.nvidia.com/v1",
            getKeyURL: "https://build.nvidia.com/settings/api-keys"
        ),
        ProviderPreset(
            id: "huggingface", displayName: "Hugging Face", group: "Nhanh & model mở",
            baseURL: "https://router.huggingface.co/v1",
            getKeyURL: "https://huggingface.co/settings/tokens",
            note: "Dùng access token (quyền Read) làm khoá."
        ),
        ProviderPreset(
            id: "sambanova", displayName: "SambaNova", group: "Nhanh & model mở",
            baseURL: "https://api.sambanova.ai/v1",
            getKeyURL: "https://cloud.sambanova.ai/apis"
        ),

        // MARK: - Cổng gộp
        ProviderPreset(
            id: "openrouter", displayName: "OpenRouter", group: "Cổng gộp",
            baseURL: "https://openrouter.ai/api/v1",
            getKeyURL: "https://openrouter.ai/settings/keys",
            note: "Một khoá dùng được model của nhiều hãng."
        ),
        ProviderPreset(
            id: "azure-openai", displayName: "Azure OpenAI", group: "Cổng gộp",
            adapter: .azureOpenAI,
            baseURL: "",
            auth: .apiKeyHeader,
            modelsPath: nil,
            getKeyURL: "https://portal.azure.com/",
            note: "Nhập tên resource Azure của bạn; ô model điền tên deployment (không phải tên model gốc)."
        ),

        // MARK: - Trên máy nhà
        ProviderPreset(
            id: "ollama", displayName: "Ollama (máy nhà)", group: "Trên máy nhà",
            baseURL: "http://localhost:11434/v1",
            auth: .none,
            getKeyURL: "https://ollama.com/download",
            note: "Chạy trên máy tính của bạn; điện thoại phải cùng mạng và sửa địa chỉ thành IP của máy tính."
        ),
        ProviderPreset(
            id: "lm-studio", displayName: "LM Studio (máy nhà)", group: "Trên máy nhà",
            baseURL: "http://localhost:1234/v1",
            auth: .none,
            getKeyURL: "https://lmstudio.ai/download",
            note: "Bật Local Server trong LM Studio; điện thoại phải cùng mạng và sửa địa chỉ thành IP của máy tính."
        ),

        // MARK: - Tuỳ chỉnh
        ProviderPreset(
            id: "custom", displayName: "Tuỳ chỉnh (OpenAI-compatible)", group: "Tuỳ chỉnh",
            baseURL: "",
            getKeyURL: "",
            note: "Nhập địa chỉ máy chủ tương thích OpenAI của riêng bạn, ví dụ https://example.com/v1"
        ),
    ]
}
