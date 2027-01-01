// Trang "AI & Kho dán" (MVP AI, 01/01/2027): nhà cung cấp AI (key ở Keychain, model nhanh/mạnh,
// chính/dự phòng), lệnh AI tự tạo, kho dán nhanh và chẩn đoán. Trang được push từ tab Tính Năng
// (FeaturePage.ai) nên không có NavigationStack riêng. Cấu hình ghi qua AIConfigStore sau mỗi thay
// đổi; API key chỉ nằm trong Keychain (KeychainStore), không ghi vào cấu hình.
import Foundation
import SwiftUI
import UIKit

struct AISettingsView: View {
    @State private var config = AIConfig()
    @State private var query = ""

    // Lệnh AI của tôi — bản nháp cho sheet thêm/sửa.
    @State private var showCommandEditor = false
    @State private var editingCommandID: String?
    @State private var draftCommandTitle = ""
    @State private var draftCommandPrompt = ""

    // Kho dán nhanh.
    @State private var vaultItems: [VaultItem] = []
    @State private var vaultCategory: String?          // nil = Tất cả
    @State private var showVaultEditor = false
    @State private var editingVaultID: String?
    @State private var draftVaultLabel = ""
    @State private var draftVaultValue = ""
    @State private var draftVaultCategory = ""
    @State private var draftVaultPinned = false
    @State private var draftVaultMasked = false

    @State private var diagnosticsText = ""

    /// Binding cấu hình tự lưu mỗi lần ghi — trang chi tiết nhà cung cấp dùng chung.
    private var configBinding: Binding<AIConfig> {
        Binding(get: { config }, set: { config = $0; AIConfigStore.save($0) })
    }

    var body: some View {
        List {
            providerSections
            customCommandsSection
            vaultSection
            diagnosticsSection
        }
        .navigationTitle("AI & Kho dán")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Tìm nhà cung cấp AI…")
        .onAppear {
            config = AIConfigStore.load()
            VaultStore.migrateIfNeeded()
            vaultItems = VaultStore.load()
            runDiagnostics()
        }
        .sheet(isPresented: $showCommandEditor) { commandEditor }
        .sheet(isPresented: $showVaultEditor) { vaultEditor }
    }

    // MARK: - Nhà cung cấp AI

