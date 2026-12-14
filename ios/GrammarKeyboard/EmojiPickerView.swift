import UIKit

/// Native iPhone-style Emoji picker powered by Unicode CLDR + Emojibase (1,600+ emojis),
/// with Recent emojis, 7 categories, horizontal grid, bilingual search trigger, ABC & Backspace.
final class EmojiPickerView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Category {
        let title: String
        let symbol: String
        let emojis: [String]
    }

    var onSelectEmoji: ((String) -> Void)?
    var onTapSearch: (() -> Void)?
    var onTapABC: (() -> Void)?
    var onTapBackspace: (() -> Void)?
    var onLongPressBackspace: ((UILongPressGestureRecognizer) -> Void)?

    private let headerRow = UIStackView()
    private let categoryLabel = UILabel()
    private let searchButton = UIButton(type: .system)
    private let collectionView: UICollectionView
    private let bottomBar = UIStackView()
    private var categoryButtons: [UIButton] = []

    private var selectedCategoryIndex = 1 // Start on Smileys
    private var categories: [Category] = []

    private let accentGreen = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
    private let specialKeyBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.20, blue: 0.21, alpha: 1.0)
            : UIColor(red: 0.68, green: 0.70, blue: 0.75, alpha: 1.0)
    }
    private let searchPillBg = UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.14)
            : UIColor(white: 1.0, alpha: 0.85)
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
        let engine = EmojiSearchEngine.shared
        let specs: [(title: String, symbol: String, catIdx: Int, fallback: [String])] = [
            ("MẶT CƯỜI", "face.smiling", 0, ["😀","😃","😄","😁","😆","😅","🤣","😂","🙂","😉","😊","🥰","😍","🤩","😘","😋","🤔","😎","😢","😭","😡","🔥"]),
            ("NGƯỜI & CỬ CHỈ", "hand.wave", 1, ["👋","👌","✌️","🤞","👍","👎","👏","🙌","🤝","🙏","💪","👀","🧠","❤️"]),
            ("ĐỘNG VẬT & THIÊN NHIÊN", "pawprint", 2, ["🐶","🐱","🐭","🐹","🐰","🦊","🐻","🐼","🌸","🌹","🌻","🍀","☀️","🌙","⭐","🔥","💧","🌈","🌧️"]),
            ("ĐỒ ĂN & UỐNG", "fork.knife", 3, ["🍎","🍌","🍓","🍞","🍔","🍟","🍕","🍜","🍣","🍰","🎂","☕️","🧋","🍺","🍻"]),
            ("DU LỊCH & ĐỊA ĐIỂM", "car", 4, ["🚗","🚕","🚌","🛵","✈️","🚀","🏠","🏢","🏖️","🏔️","🗼","🌍"]),
            ("HOẠT ĐỘNG & ĐỒ VẬT", "sportscourt", 5, ["⚽️","🏀","🎮","🎵","🎬","📱","💻","⌨️","📷","💡","📚","✏️","🎁","🎉","💰","⏰"]),
            ("BIỂU TƯỢNG & CỜ", "heart", 6, ["❤️","🧡","💛","💚","💙","💜","💯","✅","❌","❓","❗️","⚠️","🔔","✨","🇻🇳","🇺🇸"])
        ]

        var built: [Category] = [
            Category(title: "GẦN ĐÂY", symbol: "clock", emojis: SettingsStore.shared.recentEmojis)
        ]
        for s in specs {
            let loaded = engine.emojis(inCategory: s.catIdx)
            built.append(Category(title: s.title, symbol: s.symbol, emojis: loaded.isEmpty ? s.fallback : loaded))
        }
        categories = built
    }

    private func setupUI() {
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        categoryLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        categoryLabel.textColor = .secondaryLabel
        categoryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        var searchCfg = UIButton.Configuration.filled()
        searchCfg.title = "Tìm emoji"
        searchCfg.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        searchCfg.imagePadding = 4
        searchCfg.cornerStyle = .capsule
        searchCfg.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 9)
        searchCfg.baseBackgroundColor = searchPillBg
        searchCfg.baseForegroundColor = .secondaryLabel
        searchCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 11, weight: .medium)
            return out
        }
        searchButton.configuration = searchCfg
        searchButton.addAction(UIAction { [weak self] _ in
            self?.onTapSearch?()
        }, for: .touchUpInside)

        headerRow.addArrangedSubview(categoryLabel)
        headerRow.addArrangedSubview(searchButton)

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
        abcBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
        abcBtn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        abcBtn.addAction(UIAction { [weak self] _ in
            self?.onTapABC?()
        }, for: .touchUpInside)
        bottomBar.addArrangedSubview(abcBtn)

        let catStack = UIStackView()
        catStack.axis = .horizontal
        catStack.distribution = .fillEqually
        catStack.spacing = 1
        for (idx, cat) in categories.enumerated() {
            let btn = UIButton(type: .system)
            let cfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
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
        delBtn.widthAnchor.constraint(equalToConstant: 42).isActive = true
        delBtn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        delBtn.addAction(UIAction { [weak self] _ in
            self?.onTapBackspace?()
        }, for: .touchUpInside)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleDelLongPress(_:)))
        longPress.minimumPressDuration = 0.32
        delBtn.addGestureRecognizer(longPress)
        bottomBar.addArrangedSubview(delBtn)

        addSubview(headerRow)
        addSubview(collectionView)
        addSubview(bottomBar)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            headerRow.heightAnchor.constraint(equalToConstant: 24),

            collectionView.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 2),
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
        categoryLabel.text = "\(categories[index].title) (\(categories[index].emojis.count))"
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
        let availH = max(116, collectionView.bounds.height - 4)
        let side = floor((availH - (rows - 1) * 4) / rows)
        return CGSize(width: max(34, side), height: max(30, side))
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
