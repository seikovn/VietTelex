// "Kho dán nhanh" (VietTelex AI MVP) — panel phủ vùng phím như clipboard
// (KeyboardView.overlayPanel), mở từ ô "Kho dán" trong thẻ Công cụ của ☰.
// Chạm mục = dán (VaultStore.render thay biến như {date}); giữ lâu = ghim/bỏ ghim.
// Không ô tìm kiếm: bàn phím không tự mở được bàn phím hệ thống trong chính nó —
// lọc bằng chip nhóm (Tất cả / Đã ghim / từng nhóm). Thêm/sửa mục ở app chính.
import Foundation
import UIKit

final class VaultPanel: UIView {
    var onPaste: ((String) -> Void)?
    var onClose: (() -> Void)?

    private enum Filter: Equatable {
        case all, pinned, category(String)
    }

    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let chipsScroll = UIScrollView()
    private let chipsStack = UIStackView()
    private let table = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()

    private var dark = false
    private var items: [VaultItem] = []
    private var shown: [VaultItem] = []
    private var filter: Filter = .all
    private var chipButtons: [(UIButton, Filter)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityViewIsModal = true

        titleLabel.text = L("Kho dán nhanh")
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        closeButton.setTitle(L("Đóng"), for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 15)
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        closeButton.heightAnchor.constraint(equalToConstant: 40).isActive = true
        let spacer = UIView()
        let header = UIStackView(arrangedSubviews: [titleLabel, spacer, closeButton])
        header.axis = .horizontal
        header.spacing = 8
        header.alignment = .center

        chipsScroll.showsHorizontalScrollIndicator = false
        chipsScroll.disableKeyboardEdgeEffects()
        chipsStack.axis = .horizontal
        chipsStack.spacing = 8
        chipsStack.translatesAutoresizingMaskIntoConstraints = false
        chipsScroll.addSubview(chipsStack)
        NSLayoutConstraint.activate([
            chipsStack.topAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.topAnchor),
            chipsStack.bottomAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.bottomAnchor),
            chipsStack.leftAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.leftAnchor),
            chipsStack.rightAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.rightAnchor),
            chipsStack.heightAnchor.constraint(equalTo: chipsScroll.frameLayoutGuide.heightAnchor),
        ])
        chipsScroll.heightAnchor.constraint(equalToConstant: 40).isActive = true

        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.alwaysBounceVertical = true
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 52
        table.sectionHeaderTopPadding = 0
        table.contentInset.bottom = 8
        table.dataSource = self
        table.delegate = self
        table.register(VaultCell.self, forCellReuseIdentifier: VaultCell.id)
        table.disableKeyboardEdgeEffects()
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(tableHold(_:)))
        table.addGestureRecognizer(hold)

        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true

        let content = UIView()
        for v in [table, emptyLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: content.topAnchor),
            table.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            table.leftAnchor.constraint(equalTo: content.leftAnchor),
            table.rightAnchor.constraint(equalTo: content.rightAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            emptyLabel.leftAnchor.constraint(equalTo: content.leftAnchor, constant: 16),
            emptyLabel.rightAnchor.constraint(equalTo: content.rightAnchor, constant: -16),
        ])
        content.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let root = UIStackView(arrangedSubviews: [header, chipsScroll, content])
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
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Nạp lại kho + dựng chip nhóm. Controller gọi mỗi lần mở (mục có thể vừa sửa ở app).
    func reload(dark: Bool) {
        self.dark = dark
        let ink: UIColor = dark ? .white : .black
        backgroundColor = dark ? UIColor(white: 0.17, alpha: 1)
                               : UIColor(red: 0.82, green: 0.83, blue: 0.86, alpha: 1)
        titleLabel.textColor = ink
        closeButton.tintColor = ink
        emptyLabel.textColor = ink.withAlphaComponent(0.65)

        items = VaultStore.load()
        buildChips()
        applyFilter()
    }

    private func buildChips() {
        for v in chipsStack.arrangedSubviews { v.removeFromSuperview() }
        chipButtons = []
        var filters: [(String, Filter)] = [(L("Tất cả"), .all), (L("Đã ghim"), .pinned)]
        filters += VaultStore.categories.map { ($0, .category($0)) }
        // Nhóm đang lọc đã biến mất (mục cuối bị xoá ở app) ⇒ về Tất cả.
        if !filters.contains(where: { $0.1 == filter }) { filter = .all }
        for (title, f) in filters {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 14, weight: f == filter ? .semibold : .regular)
            b.layer.cornerRadius = 10
            b.layer.cornerCurve = .continuous
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
            b.heightAnchor.constraint(equalToConstant: 40).isActive = true
            b.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                KeyboardView.clickModifier()
                self.filter = f
                self.buildChips()
                self.applyFilter()
            }, for: .touchUpInside)
            styleChip(b, selected: f == filter)
            chipsStack.addArrangedSubview(b)
            chipButtons.append((b, f))
        }
    }

    private func styleChip(_ b: UIButton, selected: Bool) {
        b.backgroundColor = selected ? .systemBlue
                                     : (dark ? UIColor(white: 0.35, alpha: 1) : .white)
        b.tintColor = selected ? .white : (dark ? .white : .black)
    }

    private func applyFilter() {
        let filtered: [VaultItem]
        switch filter {
        case .all: filtered = items
        case .pinned: filtered = items.filter(\.pinned)
        case .category(let c): filtered = items.filter { $0.category == c }
        }
        // Ghim trước, rồi thứ tự người dùng xếp, rồi tên cho ổn định.
        shown = filtered.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
        if items.isEmpty {
            emptyLabel.text = L("Kho dán trống.\nMở app VietTelex AI → Tính Năng → AI & Kho dán để thêm số điện thoại, email, địa chỉ… rồi chạm một cái là dán.")
        } else if shown.isEmpty {
            emptyLabel.text = filter == .pinned
                ? L("Chưa ghim mục nào. Giữ lâu một mục để ghim.")
                : L("Không có mục nào trong nhóm này.")
        }
        emptyLabel.isHidden = !shown.isEmpty
        table.isHidden = shown.isEmpty
        table.reloadData()
    }

    @objc private func tableHold(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began,
              let ip = table.indexPathForRow(at: g.location(in: table)),
              ip.row < shown.count else { return }
        togglePin(shown[ip.row])
    }

    private func togglePin(_ item: VaultItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].pinned.toggle()
        VaultStore.save(items)
        KeyboardView.flickFeedback()
        applyFilter()
    }
}

