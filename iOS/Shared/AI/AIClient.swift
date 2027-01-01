// Gọi API AI theo cấu hình đã lưu: nhà cung cấp chính trước, lỗi thì tự chuyển dự phòng.
// Ba phương ngữ (OpenAI-compatible / Anthropic / Azure) dùng chung một đường ống.
// Không bao giờ ghi khoá API ra log.
import Foundation

/// Tốc độ/chất lượng việc cần làm — quyết định lấy model ở ô "nhanh" hay ô "mạnh".
enum AITaskSpeed {
    case fast
    case strong
}

struct AIResult {
    let text: String
    let providerName: String
    let model: String
}

enum AIClientError: Error, LocalizedError {
    case notConfigured
    case noKey(String)
    case http(Int, String)
    case network(String)
    case badResponse
    case empty

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Chưa cấu hình AI. Vào Cài đặt → AI để chọn nhà cung cấp, nhập khoá và chọn model."
        case .noKey(let providerName):
            return "Chưa nhập khoá API cho \(providerName)."
        case .http(let status, let detail):
            let base: String
            switch status {
            case 401, 403:
                base = "Khoá API không đúng hoặc không có quyền. Kiểm tra lại khoá đã nhập."
            case 402:
                base = "Tài khoản đã hết quota/số dư. Nạp thêm hoặc đổi nhà cung cấp khác."
            case 404:
                base = "Model không tồn tại hoặc địa chỉ máy chủ sai. Kiểm tra lại tên model."
            case 429:
                base = "Đang bị giới hạn tốc độ (gửi quá nhanh hoặc hết lượt miễn phí). Thử lại sau ít phút."
            case 500...599:
                base = "Máy chủ của nhà cung cấp đang lỗi (\(status)). Thử lại sau."
            default:
                base = "Máy chủ trả lỗi HTTP \(status)."
            }
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? base : "\(base) (\(trimmed))"
        case .network(let message):
            return "Không kết nối được: \(message)"
        case .badResponse:
            return "Máy chủ trả về dữ liệu không đọc được. Thử lại hoặc đổi model."
        case .empty:
            return "AI trả về nội dung rỗng. Thử lại nhé."
        }
    }
}

