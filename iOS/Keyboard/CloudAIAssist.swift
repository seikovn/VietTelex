// "✨ AI" đám mây (VietTelex AI MVP) — panel phủ vùng phím như clipboard
// (KeyboardView.overlayPanel), mở từ ô "✨ AI" trong thẻ Công cụ của ☰.
// Chỉ gửi chữ khi người dùng CHẠM một thao tác: nguồn = vùng chọn, không thì đoạn
// cuối trước con trỏ (≤ 4000 ký tự); "Gợi ý trả lời" mà ô trống thì lấy clipboard.
// Ô bảo mật (mật khẩu) không bao giờ đọc/gửi. Cấu hình + khoá: AIConfigStore /
// KeychainStore (Shared/AI); gọi model: AIClient.complete.
import Foundation
import UIKit

@MainActor
final class CloudAIAssist {
    struct Host {
        let proxy: () -> UITextDocumentProxy
        let keyboard: () -> KeyboardView?
        let fullAccess: () -> Bool
        /// Chạy thay chữ: controller bật applyingEdit + reset engine (như AIAssist.Host.edit).
        let edit: (() -> Void) -> Void
        /// Sau khi thay/hoàn tác chữ: tính lại auto-shift + vẽ lại thanh gợi ý.
        let refresh: () -> Void
        /// Chèn nguyên văn tại con trỏ (controller insertClip: applyingEdit + refresh sẵn).
        let insert: (String) -> Void
    }

    private let host: Host
    init(host: Host) { self.host = host }

    private var panel: CloudAIPanel?
    private var config: AIConfig?
    private var task: Task<Void, Never>?
    /// Nguồn đã chụp lúc chạm thao tác + kết quả đang hiện (Thay thế đối chiếu strict).
    private var pendingSource: TextTools.Source?
    private var pendingCanReplace = false
    private var resultText: String?
    private var undo: TextTools.Undo?

    private struct Proxy: TextProxyLike {
        let p: UITextDocumentProxy
        func insertText(_ text: String) { p.insertText(text) }
        func deleteBackward() { p.deleteBackward() }
        var isSecure: Bool { vtSafe(false) { (p as UITextInputTraits).isSecureTextEntry == true } }
        var contextBeforeInput: String? { p.documentContextBeforeInput }
        var contextAfterInput: String? { p.documentContextAfterInput }
        var hasSelection: Bool { selected?.isEmpty == false }
        var selected: String? {
            if #available(iOS 16.0, *) { return vtSafe(nil) { p.selectedText } }
            return nil
        }
    }
    private var proxy: Proxy { Proxy(p: host.proxy()) }

    // MARK: mở / đóng

    /// Chạm ô "✨ AI": đang mở ⇒ đóng (như nút clipboard); chưa mở ⇒ kiểm tra Toàn
    /// quyền + cấu hình rồi hiện lưới thao tác (thiếu gì báo ngay trong panel).
    func open() {
        if panel != nil { close(); return }
        guard let kb = host.keyboard() else { return }
        let p = CloudAIPanel()
        p.onClose = { [weak self] in self?.close() }
        p.onCancel = { [weak self] in self?.cancelRunning() }
        p.onBack = { [weak self] in self?.showActions() }
        p.onAction = { [weak self] i in self?.run(index: i) }
        p.onReplace = { [weak self] in self?.applyReplace() }
        p.onInsert = { [weak self] in self?.applyInsert() }
        p.onCopy = { [weak self] in self?.applyCopy() }
        p.onUndo = { [weak self] in self?.applyUndo() }
        p.frame = kb.keyAreaFrame   // KeyboardView.layoutOverlayPanel bám vùng phím mỗi lượt layout
        kb.addSubview(p)
        kb.overlayPanel = p
        panel = p
        kb.setNeedsLayout()

        guard host.fullAccess() else {
            p.configure(dark: kb.isDarkAppearance, subtitle: nil)
            p.showNotice(L("Bật Cho phép Toàn quyền trong Cài đặt → Bàn phím để dùng AI"), canBack: false)
            return
        }
        let cfg = AIConfigStore.load()
        guard let primary = cfg.primaryID, cfg.providers[primary] != nil,
              let key = KeychainStore.key(for: primary), !key.isEmpty else {
            p.configure(dark: kb.isDarkAppearance, subtitle: nil)
            p.showNotice(L("Chưa cấu hình AI — mở app VietTelex AI → Tính Năng → AI & Kho dán"), canBack: false)
            return
        }
        config = cfg
        p.configure(dark: kb.isDarkAppearance, subtitle: primary)
        showActions()
    }