    private func matches(_ preset: ProviderPreset) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return preset.displayName.localizedCaseInsensitiveContains(q)
            || preset.id.localizedCaseInsensitiveContains(q)
    }

    private func providers(in group: String) -> [ProviderPreset] {
        ProviderCatalog.all
            .filter { $0.group == group && matches($0) }
            .sorted { a, b in
                let pa = config.providers[a.id]?.pinned ?? false
                let pb = config.providers[b.id]?.pinned ?? false
                if pa != pb { return pa }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
    }

    @ViewBuilder private var providerSections: some View {
        let groups = ProviderCatalog.groups.filter { !providers(in: $0).isEmpty }
        if groups.isEmpty {
            Section("Nhà cung cấp AI") {
                Text("Không tìm thấy nhà cung cấp nào.").foregroundStyle(.secondary)
            }
        }
        ForEach(groups, id: \.self) { group in
            Section {
                ForEach(providers(in: group), id: \.id) { preset in
                    providerRow(preset)
                }
            } header: {
                Text(group)
            }
        }
    }

    private func providerSubtitle(_ preset: ProviderPreset) -> String {
        guard KeychainStore.maskedKey(for: preset.id) != nil else { return "Chưa nhập key" }
        let p = config.providers[preset.id]
        let fast = p?.fastModel ?? ""
        let strong = p?.strongModel ?? ""
        if fast.isEmpty && strong.isEmpty { return "Đã kết nối • chưa chọn model" }
        if strong.isEmpty || strong == fast { return "Đã kết nối • \(fast)" }
        if fast.isEmpty { return "Đã kết nối • \(strong)" }
        return "Đã kết nối • \(fast) / \(strong)"
    }

    private func roleBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }

    private func providerRow(_ preset: ProviderPreset) -> some View {
        let pinned = config.providers[preset.id]?.pinned ?? false
        return HStack(spacing: 8) {
            NavigationLink {
                ProviderDetailView(preset: preset, config: configBinding)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(preset.displayName)
                        if config.primaryID == preset.id { roleBadge("Chính", color: .orange) }
                        if config.fallbackID == preset.id { roleBadge("Dự phòng", color: .blue) }
                    }
                    Text(providerSubtitle(preset))
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Button {
                var p = config.providers[preset.id] ?? AIProviderConfig()
                p.pinned.toggle()
                config.providers[preset.id] = p
                AIConfigStore.save(config)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(pinned ? "Bỏ ghim \(preset.displayName)" : "Ghim \(preset.displayName)")
        }
    }

    // MARK: - Lệnh AI của tôi

    private var customCommandsSection: some View {
        Section {
            if config.customCommands.isEmpty {
                Text("Chưa có lệnh nào. Thêm lệnh riêng, ví dụ “Dịch sang tiếng Nhật lịch sự”.")
                    .foregroundStyle(.secondary)
            }
            ForEach(config.customCommands, id: \.id) { command in
                Button {
                    editingCommandID = command.id
                    draftCommandTitle = command.title
                    draftCommandPrompt = command.prompt
                    showCommandEditor = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(command.title).foregroundStyle(.primary)
                        Text(command.prompt)
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        config.customCommands.removeAll { $0.id == command.id }
                        AIConfigStore.save(config)
                    } label: { Label("Xoá", systemImage: "trash") }
                }
            }
            Button {
                editingCommandID = nil
                draftCommandTitle = ""
                draftCommandPrompt = ""
                showCommandEditor = true
            } label: {
                Label("Thêm lệnh", systemImage: "plus")
            }
        } header: {
            Text("Lệnh AI của tôi")
        } footer: {
            Text("Lệnh hiện trong bảng AI của bàn phím, áp dụng cho đoạn chữ đang chọn hoặc đang gõ.")
        }
    }

    private var commandEditor: some View {
        NavigationStack {
            Form {
                Section("Tên lệnh") {
                    TextField("Ví dụ: Dịch sang tiếng Nhật", text: $draftCommandTitle)
                }
                Section("Nội dung lệnh (prompt)") {
                    TextField("Ví dụ: Dịch đoạn chữ sau sang tiếng Nhật lịch sự, chỉ trả về bản dịch.",
                              text: $draftCommandPrompt, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle(editingCommandID == nil ? "Thêm lệnh" : "Sửa lệnh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { showCommandEditor = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        let title = draftCommandTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        let prompt = draftCommandPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let id = editingCommandID,
                           let i = config.customCommands.firstIndex(where: { $0.id == id }) {
                            config.customCommands[i].title = title
                            config.customCommands[i].prompt = prompt
                        } else {
                            config.customCommands.append(
                                AICustomCommand(id: UUID().uuidString, title: title, prompt: prompt))
                        }
                        AIConfigStore.save(config)
                        showCommandEditor = false
                    }
                    .disabled(draftCommandTitle.trimmingCharacters(in: .whitespaces).isEmpty
                              || draftCommandPrompt.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    // MARK: - Kho dán nhanh

    private var filteredVaultItems: [VaultItem] {
        vaultItems
            .filter { vaultCategory == nil || $0.category == vaultCategory }
            .sorted { a, b in
                if a.pinned != b.pinned { return a.pinned }
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
                return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
            }
    }

    private func categoryChip(_ title: String, value: String?) -> some View {
        let selected = vaultCategory == value
        return Button {
            vaultCategory = value
        } label: {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(selected ? Color.orange.opacity(0.2) : Color(.tertiarySystemFill)))
                .foregroundStyle(selected ? Color.orange : Color.primary)
        }
        .buttonStyle(.borderless)
    }

    private var vaultSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryChip("Tất cả", value: nil)
                    ForEach(VaultStore.categories, id: \.self) { category in
                        categoryChip(category, value: category)
                    }
                }
                .padding(.vertical, 2)
            }
            if filteredVaultItems.isEmpty {
                Text("Chưa có mục nào. Lưu số điện thoại, email, địa chỉ… để dán nhanh từ bàn phím.")
                    .foregroundStyle(.secondary)
            }
            ForEach(filteredVaultItems, id: \.id) { item in
                vaultRow(item)
            }
            Button {
                editingVaultID = nil
                draftVaultLabel = ""
                draftVaultValue = ""
                draftVaultCategory = vaultCategory ?? VaultStore.categories.first ?? "Khác"
                draftVaultPinned = false
                draftVaultMasked = false
                showVaultEditor = true
            } label: {
                Label("Thêm mục", systemImage: "plus")
            }
        } header: {
            Text("Kho dán nhanh")
        } footer: {
            Text("Mục bật “Che nội dung” hiện dạng •••••• trong danh sách; chạm để sửa.")
        }
    }

    private func vaultRow(_ item: VaultItem) -> some View {
        HStack(spacing: 8) {
            Button {
                editingVaultID = item.id
                draftVaultLabel = item.label
                draftVaultValue = item.value
                draftVaultCategory = item.category
                draftVaultPinned = item.pinned
                draftVaultMasked = item.masked
                showVaultEditor = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.label).foregroundStyle(.primary)
                        Text(item.category)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color(.tertiarySystemFill)))
                            .foregroundStyle(.secondary)
                    }
                    Text(item.masked ? "••••••" : item.value)
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button {
                if let i = vaultItems.firstIndex(where: { $0.id == item.id }) {
                    vaultItems[i].pinned.toggle()
                    vaultItems[i].updatedAt = Date().timeIntervalSince1970
                    VaultStore.save(vaultItems)
                }
            } label: {
                Image(systemName: item.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(item.pinned ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(item.pinned ? "Bỏ ghim \(item.label)" : "Ghim \(item.label)")
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                vaultItems.removeAll { $0.id == item.id }
                VaultStore.save(vaultItems)
            } label: { Label("Xoá", systemImage: "trash") }
            Button {
                if let i = vaultItems.firstIndex(where: { $0.id == item.id }) {
                    vaultItems[i].masked.toggle()
                    vaultItems[i].updatedAt = Date().timeIntervalSince1970
                    VaultStore.save(vaultItems)
                }
            } label: {
                Label(item.masked ? "Hiện" : "Che", systemImage: item.masked ? "eye" : "eye.slash")
            }
            .tint(.gray)
        }
    }

    private var vaultEditor: some View {
        NavigationStack {
            Form {
                Section("Nhãn") {
                    TextField("Ví dụ: Số điện thoại", text: $draftVaultLabel)
                }
                Section("Nội dung dán") {
                    TextField("Nội dung sẽ được chèn khi chọn mục này",
                              text: $draftVaultValue, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section("Nhóm") {
                    Picker("Nhóm", selection: $draftVaultCategory) {
                        ForEach(VaultStore.categories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                        if !VaultStore.categories.contains(draftVaultCategory) {
                            Text(draftVaultCategory).tag(draftVaultCategory)
                        }
                    }
                }
                Section {
                    Toggle("Ghim lên đầu", isOn: $draftVaultPinned)
                    Toggle("Che nội dung trong danh sách", isOn: $draftVaultMasked)
                }
            }
            .navigationTitle(editingVaultID == nil ? "Thêm mục" : "Sửa mục")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { showVaultEditor = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        let label = draftVaultLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let id = editingVaultID,
                           let i = vaultItems.firstIndex(where: { $0.id == id }) {
                            vaultItems[i].label = label
                            vaultItems[i].value = draftVaultValue
                            vaultItems[i].category = draftVaultCategory
                            vaultItems[i].pinned = draftVaultPinned
                            vaultItems[i].masked = draftVaultMasked
                            vaultItems[i].updatedAt = Date().timeIntervalSince1970
                        } else {
                            vaultItems.append(VaultItem(
                                id: UUID().uuidString, label: label, value: draftVaultValue,
                                category: draftVaultCategory, pinned: draftVaultPinned,
                                masked: draftVaultMasked,
                                sortOrder: (vaultItems.map(\.sortOrder).max() ?? -1) + 1,
                                updatedAt: Date().timeIntervalSince1970))
                        }
                        VaultStore.save(vaultItems)
                        showVaultEditor = false
                    }
                    .disabled(draftVaultLabel.trimmingCharacters(in: .whitespaces).isEmpty
                              || draftVaultValue.isEmpty)
                }
            }
        }
    }

    // MARK: - Chẩn đoán

    private var diagnosticsSection: some View {
        Section {
            if !diagnosticsText.isEmpty {
                Text(diagnosticsText)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            }
            Button {
                runDiagnostics()
            } label: {
                Label("Chạy chẩn đoán", systemImage: "stethoscope")
            }
        } header: {
            Text("Chẩn đoán")
        }
    }

    private func providerName(_ id: String?) -> String {
        guard let id, let preset = ProviderCatalog.preset(id: id) else { return "Chưa đặt" }
        return preset.displayName
    }

    private func runDiagnostics() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var lines: [String] = []
        lines.append("Ứng dụng: \(AppFlavor.displayName) \(version) (\(build))")
        lines.append("App Group: \(AppFlavor.appGroup)")

        // Ghi/đọc thử App Group — bàn phím đọc cấu hình AI qua đây.
        if let defaults = UserDefaults(suiteName: AppFlavor.appGroup) {
            let token = UUID().uuidString
            defaults.set(token, forKey: "aiDiagnosticsProbe")
            let readBack = defaults.string(forKey: "aiDiagnosticsProbe")
            defaults.removeObject(forKey: "aiDiagnosticsProbe")
            lines.append("App Group ghi/đọc: \(readBack == token ? "OK" : "LỖI — đọc lại không khớp")")
            if defaults.object(forKey: "kbFullAccess") == nil {
                lines.append("kbFullAccess: chưa ghi (mở bàn phím một lần)")
            } else {
                lines.append("kbFullAccess: \(defaults.bool(forKey: "kbFullAccess") ? "true (đã cấp Toàn quyền)" : "false (chưa cấp Toàn quyền)")")
            }
        } else {
            lines.append("App Group ghi/đọc: LỖI — không mở được suite")
            lines.append("kbFullAccess: không đọc được")
        }

        lines.append("Nhà cung cấp chính: \(providerName(config.primaryID))")
        lines.append("Nhà cung cấp dự phòng: \(providerName(config.fallbackID))")
        lines.append("Keychain:")
        lines.append(KeychainStore.diagnostics())
        diagnosticsText = lines.joined(separator: "\n")
    }
}