enum AIClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    // MARK: - API chính

    /// Gửi một yêu cầu chat theo cấu hình đã lưu: chính trước, lỗi thì dự phòng.
    static func complete(system: String, user: String, speed: AITaskSpeed) async throws -> AIResult {
        let config = AIConfigStore.load()
        var ids: [String] = []
        for id in [config.primaryID, config.fallbackID] {
            if let id, !id.isEmpty, !ids.contains(id) {
                ids.append(id)
            }
        }
        guard !ids.isEmpty else { throw AIClientError.notConfigured }

        var lastError: Error = AIClientError.notConfigured
        for id in ids {
            if Task.isCancelled { throw CancellationError() }
            guard let preset = ProviderCatalog.preset(id: id) else { continue }
            let providerConfig = config.config(for: id)
            do {
                let key = try requiredKey(preset: preset)
                var model = providerConfig.model(for: speed)
                if model.isEmpty {
                    model = try await fetchModels(preset: preset, config: providerConfig, key: key).first ?? ""
                }
                guard !model.isEmpty else { throw AIClientError.notConfigured }
                let text = try await chat(
                    preset: preset, config: providerConfig, key: key,
                    model: model, system: system, user: user, maxTokens: 2048
                )
                return AIResult(text: text, providerName: preset.displayName, model: model)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Lấy danh sách model từ máy chủ (GET {base}/models, đọc data[].id).
    /// Nhà cung cấp không có endpoint thì trả danh sách cố định trong danh mục.
    static func fetchModels(preset: ProviderPreset, config: AIProviderConfig, key: String?) async throws -> [String] {
        guard let modelsPath = preset.modelsPath else {
            return preset.staticModels
        }
        let base = config.resolvedBaseURL(preset: preset)
        guard !base.isEmpty, let url = URL(string: base + modelsPath) else {
            throw AIClientError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        applyHeaders(to: &request, preset: preset, key: key)

        let data = try await perform(request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            throw AIClientError.badResponse
        }
        var seen = Set<String>()
        var models: [String] = []
        for item in items {
            if let id = item["id"] as? String, !id.isEmpty, seen.insert(id).inserted {
                models.append(id)
            }
        }
        return models.sorted()
    }

    /// Kiểm tra kết nối bằng một câu chat ngắn ("ping").
    /// Trả dòng thông báo thành công kèm tên model đã dùng.
    static func testConnection(preset: ProviderPreset, config: AIProviderConfig, key: String?) async throws -> String {
        var model = config.model(for: .fast)
        if model.isEmpty {
            model = try await fetchModels(preset: preset, config: config, key: key).first ?? ""
        }
        guard !model.isEmpty else { throw AIClientError.notConfigured }
        _ = try await chat(
            preset: preset, config: config, key: key, model: model,
            system: "You are a connection test. Reply briefly.",
            user: "ping", maxTokens: 16
        )
        return "Kết nối OK — \(preset.displayName) · model \(model)"
    }

    // MARK: - Bên trong

    private static func requiredKey(preset: ProviderPreset) throws -> String? {
        guard preset.auth != .none else { return nil }
        guard let key = KeychainStore.key(for: preset.id), !key.isEmpty else {
            throw AIClientError.noKey(preset.displayName)
        }
        return key
    }

    private static func applyHeaders(to request: inout URLRequest, preset: ProviderPreset, key: String?) {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key, !key.isEmpty {
            switch preset.auth {
            case .bearer:
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            case .xAPIKey:
                request.setValue(key, forHTTPHeaderField: "x-api-key")
            case .apiKeyHeader:
                request.setValue(key, forHTTPHeaderField: "api-key")
            case .none:
                break
            }
        }
        if preset.adapter == .anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        if preset.id == "openrouter" {
            request.setValue("https://viettelex.local", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("VietTelex", forHTTPHeaderField: "X-Title")
        }
    }

    private static func chat(
        preset: ProviderPreset,
        config: AIProviderConfig,
        key: String?,
        model: String,
        system: String,
        user: String,
        maxTokens: Int
    ) async throws -> String {
        let base = config.resolvedBaseURL(preset: preset)
        guard !base.isEmpty else { throw AIClientError.notConfigured }

        let urlString: String
        let body: [String: Any]
        switch preset.adapter {
        case .openAICompatible:
            urlString = base + "/chat/completions"
            body = [
                "model": model,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user],
                ],
                "max_tokens": maxTokens,
            ]
        case .anthropic:
            urlString = base + "/messages"
            body = [
                "model": model,
                "max_tokens": maxTokens,
                "system": system,
                "messages": [
                    ["role": "user", "content": user],
                ],
            ]
        case .azureOpenAI:
            // model ở đây là tên deployment người dùng đã tạo trên Azure.
            urlString = base + "/chat/completions?api-version=2024-10-21"
            body = [
                "model": model,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user],
                ],
                "max_tokens": maxTokens,
            ]
        }

        guard let url = URL(string: urlString) else { throw AIClientError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyHeaders(to: &request, preset: preset, key: key)
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard request.httpBody != nil else { throw AIClientError.badResponse }

        let data = try await perform(request)
        let text = try parseChatResponse(data, adapter: preset.adapter)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIClientError.empty }
        return trimmed
    }

    /// Gửi request, kiểm tra mã HTTP, trả dữ liệu thô khi thành công.
    private static func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIClientError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.badResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AIClientError.http(http.statusCode, errorDetail(from: data))
        }
        return data
    }

    /// Rút thông điệp lỗi của máy chủ (error.message) nếu có; cắt ngắn, không chứa khoá.
    private static func errorDetail(from data: Data) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ""
        }
        var message = ""
        if let error = json["error"] as? [String: Any],
           let text = error["message"] as? String {
            message = text
        } else if let text = json["error"] as? String {
            message = text
        } else if let text = json["message"] as? String {
            message = text
        }
        return String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
    }

    private static func parseChatResponse(_ data: Data, adapter: AIAdapter) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIClientError.badResponse
        }
        switch adapter {
        case .anthropic:
            // content: [{type: "text", text: "…"}, …]
            guard let blocks = json["content"] as? [[String: Any]] else {
                throw AIClientError.badResponse
            }
            let parts = blocks.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            guard !parts.isEmpty else { throw AIClientError.empty }
            return parts.joined()
        case .openAICompatible, .azureOpenAI:
            // choices[0].message.content — thường là chuỗi, đôi khi là mảng phần tử.
            guard let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any] else {
                throw AIClientError.badResponse
            }
            if let content = message["content"] as? String {
                return content
            }
            if let parts = message["content"] as? [[String: Any]] {
                let texts = parts.compactMap { $0["text"] as? String }
                if !texts.isEmpty { return texts.joined() }
            }
            throw AIClientError.empty
        }
    }
}