    /// Đóng panel + huỷ lượt gọi đang chờ (nút Đóng, ẩn bàn phím, mở panel khác).
    func close() {
        task?.cancel(); task = nil
        pendingSource = nil; resultText = nil; undo = nil
        guard let p = panel else { return }
        p.removeFromSuperview()
        panel = nil
        if let kb = host.keyboard() {
            if kb.overlayPanel === p { kb.overlayPanel = nil }
            kb.setNeedsLayout()
        }
    }

    private func showActions() {
        guard let p = panel, let cfg = config else { return }
        task?.cancel(); task = nil
        pendingSource = nil; resultText = nil; undo = nil
        p.showStatus(nil)
        p.showActions(titles: AIAction.allCases.map(\.title) + cfg.customCommands.map(\.title))
    }

    // MARK: chạy một thao tác

    private func run(index: Int) {
        guard let p = panel, let cfg = config else { return }
        let actions = AIAction.allCases
        let action: AIAction? = index < actions.count ? actions[index] : nil
        let custom = action == nil && index - actions.count < cfg.customCommands.count
            ? cfg.customCommands[index - actions.count] : nil
        guard action != nil || custom != nil else { return }

        // Ô mật khẩu: không đọc, không gửi — chặn trước khi chạm vào nội dung.
        guard !proxy.isSecure else {
            p.showNotice(L("Ô nhập bảo mật — AI không đọc nội dung ở đây."), canBack: true)
            return
        }

        // Chụp nguồn: vùng chọn > đoạn cuối trước con trỏ > (chỉ Gợi ý trả lời) clipboard.
        let selected = proxy.selected
        var source: TextTools.Source?
        var text = ""
        var canReplace = true
        if let sel = selected, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            source = TextTools.Source(text: sel, isSelection: true)
            text = String(sel.prefix(4000))
            canReplace = sel.count <= 4000   // cắt ngắn thì không thay cả vùng chọn được nữa
        } else {
            let paragraph = (host.proxy().documentContextBeforeInput ?? "")
                .components(separatedBy: "\n").last ?? ""
            if !paragraph.trimmingCharacters(in: .whitespaces).isEmpty {
                let capped = String(paragraph.suffix(4000))   // vẫn là đuôi context ⇒ thay strict được
                source = TextTools.Source(text: capped, isSelection: false)
                text = capped
            } else if action == .replySuggest,
                      let clip = UIPasteboard.general.string,
                      !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = String(clip.prefix(4000))
                source = nil
                canReplace = false
            } else {
                p.showStatus(L("Chọn đoạn chữ hoặc gõ chữ trước, rồi chọn thao tác AI."))
                return
            }
        }
        pendingSource = source
        pendingCanReplace = canReplace && source != nil
        undo = nil
        p.showStatus(nil)
        p.showBusy(title: action?.title ?? custom?.title ?? L("✨ AI"))

        task?.cancel()
        task = Task { @MainActor [weak self] in
            do {
                let r: AIResult
                if let action {
                    r = try await AIClient.complete(system: action.system,
                                                    user: action.userPrompt(for: text),
                                                    speed: action.speed)
                } else if let custom {
                    // Lệnh tự tạo: prompt của người dùng + chữ nguồn; tốc độ theo thao tác mặc định.
                    r = try await AIClient.complete(
                        system: "Bạn là trợ lý viết. Chỉ trả về nội dung kết quả, không giải thích thêm.",
                        user: custom.prompt + "\n\n" + text,
                        speed: AIAction.fix.speed)
                } else { return }
                guard let self, !Task.isCancelled, let p = self.panel else { return }
                self.task = nil
                let out = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !out.isEmpty else {
                    p.showNotice(L("AI trả về nội dung trống — thử lại sau."), canBack: true)
                    return
                }
                self.resultText = out
                p.showResult(text: out, subtitle: "\(r.providerName) · \(r.model)",
                             canReplace: self.pendingCanReplace)
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError),
                      let p = self.panel else { return }
                self.task = nil
                let detail = error.localizedDescription
                p.showNotice(detail.isEmpty ? L("AI lỗi — kiểm tra mạng và cấu hình rồi thử lại.")
                                            : L("AI lỗi: %@", detail),
                             canBack: true)
            }
        }
    }

    private func cancelRunning() {
        task?.cancel(); task = nil
        showActions()
        panel?.showStatus(L("Đã huỷ."))
    }

    // MARK: áp kết quả

    private func applyReplace() {
        guard let p = panel, let src = pendingSource, let result = resultText else { return }
        var outcome: TextToolRunner.Outcome = .noSource
        host.edit {
            outcome = TextToolRunner.replace(src, with: result, proxy: proxy,
                                             strict: true, currentSelection: proxy.selected)
        }
        switch outcome {
        case .applied(let u):
            undo = u
            KeyboardView.clickModifier()
            p.showApplied(message: L("Đã thay thế."))
            host.refresh()
        case .unchanged:
            p.showStatus(L("Kết quả giống hệt bản gốc — không cần thay."))
        case .failsafe, .noSource:
            p.showStatus(L("Nội dung trong ô đã đổi — không thay để tránh xoá nhầm. Hãy Chèn thêm hoặc Sao chép."))
        }
    }

    private func applyInsert() {
        guard let p = panel, let result = resultText, !result.isEmpty else { return }
        host.insert(result)
        // Hoàn tác = xoá đúng đoạn vừa chèn (TextToolRunner.undo với bản gốc rỗng).
        undo = TextTools.Undo(original: "", result: result)
        p.showApplied(message: L("Đã chèn vào ô nhập."))
    }

    private func applyCopy() {
        guard let result = resultText, !result.isEmpty else { return }
        UIPasteboard.general.string = result
        panel?.showStatus(L("Đã sao chép kết quả."))
    }

    private func applyUndo() {
        guard let p = panel, let u = undo else { return }
        var ok = false
        host.edit { ok = TextToolRunner.undo(u, proxy: proxy) }
        if ok {
            undo = nil
            KeyboardView.clickModifier()
            p.showUndone(message: L("Đã hoàn tác."))
            host.refresh()
        } else {
            p.showStatus(L("Không hoàn tác được — nội dung sau con trỏ đã đổi."))
        }
    }
}