// MARK: - Chi tiết một nhà cung cấp

struct ProviderDetailView: View {
    let preset: ProviderPreset
    @Binding var config: AIConfig

    @State private var keyInput = ""
    @State private var masked: String?
    @State private var keyMessage: String?
    @State private var fetchedModels: [String] = []
    @State private var loadingModels = false
    @State private var modelsMessage: String?
    @State private var testing = false
    @State private var testResult: String?
    @State private var testFailed = false

    private var provider: AIProviderConfig { config.providers[preset.id] ?? AIProviderConfig() }

    /// Binding một trường của cấu hình nhà cung cấp này — ghi là lưu ngay qua binding của trang cha.
    private func optField(_ keyPath: WritableKeyPath<AIProviderConfig, String?>) -> Binding<String> {
        Binding(get: { provider[keyPath: keyPath] ?? "" },
                set: { newValue in
                    var p = provider
                    p[keyPath: keyPath] = newValue.isEmpty ? nil : newValue
                    config.providers[preset.id] = p
                })
    }

    private func field<T>(_ keyPath: WritableKeyPath<AIProviderConfig, T>) -> Binding<T> {
        Binding(
            get: { provider[keyPath: keyPath] },
            set: { newValue in
                var p = provider
                p[keyPath: keyPath] = newValue
                config.providers[preset.id] = p
            })
    }

