import UIKit

/// Native iPhone-style Emoji picker with Recent emojis, 6 categories, horizontal grid, ABC & Backspace.
final class EmojiPickerView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Category {
        let title: String
        let symbol: String
        let emojis: [String]
    }

    var onSelectEmoji: ((String) -> Void)?
    var onTapABC: (() -> Void)?
    var onTapBackspace: (() -> Void)?
    var onLongPressBackspace: ((UILongPressGestureRecognizer) -> Void)?

    private let categoryLabel = UILabel()
    private let collectionView: UICollectionView
    private let bottomBar = UIStackView()
    private var categoryButtons: [UIButton] = []

    private var selectedCategoryIndex = 1 // Start on Smileys (or Recent if tapped)
    private var categories: [Category] = []

    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
    private let specialKeyBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.20, blue: 0.21, alpha: 1.0)
            : UIColor(red: 0.68, green: 0.70, blue: 0.75, alpha: 1.0)
    }

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.sectionInset = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        buildCategories()
        setupUI()
        selectCategory(1, animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reloadRecents() {
        if !categories.isEmpty {
            categories[0] = Category(title: "GẦN ĐÂY", symbol: "clock", emojis: SettingsStore.shared.recentEmojis)
            if selectedCategoryIndex == 0 {
                collectionView.reloadData()
            }
        }
    }

    private func buildCategories() {
        categories = [
            Category(title: "GẦN ĐÂY", symbol: "clock", emojis: SettingsStore.shared.recentEmojis),
            Category(title: "MẶT CƯỜI", symbol: "face.smiling", emojis: [
                "😀","😃","😄","😁","😆","😅","🤣","😂","🙂","🙃","😉","😊","😇","🥰","😍","🤩",
                "😘","😗","😚","😙","🥲","😋","😛","😜","🤪","😝","🤑","🤗","🤭","🤫","🤔","🫡",
                "🤐","🤨","😐","😑","😶","😏","😒","🙄","😬","😮‍💨","🤥","😌","😔","😪","🤤","😴",
                "😷","🤒","🤕","🤢","🤮","🤧","🥵","🥶","🥴","😵","🤯","🤠","🥳","🥸","😎","🤓",
                "🧐","😕","🫤","😟","🙁","😮","😯","😲","😳","🥺","🥹","😦","😧","😨","😰","😥",
                "😢","😭","😱","😖","😣","😞","😓","😩","😫","🥱","😤","😡","😠","🤬","😈","💀"
            ]),
            Category(title: "CỬ CHỈ & NGƯỜI", symbol: "hand.wave", emojis: [
                "👋","🤚","🖐","✋","🖖","🫱","🫲","👌","🤌","🤏","✌️","🤞","🫰","🤟","🤘","🤙",
                "👈","👉","👆","🖕","👇","☝️","🫵","👍","👎","✊","👊","🤛","🤜","👏","🙌","🫶",
                "👐","🤲","🤝","🙏","✍️","💅","💪","👀","👁","👅","👄","🫦","🧠","🫀","👤","👥"
            ]),
            Category(title: "ĐỘNG VẬT & THIÊN NHIÊN", symbol: "pawprint", emojis: [
                "🐶","🐱","🐭","🐹","🐰","🦊","🐻","🐼","🐻‍❄️","🐨","🐯","🦁","🐮","🐷","🐸","🐵",
                "🙈","🙉","🙊","🐔","🐧","🐦","🐤","🦆","🦅","🦉","🦇","🐺","🐴","🦄","🐝","🦋",
                "🌸","🌺","🌻","🌹","🌷","🌱","🌲","🌳","🌴","🌵","🍀","🍁","🍂","🍃","☀️","🌙",
                "⭐","🌟","✨","⚡","🔥","💧","🌈","☁️","🌧","❄️"
            ]),
            Category(title: "ĐỒ ĂN & UỐNG", symbol: "fork.knife", emojis: [
                "🍎","🍐","🍊","🍋","🍌","🍉","🍇","🍓","🫐","🍈","🍒","🍑","🥭","🍍","🥥","🥝",
                "🍅","🥑","🥦","🌽","🥕","🧄","🧅","🥔","🍞","🥐","🥖","🥨","🧀","🥚","🍳","🥞",
                "🍗","🍖","🌭","🍔","🍟","🍕","🥪","🌮","🌯","🥗","🍜","🍝","🍣","🍤","🍙","🍚",
                "🍰","🎂","🧁","🍩","🍪","🍫","🍬","🍭","☕️","🍵","🧋","🥤","🍺","🍻","🥂","🍷"
            ]),
            Category(title: "HOẠT ĐỘNG & ĐỒ VẬT", symbol: "sportscourt", emojis: [
                "⚽️","🏀","🏈","⚾️","🎾","🏐","🏉","🎱","🏓","🏸","🥊","🎮","🎲","🎯","🎳","🎸",
                "🎹","🎤","🎧","🎬","🎨","🚗","🚕","🚌","🚓","🚑","🚒","🚲","🛵","✈️","🚀","🛸",
                "📱","💻","⌨️","🖥","🖨","📷","💡","🔋","🔌","📚","📖","✏️","📝","📌","📎","🔒",
                "🔑","🎁","🎈","🎉","🎊","🏆","🥇","💰","💳","💎","⏰","📅"
            ]),
            Category(title: "BIỂU TƯỢNG", symbol: "heart", emojis: [
                "❤️","🧡","💛","💚","💙","💜","🖤","🤍","🤎","💔","❤️‍🔥","💕","💞","💓","💗","💖",
                "💘","💝","💯","💢","💥","💫","💦","💨","💬","💭","💤","✅","☑️","✔️","❌","❎",
                "➕","➖","➗","✖️","❓","❔","❕","❗️","‼️","⁉️","⚠️","🚫","♻️","🔔","🔕","🎵",
                "🎶","➡️","⬅️","⬆️","⬇️","🔄","🔝","🆕","🆗","🆘","🔥","✨"
            ])
        ]
    }

    private func setupUI() {
        categoryLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        categoryLabel.textColor = .secondaryLabel
        categoryLabel.translatesAutoresizingMaskIntoConstraints = false

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(EmojiCell.self, forCellWithReuseIdentifier: EmojiCell.reuseId)
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        bottomBar.axis = .horizontal
        bottomBar.spacing = 4
        bottomBar.alignment = .center
        bottomBar.distribution = .fill
        bottomBar.translatesAutoresizingMaskIntoConstraints = false

        let abcBtn = UIButton(type: .system)
        abcBtn.setTitle("ABC", for: .normal)
        abcBtn.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        abcBtn.setTitleColor(.label, for: .normal)
        abcBtn.backgroundColor = specialKeyBg
        abcBtn.layer.cornerRadius = 8
        abcBtn.translatesAutoresizingMaskIntoConstraints = false
        abcBtn.widthAnchor.constraint(equalToConstant: 46).isActive = true
        abcBtn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        abcBtn.addAction(UIAction { [weak self] _ in
            self?.onTapABC?()
        }, for: .touchUpInside)
        bottomBar.addArrangedSubview(abcBtn)

        let catStack = UIStackView()
        catStack.axis = .horizontal
        catStack.distribution = .fillEqually
        catStack.spacing = 2
        for (idx, cat) in categories.enumerated() {
            let btn = UIButton(type: .system)
            let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            btn.setImage(UIImage(systemName: cat.symbol, withConfiguration: cfg), for: .normal)
            btn.tintColor = .secondaryLabel
            btn.layer.cornerRadius = 8
            btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            btn.addAction(UIAction { [weak self] _ in
                self?.selectCategory(idx, animated: true)
            }, for: .touchUpInside)
            categoryButtons.append(btn)
            catStack.addArrangedSubview(btn)
        }
        bottomBar.addArrangedSubview(catStack)

        let delBtn = UIButton(type: .system)
        let delCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        delBtn.setImage(UIImage(systemName: "delete.left", withConfiguration: delCfg), for: .normal)
        delBtn.tintColor = .label
        delBtn.backgroundColor = specialKeyBg
        delBtn.layer.cornerRadius = 8
        delBtn.translatesAutoresizingMaskIntoConstraints = false
        delBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
        delBtn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        delBtn.addAction(UIAction { [weak self] _ in
            self?.onTapBackspace?()
        }, for: .touchUpInside)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleDelLongPress(_:)))
        longPress.minimumPressDuration = 0.32
        delBtn.addGestureRecognizer(longPress)
        bottomBar.addArrangedSubview(delBtn)

        addSubview(categoryLabel)
        addSubview(collectionView)
        addSubview(bottomBar)

        NSLayoutConstraint.activate([
            categoryLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            categoryLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            categoryLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            categoryLabel.heightAnchor.constraint(equalToConstant: 16),

            collectionView.topAnchor.constraint(equalTo: categoryLabel.bottomAnchor, constant: 2),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -4),

            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            bottomBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 38)
        ])
    }

    @objc private func handleDelLongPress(_ gesture: UILongPressGestureRecognizer) {
        onLongPressBackspace?(gesture)
    }

    private func selectCategory(_ index: Int, animated: Bool) {
        guard index >= 0 && index < categories.count else { return }
        selectedCategoryIndex = index
        if index == 0 {
            categories[0] = Category(title: "GẦN ĐÂY", symbol: "clock", emojis: SettingsStore.shared.recentEmojis)
        }
        categoryLabel.text = categories[index].title
        for (i, btn) in categoryButtons.enumerated() {
            btn.tintColor = (i == index) ? accentGreen : .secondaryLabel
            btn.backgroundColor = (i == index) ? accentGreen.withAlphaComponent(0.14) : .clear
        }
        collectionView.reloadData()
        if !categories[index].emojis.isEmpty {
            collectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .left, animated: animated)
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        categories[selectedCategoryIndex].emojis.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EmojiCell.reuseId, for: indexPath) as? EmojiCell else {
            return UICollectionViewCell()
        }
        cell.label.text = categories[selectedCategoryIndex].emojis[indexPath.item]
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let rows: CGFloat = 4
        let availH = max(120, collectionView.bounds.height - 4)
        let side = floor((availH - (rows - 1) * 4) / rows)
        return CGSize(width: max(34, side), height: max(32, side))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let emoji = categories[selectedCategoryIndex].emojis[indexPath.item]
        SettingsStore.shared.recordRecentEmoji(emoji)
        onSelectEmoji?(emoji)
    }
}

private final class EmojiCell: UICollectionViewCell {
    static let reuseId = "EmojiCell"
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = UIFont.systemFont(ofSize: 26)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