// MARK: panel (chỉ vẽ + báo sự kiện; quyết định ở CloudAIAssist)

private final class CloudAIPanel: UIView {
    var onClose: (() -> Void)?
    var onCancel: (() -> Void)?
    var onBack: (() -> Void)?
    var onAction: ((Int) -> Void)?
    var onReplace: (() -> Void)?
    var onInsert: (() -> Void)?
    var onCopy: (() -> Void)?
    var onUndo: (() -> Void)?

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let statusLabel = UILabel()

    private let actionsScroll = UIScrollView()
    private let actionsStack = UIStackView()
    private let busyView = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let busyLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let noticeView = UIView()
    private let noticeLabel = UILabel()
    private let backButton = UIButton(type: .system)
    private let resultView = UIView()
    private let resultTextView = UITextView()
    private let replaceButton = UIButton(type: .system)
    private let insertButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let resultBackButton = UIButton(type: .system)

    private var dark = false
    /// Nút cố định cần tô lại khi đổi sáng/tối (nút thao tác dựng lại mỗi lượt hiện).
    private var fixedButtons: [(UIButton, Bool)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityViewIsModal = true

        titleLabel.text = L("✨ AI")
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        closeButton.setTitle(L("Đóng"), for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 15)
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        closeButton.heightAnchor.constraint(equalToConstant: 40).isActive = true
        closeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, closeButton])
        header.axis = .horizontal
        header.spacing = 8
        header.alignment = .center

        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true

        // Lưới thao tác 2 cột, cuộn dọc.
        actionsScroll.alwaysBounceVertical = true
        actionsScroll.disableKeyboardEdgeEffects()
        actionsStack.axis = .vertical
        actionsStack.spacing = 8
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsScroll.addSubview(actionsStack)
        NSLayoutConstraint.activate([
            actionsStack.topAnchor.constraint(equalTo: actionsScroll.contentLayoutGuide.topAnchor),
            actionsStack.bottomAnchor.constraint(equalTo: actionsScroll.contentLayoutGuide.bottomAnchor, constant: -4),
            actionsStack.leftAnchor.constraint(equalTo: actionsScroll.frameLayoutGuide.leftAnchor),
            actionsStack.rightAnchor.constraint(equalTo: actionsScroll.frameLayoutGuide.rightAnchor),
        ])

        // Đang chờ: vòng quay + tên thao tác + Huỷ.
        busyLabel.font = .systemFont(ofSize: 15)
        busyLabel.textAlignment = .center
        busyLabel.numberOfLines = 0
        cancelButton.setTitle(L("Huỷ"), for: .normal)
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        let busyStack = UIStackView(arrangedSubviews: [spinner, busyLabel, cancelButton])
        busyStack.axis = .vertical
        busyStack.spacing = 12
        busyStack.alignment = .center
        busyStack.translatesAutoresizingMaskIntoConstraints = false
        busyView.addSubview(busyStack)
        NSLayoutConstraint.activate([
            busyStack.centerXAnchor.constraint(equalTo: busyView.centerXAnchor),
            busyStack.centerYAnchor.constraint(equalTo: busyView.centerYAnchor),
            busyStack.leftAnchor.constraint(greaterThanOrEqualTo: busyView.leftAnchor, constant: 16),
            busyStack.rightAnchor.constraint(lessThanOrEqualTo: busyView.rightAnchor, constant: -16),
            cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])

        // Thông báo (thiếu quyền / chưa cấu hình / lỗi / ô bảo mật).
        noticeLabel.font = .systemFont(ofSize: 15)
        noticeLabel.numberOfLines = 0
        backButton.setTitle(L("← Thao tác"), for: .normal)
        backButton.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        let noticeStack = UIStackView(arrangedSubviews: [noticeLabel, backButton, UIView()])
        noticeStack.axis = .vertical
        noticeStack.spacing = 12
        noticeStack.alignment = .leading
        noticeStack.translatesAutoresizingMaskIntoConstraints = false
        noticeView.addSubview(noticeStack)
        NSLayoutConstraint.activate([
            noticeStack.topAnchor.constraint(equalTo: noticeView.topAnchor, constant: 8),
            noticeStack.bottomAnchor.constraint(equalTo: noticeView.bottomAnchor),
            noticeStack.leftAnchor.constraint(equalTo: noticeView.leftAnchor, constant: 4),
            noticeStack.rightAnchor.constraint(equalTo: noticeView.rightAnchor, constant: -4),
            backButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
        ])

        // Kết quả: chữ cuộn/chọn được + hai hàng nút.
        resultTextView.isEditable = false
        resultTextView.isSelectable = true
        resultTextView.font = .systemFont(ofSize: 16)
        resultTextView.backgroundColor = .clear
        resultTextView.textContainerInset = .zero
        resultTextView.textContainer.lineFragmentPadding = 0
        replaceButton.setTitle(L("Thay thế"), for: .normal)
        replaceButton.addAction(UIAction { [weak self] _ in self?.onReplace?() }, for: .touchUpInside)
        insertButton.setTitle(L("Chèn thêm"), for: .normal)
        insertButton.addAction(UIAction { [weak self] _ in self?.onInsert?() }, for: .touchUpInside)
        copyButton.setTitle(L("Sao chép"), for: .normal)
        copyButton.addAction(UIAction { [weak self] _ in self?.onCopy?() }, for: .touchUpInside)
        undoButton.setTitle(L("↩︎ Hoàn tác"), for: .normal)
        undoButton.addAction(UIAction { [weak self] _ in self?.onUndo?() }, for: .touchUpInside)
        resultBackButton.setTitle(L("← Thao tác"), for: .normal)
        resultBackButton.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        let row1 = UIStackView(arrangedSubviews: [replaceButton, insertButton])
        let row2 = UIStackView(arrangedSubviews: [copyButton, undoButton, resultBackButton])
        for row in [row1, row2] {
            row.axis = .horizontal
            row.spacing = 8
            row.distribution = .fillEqually
        }
        let resultStack = UIStackView(arrangedSubviews: [resultTextView, row1, row2])
        resultStack.axis = .vertical
        resultStack.spacing = 8
        resultStack.translatesAutoresizingMaskIntoConstraints = false
        resultView.addSubview(resultStack)
        NSLayoutConstraint.activate([
            resultStack.topAnchor.constraint(equalTo: resultView.topAnchor),
            resultStack.bottomAnchor.constraint(equalTo: resultView.bottomAnchor),
            resultStack.leftAnchor.constraint(equalTo: resultView.leftAnchor),
            resultStack.rightAnchor.constraint(equalTo: resultView.rightAnchor),
        ])

        fixedButtons = [(cancelButton, false), (backButton, false), (replaceButton, true),
                        (insertButton, false), (copyButton, false), (undoButton, true),
                        (resultBackButton, false)]
        for (b, accent) in fixedButtons { style(b, accent: accent) }

        let content = UIView()
        for v in [actionsScroll, busyView, noticeView, resultView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: content.topAnchor),
                v.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                v.leftAnchor.constraint(equalTo: content.leftAnchor),
                v.rightAnchor.constraint(equalTo: content.rightAnchor),
            ])
        }
        content.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let root = UIStackView(arrangedSubviews: [header, statusLabel, content])
        root.axis = .vertical
        root.spacing = 6
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            root.leftAnchor.constraint(equalTo: leftAnchor, constant: 12),
            root.rightAnchor.constraint(equalTo: rightAnchor, constant: -12),
            header.heightAnchor.constraint(equalToConstant: 40),
        ])
        showOnly(actionsScroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: trạng thái

    func configure(dark: Bool, subtitle: String?) {
        self.dark = dark
        subtitleLabel.text = subtitle
        let ink: UIColor = dark ? .white : .black
        backgroundColor = dark ? UIColor(white: 0.17, alpha: 1)
                               : UIColor(red: 0.82, green: 0.83, blue: 0.86, alpha: 1)
        titleLabel.textColor = ink
        subtitleLabel.textColor = ink.withAlphaComponent(0.6)
        statusLabel.textColor = ink.withAlphaComponent(0.75)
        busyLabel.textColor = ink
        noticeLabel.textColor = ink
        resultTextView.textColor = ink
        spinner.color = ink
        closeButton.tintColor = ink
        for (b, accent) in fixedButtons { style(b, accent: accent) }
    }

    func showStatus(_ text: String?) {
        statusLabel.text = text
        statusLabel.isHidden = text == nil
    }

    func showActions(titles: [String]) {
        spinner.stopAnimating()
        for v in actionsStack.arrangedSubviews { v.removeFromSuperview() }
        var i = 0
        while i < titles.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 8
            row.distribution = .fillEqually
            for j in i..<min(i + 2, titles.count) {
                let b = UIButton(type: .system)
                b.setTitle(titles[j], for: .normal)
                b.titleLabel?.lineBreakMode = .byTruncatingTail
                b.accessibilityLabel = titles[j]
                let index = j
                b.addAction(UIAction { [weak self] _ in self?.onAction?(index) }, for: .touchUpInside)
                style(b, accent: false)
                row.addArrangedSubview(b)
            }
            if row.arrangedSubviews.count == 1 { row.addArrangedSubview(UIView()) }
            actionsStack.addArrangedSubview(row)
            i += 2
        }
        actionsScroll.setContentOffset(.zero, animated: false)
        showOnly(actionsScroll)
    }

    func showBusy(title: String) {
        busyLabel.text = L("Đang xử lý: %@…", title)
        spinner.startAnimating()
        showOnly(busyView)
    }

    func showNotice(_ text: String, canBack: Bool) {
        spinner.stopAnimating()
        noticeLabel.text = text
        backButton.isHidden = !canBack
        showOnly(noticeView)
    }

    func showResult(text: String, subtitle: String, canReplace: Bool) {
        spinner.stopAnimating()
        subtitleLabel.text = subtitle
        resultTextView.text = text
        resultTextView.setContentOffset(.zero, animated: false)
        replaceButton.isHidden = !canReplace
        insertButton.isHidden = false
        copyButton.isHidden = false
        undoButton.isHidden = true
        resultBackButton.isHidden = false
        showOnly(resultView)
    }

    /// Đã thay/chèn: giữ kết quả trên màn, chỉ còn Hoàn tác + quay lại thao tác + Đóng.
    func showApplied(message: String) {
        showStatus(message)
        replaceButton.isHidden = true
        insertButton.isHidden = true
        copyButton.isHidden = true
        undoButton.isHidden = false
        resultBackButton.isHidden = false
    }

    func showUndone(message: String) {
        showStatus(message)
        undoButton.isHidden = true
    }

    private func showOnly(_ v: UIView) {
        for x in [actionsScroll, busyView, noticeView, resultView] { x.isHidden = x !== v }
    }

    private func style(_ b: UIButton, accent: Bool) {
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: accent ? .semibold : .regular)
        b.layer.cornerRadius = 10
        b.layer.cornerCurve = .continuous
        b.backgroundColor = accent ? .systemBlue
                                   : (dark ? UIColor(white: 0.35, alpha: 1) : .white)
        b.tintColor = accent ? .white : (dark ? .white : .black)
        // configure() tô lại nút cố định — chỉ gắn chiều cao một lần.
        if !b.constraints.contains(where: { $0.firstAttribute == .height }) {
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
    }
}

/// Tên cố định của nút đóng trong log Debug mode — nội dung AI không bao giờ vào log.
extension CloudAIPanel: TouchLogNaming {
    func touchLogName(for view: UIView) -> TouchLogName? {
        view === closeButton ? "cloud-ai-close" : nil
    }
}