    private var currentKey: String {
        let typed = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return KeychainStore.key(for: preset.id) ?? ""
    }

    var body: some View {
        List {
            infoSection
            connectionSection
            apiKeySection
            modelSection
            roleSection
        }
        .navigationTitle(preset.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            masked = KeychainStore.maskedKey(for: preset.id)
            if fetchedModels.isEmpty { fetchedModels = preset.staticModels }
        }
    }

    private var infoSection: some View {
        Section {
            if let note = preset.note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if !preset.getKeyURL.isEmpty, let url = URL(string: preset.getKeyURL) {
                Link(destination: url) {
                    Label("Lấy API key", systemImage: "key")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Địa chỉ máy chủ (base URL)")
                Text(provider.resolvedBaseURL(preset: preset))
                    .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var connectionSection: some View {
        if !preset.regions.isEmpty || preset.id == "custom" || preset.adapter == .azureOpenAI {
            Section("Kết nối") {
                if !preset.regions.isEmpty {
                    Picker("Vùng (region)", selection: field(\.regionID)) {
                        Text("Mặc định").tag(String?.none)
                        ForEach(preset.regions, id: \.id) { region in
                            Text(region.title).tag(String?.some(region.id))
                        }
                    }
                }
                if preset.id == "custom" {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Base URL tuỳ chỉnh")
                        TextField("https://…/v1", text: optField(\.customBaseURL))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                    }
                }
                if preset.adapter == .azureOpenAI {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tên resource Azure")
                        TextField("Ví dụ: my-resource", text: optField(\.azureResource))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                    }
                }
            }
        }
    }

    private var apiKeySection: some View {
        Section {
            if let masked {
                HStack {
                    Text("Key hiện tại")
                    Spacer()
                    Text(masked).font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            SecureField(masked == nil ? "Nhập API key" : "Nhập key mới để thay",
                        text: $keyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Lưu key") {
                let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { return }
                if KeychainStore.setKey(key, for: preset.id) {
                    keyInput = ""
                    masked = KeychainStore.maskedKey(for: preset.id)
                    keyMessage = "Đã lưu key vào Keychain."
                } else {
                    keyMessage = "Không lưu được key vào Keychain. Thử lại, hoặc xem mục Chẩn đoán."
                }
            }
            .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
            if masked != nil {
                Button("Xoá key", role: .destructive) {
                    KeychainStore.deleteKey(for: preset.id)
                    masked = KeychainStore.maskedKey(for: preset.id)
                    keyMessage = "Đã xoá key."
                }
            }
            if let keyMessage {
                Text(keyMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("API key")
        } footer: {
            Text("Key chỉ lưu trong Keychain trên máy này, dùng chung với bàn phím qua App Group.")
        }
    }

    private func modelOptions(current: String) -> [String] {
        var options = fetchedModels
        if !current.isEmpty && !options.contains(current) { options.insert(current, at: 0) }
        return options
    }

    @ViewBuilder private func modelPicker(_ title: String,
                                          keyPath: WritableKeyPath<AIProviderConfig, String>) -> some View {
        let current = provider[keyPath: keyPath]
        let options = modelOptions(current: current)
        if !options.isEmpty {
            Picker(title, selection: field(keyPath)) {
                Text("— Chưa chọn —").tag("")
                ForEach(options, id: \.self) { model in
                    Text(model).tag(model)
                }
            }
        }
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title) (nhập tay)")
            TextField("Tên model", text: field(keyPath))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.footnote, design: .monospaced))
        }
    }

    private var modelSection: some View {
        Section {
            Button {
                loadingModels = true
                modelsMessage = nil
                let key = currentKey
                let cfg = provider
                Task { @MainActor in
                    do {
                        let models = try await AIClient.fetchModels(preset: preset, config: cfg, key: key)
                        if models.isEmpty {
                            modelsMessage = "Máy chủ không trả về model nào — nhập tay ở dưới."
                        } else {
                            fetchedModels = models
                            modelsMessage = "Đã tải \(models.count) model."
                        }
                    } catch {
                        modelsMessage = "Không tải được danh sách model: \(error.localizedDescription)"
                    }
                    loadingModels = false
                }
            } label: {
                HStack {
                    Label("Tải danh sách model", systemImage: "arrow.down.circle")
                    if loadingModels { Spacer(); ProgressView() }
                }
            }
            .disabled(loadingModels)
            if let modelsMessage {
                Text(modelsMessage).font(.footnote).foregroundStyle(.secondary)
            }
            modelPicker("Model nhanh", keyPath: \.fastModel)
            modelPicker("Model mạnh", keyPath: \.strongModel)
            Button {
                testing = true
                testResult = nil
                let key = currentKey
                let cfg = provider
                Task { @MainActor in
                    do {
                        let reply = try await AIClient.testConnection(preset: preset, config: cfg, key: key)
                        testFailed = false
                        testResult = reply.isEmpty ? "Kết nối OK." : "Kết nối OK: \(reply)"
                    } catch {
                        testFailed = true
                        testResult = "Kết nối thất bại: \(error.localizedDescription)"
                    }
                    testing = false
                }
            } label: {
                HStack {
                    Label("Kiểm tra kết nối", systemImage: "bolt.horizontal.circle")
                    if testing { Spacer(); ProgressView() }
                }
            }
            .disabled(testing)
            if let testResult {
                Label(testResult, systemImage: testFailed ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(testFailed ? Color.red : Color.green)
            }
        } header: {
            Text("Model")
        } footer: {
            Text("Model nhanh cho việc thường ngày; model mạnh cho lệnh khó. Kiểm tra kết nối dùng key đã lưu (hoặc key đang nhập).")
        }
    }

    private var roleSection: some View {
        Section {
            Button {
                config.primaryID = preset.id
                if config.fallbackID == preset.id { config.fallbackID = nil }
            } label: {
                HStack {
                    Label("Đặt làm chính", systemImage: "star")
                    if config.primaryID == preset.id {
                        Spacer()
                        Image(systemName: "checkmark").foregroundStyle(.orange)
                    }
                }
            }
            Button {
                config.fallbackID = preset.id
                if config.primaryID == preset.id { config.primaryID = nil }
            } label: {
                HStack {
                    Label("Đặt làm dự phòng", systemImage: "arrow.triangle.branch")
                    if config.fallbackID == preset.id {
                        Spacer()
                        Image(systemName: "checkmark").foregroundStyle(.blue)
                    }
                }
            }
        } header: {
            Text("Vai trò")
        } footer: {
            Text("Bàn phím gọi nhà cung cấp chính trước; lỗi thì tự chuyển sang dự phòng.")
        }
    }
}
