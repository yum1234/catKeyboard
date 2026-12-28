import UIKit

/// Searches Emoji Kitchen and copies the chosen image, ready to paste into a chat.
/// iOS keyboards can't insert images themselves, so unlike on Android the last step is a paste.
final class KeyboardViewController: UIInputViewController, UICollectionViewDataSource,
    UICollectionViewDelegate {
    private static let hint = "Search: cat, cat + fire, sad"

    private let images = ImageStore()
    private let searchQueue = DispatchQueue(label: "search", qos: .userInitiated)
    private var index: EmojiIndex? // only touched on searchQueue
    private var query = ""
    private var typed = "" // the last search typed by hand, not one borrowed from an image
    private lazy var picks = Picks(UserDefaults.standard.stringArray(forKey: "picks") ?? [])
    private var searchID = 0
    private var toastID = 0
    private var results: [Combo] = []

    private let queryLabel = UILabel()
    private let statusLabel = UILabel()
    private let toastLabel = UILabel()
    private let toastBox = UIView()
    private let keys = UIStackView()
    private var rowHeights: [NSLayoutConstraint] = []
    private lazy var height = view.heightAnchor.constraint(equalToConstant: 390)
    private lazy var grid: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 64, height: 64)
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.sectionInset = UIEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.register(ImageCell.self, forCellWithReuseIdentifier: "cell")
        return grid
    }()

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        buildViews()
        height.priority = UILayoutPriority(999)
        height.isActive = true
        searchQueue.async { [images] in images.trim() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keys.isHidden = false
        setQuery("")
    }

    override func viewWillLayoutSubviews() {
        let wide = traitCollection.verticalSizeClass == .compact
        height.constant = wide ? 260 : 390
        rowHeights.forEach { $0.constant = wide ? 30 : 42 }
        super.viewWillLayoutSubviews()
    }

    // MARK: Search

    private func setQuery(_ text: String, byHand: Bool = true) {
        query = text
        if byHand { typed = text }
        queryLabel.text = text.isEmpty ? Self.hint : text
        queryLabel.textColor = text.isEmpty ? .secondaryLabel : .label
        guard hasFullAccess else {
            // Without it iOS blocks both the downloads and the clipboard.
            results = []
            grid.reloadData()
            statusLabel.text = "Turn on Allow Full Access for catKeyboard in "
                + "Settings > General > Keyboard > Keyboards. It is needed to download and copy images."
            return
        }
        searchID += 1
        let id = searchID
        let recents = self.recents
        // What was chosen for these words before goes first.
        let chosen = byHand ? picks.first(text) : []
        if results.isEmpty { statusLabel.text = "Loading…" }
        searchQueue.async { [weak self] in
            guard let self else { return }
            if self.index == nil, let file = Bundle.main.url(forResource: "kitchen", withExtension: "bin") {
                self.index = try? EmojiIndex(data: Data(contentsOf: file))
            }
            guard let index = self.index else { return }
            var found: [Combo]
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                var seen = Set<String>()
                found = (index.find(recents) + index.search("cat")).filter { seen.insert($0.id).inserted }
            } else {
                var seen = Set<String>()
                found = (index.find(chosen) + index.search(text)).filter { seen.insert($0.id).inserted }
            }
            DispatchQueue.main.async {
                guard id == self.searchID else { return } // a newer keystroke has taken over
                self.results = found
                self.grid.reloadData()
                self.grid.setContentOffset(.zero, animated: false)
                self.statusLabel.text = found.isEmpty ? "No combinations found" : nil
            }
        }
    }

    private var recents: [String] {
        UserDefaults.standard.stringArray(forKey: "recents") ?? []
    }

    private func remember(_ combo: Combo) {
        let ids = [combo.id] + recents.filter { $0 != combo.id }
        UserDefaults.standard.set(Array(ids.prefix(24)), forKey: "recents")
        picks.add(combo.id, typed: typed)
        UserDefaults.standard.set(picks.lines, forKey: "picks")
    }

    // MARK: Copying

    private func send(_ combo: Combo) {
        images.png(combo) { [weak self] file in
            guard let self else { return }
            guard let file, let data = try? Data(contentsOf: file) else {
                self.toast("Couldn't load that image. Check your connection.")
                return
            }
            UIPasteboard.general.setData(data, forPasteboardType: "public.png")
            self.remember(combo)
            self.toast("Copied. Tap the message box and choose Paste.")
        }
    }

    private func toast(_ text: String) {
        toastLabel.text = text
        toastBox.isHidden = false
        toastID += 1
        let id = toastID
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.toastID == id { self?.toastBox.isHidden = true }
        }
    }

    // MARK: Grid

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        results.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
        -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath) as! ImageCell
        let combo = results[indexPath.item]
        cell.combo = combo
        cell.accessibilityLabel = combo.label
        cell.imageView.image = images.cachedThumb(combo)
        if cell.imageView.image == nil {
            images.thumb(combo) { [weak cell] image in
                // The cell may be showing something else by the time the image arrives.
                if cell?.combo == combo { cell?.imageView.image = image }
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        send(results[indexPath.item])
    }

    /// A long press puts the words that describe an image in the search box, to find others like it.
    @objc private func showSimilar(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began,
              let at = grid.indexPathForItem(at: press.location(in: grid)),
              at.item < results.count else { return }
        let combo = results[at.item]
        searchQueue.async { [weak self] in
            guard let self, let words = self.index?.describe(combo) else { return }
            DispatchQueue.main.async {
                self.keys.isHidden = false
                self.setQuery(words, byHand: false)
            }
        }
    }

    /// Browsing: give the letters' space to the results. Tap the search box to undo.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        keys.isHidden = true
    }

    @objc private func showKeys() {
        keys.isHidden = false
    }

    // MARK: Views

    private func buildViews() {
        let globe = UIButton(type: .system)
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.accessibilityLabel = "Next keyboard"
        // Apple's handler: a tap switches keyboard, a long press lists them.
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        style(globe)

        queryLabel.font = .systemFont(ofSize: 16)
        // A long description keeps its end, where the typing is, in view.
        queryLabel.lineBreakMode = .byTruncatingHead
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(showSimilar(_:))))
        let queryBox = UIView()
        queryBox.backgroundColor = .systemBackground
        queryBox.layer.cornerRadius = 6
        queryBox.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(showKeys)))
        pin(queryLabel, in: queryBox, inset: 10)

        let clear = key("✕", label: "Clear search") { [weak self] in self?.setQuery("") }
        let top = row([globe, queryBox, clear], equal: false)
        globe.widthAnchor.constraint(equalToConstant: 44).isActive = true
        clear.widthAnchor.constraint(equalToConstant: 40).isActive = true

        statusLabel.textAlignment = .center
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        toastLabel.textColor = .white
        toastLabel.font = .systemFont(ofSize: 14)
        toastLabel.numberOfLines = 0
        toastLabel.textAlignment = .center
        toastBox.backgroundColor = UIColor(white: 0.15, alpha: 0.9)
        toastBox.layer.cornerRadius = 8
        toastBox.isHidden = true
        toastBox.isUserInteractionEnabled = false
        pin(toastLabel, in: toastBox, inset: 8)

        let content = UIView()
        pin(grid, in: content, inset: 0)
        pin(statusLabel, in: content, inset: 16)
        statusLabel.isUserInteractionEnabled = false
        toastBox.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(toastBox)
        NSLayoutConstraint.activate([
            toastBox.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            toastBox.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            toastBox.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -16),
        ])

        keys.axis = .vertical
        keys.spacing = 6
        for letters in ["qwertyuiop", "asdfghjkl", "zxcvbnm"] {
            var buttons = letters.map { letter in
                key(String(letter)) { [weak self] in self?.type(String(letter)) }
            }
            if letters.count == 7 {
                buttons.append(key("⌫", label: "Backspace") { [weak self] in
                    guard let self else { return }
                    self.setQuery(String(self.query.dropLast()))
                })
            }
            let letterRow = row(buttons, equal: true)
            if letters.count == 9 {
                letterRow.isLayoutMarginsRelativeArrangement = true
                letterRow.layoutMargins = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
            }
            keys.addArrangedSubview(letterRow)
        }
        let plus = key("+") { [weak self] in
            guard let self else { return }
            self.setQuery(self.query.trimmingCharacters(in: .whitespaces) + " + ")
        }
        let space = key("space") { [weak self] in
            guard let self, !self.query.isEmpty, !self.query.hasSuffix(" ") else { return }
            self.setQuery(self.query + " ")
        }
        plus.widthAnchor.constraint(equalToConstant: 60).isActive = true
        keys.addArrangedSubview(row([plus, space], equal: false))
        for keyRow in keys.arrangedSubviews {
            rowHeights.append(keyRow.heightAnchor.constraint(equalToConstant: 42))
        }
        NSLayoutConstraint.activate(rowHeights)

        let root = UIStackView(arrangedSubviews: [top, content, keys])
        root.axis = .vertical
        root.spacing = 6
        top.heightAnchor.constraint(equalToConstant: 40).isActive = true
        pin(root, in: view, inset: 4)
    }

    private func type(_ letter: String) {
        setQuery(query + letter)
    }

    private func row(_ views: [UIView], equal: Bool) -> UIStackView {
        let row = UIStackView(arrangedSubviews: views)
        row.spacing = 4
        row.distribution = equal ? .fillEqually : .fill
        return row
    }

    private func key(_ title: String, label: String? = nil, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: title.count > 1 ? 15 : 21)
        button.accessibilityLabel = label
        style(button)
        return button
    }

    private func style(_ button: UIButton) {
        button.tintColor = .label
        button.setTitleColor(.label, for: .normal)
        button.backgroundColor = .systemBackground
        button.layer.cornerRadius = 6
    }

    private func pin(_ child: UIView, in parent: UIView, inset: CGFloat) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
        ])
    }
}

private final class ImageCell: UICollectionViewCell {
    let imageView = UIImageView()
    var combo: Combo?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.frame = contentView.bounds.insetBy(dx: 3, dy: 3)
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.contentMode = .scaleAspectFit
        contentView.addSubview(imageView)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }
}