extension VaultPanel: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { shown.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let c = tableView.dequeueReusableCell(withIdentifier: VaultCell.id, for: indexPath) as! VaultCell
        let item = shown[indexPath.row]
        c.configure(item, dark: dark)
        c.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: item.pinned ? L("Bỏ ghim") : L("Ghim")) { [weak self] _ in
                self?.togglePin(item)
                return true
            },
        ]
        return c
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard indexPath.row < shown.count else { return }
        onPaste?(VaultStore.render(shown[indexPath.row].value))
    }
}

/// Tên cố định của nút đóng trong log Debug mode — nội dung kho dán không bao giờ vào log.
extension VaultPanel: TouchLogNaming {
    func touchLogName(for view: UIView) -> TouchLogName? {
        view === closeButton ? "vault-close" : nil
    }
}

/// Một mục kho dán: thẻ bo góc, tên đậm + xem trước một dòng (mục ẩn hiện ••••),
/// ghim có biểu tượng 📌. Chạm cả dòng = dán (UITableViewDelegate ở panel).
private final class VaultCell: UITableViewCell {
    static let id = "vault"
    private let card = UIView()
    private let nameLabel = UILabel()
    private let previewLabel = UILabel()
    private let pinIcon = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        card.layer.cornerRadius = 8
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        previewLabel.font = .systemFont(ofSize: 13)
        previewLabel.lineBreakMode = .byTruncatingTail
        let texts = UIStackView(arrangedSubviews: [nameLabel, previewLabel])
        texts.axis = .vertical
        texts.spacing = 1
        pinIcon.image = UIImage(systemName: "pin.fill",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        pinIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let h = UIStackView(arrangedSubviews: [texts, pinIcon])
        h.axis = .horizontal
        h.spacing = 8
        h.alignment = .center
        h.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(h)
        contentView.addSubview(card)
        // 999: không cãi với chiều cao tạm của bảng lúc đo (như ClipCell).
        let minH = card.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        let bottom = card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3)
        minH.priority = .init(999); bottom.priority = .init(999)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            bottom,
            card.leftAnchor.constraint(equalTo: contentView.leftAnchor),
            card.rightAnchor.constraint(equalTo: contentView.rightAnchor),
            h.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            h.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            h.leftAnchor.constraint(equalTo: card.leftAnchor, constant: 10),
            h.rightAnchor.constraint(equalTo: card.rightAnchor, constant: -10),
            minH,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ item: VaultItem, dark: Bool) {
        let ink: UIColor = dark ? .white : .black
        card.backgroundColor = dark ? UIColor(white: 0.42, alpha: 1) : .white
        nameLabel.text = item.label
        nameLabel.textColor = ink
        previewLabel.text = item.masked
            ? "••••••••"
            : String(item.value.prefix(120)).replacingOccurrences(of: "\n", with: " ⏎ ")
        previewLabel.textColor = ink.withAlphaComponent(0.6)
        pinIcon.isHidden = !item.pinned
        pinIcon.tintColor = ink.withAlphaComponent(0.7)
        accessibilityLabel = item.masked
            ? L("Dán mục ẩn: %@", item.label)
            : L("Dán: %@", item.label)
    }
}
