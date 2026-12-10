import UIKit

// MARK: - Theme (Gboard-like; follows system light/dark)
extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
enum Theme {
    static func dyn(_ l: UInt32, _ d: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: d) : UIColor(hex: l) }
    }
    static let bg     = dyn(0xECEFF1, 0x202124)
    static let key    = dyn(0xFFFFFF, 0x3C4043)
    static let fnKey  = dyn(0xD5DADF, 0x2D2F31)
    static let accent = dyn(0xC2D7F8, 0x8AB4F8)
    static let text   = dyn(0x202124, 0xE8EAED)
}

func sym(_ name: String, _ size: CGFloat = 18) -> UIImage? {
    UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular))
}

// MARK: - Views

/// Container that lets UIDevice.current.playInputClick() work (respects the user's Keyboard Clicks setting).
final class ClickView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

/// One row of keys, laid out by weight. Touches anywhere in the row (including the gaps
/// between keys and rows) go to the nearest key, so there are no dead zones.
final class RowView: UIView {
    var items: [(view: UIView, weight: CGFloat)] = []
    var gap: CGFloat = 5

    func add(_ v: UIView, _ w: CGFloat) { items.append((v, w)); addSubview(v) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let total = items.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return }
        let unit = (bounds.width - gap * CGFloat(items.count - 1)) / total
        var x: CGFloat = 0
        for item in items {
            item.view.frame = CGRect(x: x, y: 0, width: unit * item.weight, height: bounds.height)
            x += unit * item.weight + gap
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -4).contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled, self.point(inside: point, with: event) else { return nil }
        var best: UIView?
        var bestD = CGFloat.greatestFiniteMagnitude
        for item in items where item.view.isUserInteractionEnabled && !item.view.isHidden {
            let f = item.view.frame
            let d = point.x < f.minX ? f.minX - point.x : (point.x > f.maxX ? point.x - f.maxX : 0)
            if d < bestD { bestD = d; best = item.view }
        }
        return best
    }
}

/// Scrollable grid used for the emoji and clipboard panels.
final class GridPanel: UIScrollView {
    var cells: [UIView] = []
    var cols = 8
    var cellH: CGFloat = 44

    override init(frame: CGRect) {
        super.init(frame: frame)
        delaysContentTouches = false          // taps register instantly
        showsVerticalScrollIndicator = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func setCells(_ c: [UIView]) {
        subviews.forEach { $0.removeFromSuperview() }
        cells = c
        c.forEach { addSubview($0) }
        contentOffset = .zero
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width / CGFloat(cols)
        for (i, c) in cells.enumerated() {
            c.frame = CGRect(x: CGFloat(i % cols) * w, y: CGFloat(i / cols) * cellH, width: w, height: cellH)
        }
        let rows = CGFloat((cells.count + cols - 1) / cols)
        contentSize = CGSize(width: bounds.width, height: rows * cellH)
    }
}

enum KeyKind { case char, shift, delete, mode(KeyboardViewController.Mode), space, ret, emoji, globe }

final class KeyButton: UIButton {
    let kind: KeyKind
    var value: String
    let isFn: Bool
    var fill: UIColor?

    init(kind: KeyKind, value: String = "", isFn: Bool = false) {
        self.kind = kind; self.value = value; self.isFn = isFn
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18; layer.shadowRadius = 0; layer.shadowOffset = CGSize(width: 0, height: 1)
        setTitleColor(Theme.text, for: .normal)
        tintColor = Theme.text
        titleLabel?.font = .systemFont(ofSize: isFn ? 16 : 23)
        refreshBackground()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var isHighlighted: Bool { didSet { refreshBackground() } }
    func refreshBackground() {
        backgroundColor = isHighlighted ? Theme.accent : (fill ?? (isFn ? Theme.fnKey : Theme.key))
    }
}

// MARK: - Keyboard
final class KeyboardViewController: UIInputViewController {
    enum Mode { case letters, numbers, symbols, emoji, clipboard }
    enum Shift { case off, on, locked }
    struct Clip: Codable { var text: String; var date: Date }
    struct Undo { var original: String; var corrected: String; var trailer: String }

    // State
    var ready = false
    var mode = Mode.letters
    var shift = Shift.on
    var renderedShift: Shift?
    var toolbarOpen = false
    var lastShiftTap = Date.distantPast
    var letterButtons: [KeyButton] = []
    var shiftButton: KeyButton?
    var suggestionButtons: [UIButton] = []
    var suggestWork: DispatchWorkItem?
    var emojiTab = 1
    var deleteTimer: Timer?
    var undo: Undo?
    var fieldSignature = ""
    var panCarry: CGFloat = 0
    var proxy: UITextDocumentProxy { textDocumentProxy }
    lazy var lang: String = UITextChecker.availableLanguages.first { $0.hasPrefix("en") } ?? "en_US"
    let checker = UITextChecker()
    let impact = UIImpactFeedbackGenerator(style: .light)

    // Prefs (persisted on device)
    let ud = UserDefaults.standard
    var numberRow: Bool { get { ud.bool(forKey: "numRow") } set { ud.set(newValue, forKey: "numRow") } }
    var oneHand: Int { get { ud.integer(forKey: "oneHand") } set { ud.set(newValue, forKey: "oneHand") } } // 0 off, 1 left, 2 right
    var haptics: Bool { get { ud.object(forKey: "haptics") as? Bool ?? true } set { ud.set(newValue, forKey: "haptics") } }
    var pinned: [String] { get { ud.stringArray(forKey: "pinned") ?? [] } set { ud.set(newValue, forKey: "pinned") } }
    var recents: [String] { get { ud.stringArray(forKey: "recents") ?? [] } set { ud.set(Array(newValue.prefix(24)), forKey: "recents") } }
    var clips: [Clip] {
        get { ud.data(forKey: "clips").flatMap { try? JSONDecoder().decode([Clip].self, from: $0) } ?? [] }
        set { ud.set(try? JSONEncoder().encode(Array(newValue.prefix(30))), forKey: "clips") }
    }

    // Layout
    var compact: Bool { traitCollection.verticalSizeClass == .compact }
    var rowH: CGFloat { compact ? 34 : 46 }
    var topH: CGFloat { compact ? 36 : 44 }

    // Views
    let container = ClickView(), topBar = UIView(), body = UIView()
    let exitOneHand = UIButton(type: .system)
    var heightC: NSLayoutConstraint!, topHC: NSLayoutConstraint!
    var cLead: NSLayoutConstraint!, cTrail: NSLayoutConstraint!, cWidth: NSLayoutConstraint!
    var preview: UIView?
    var altStrip: UIView?, altLabels: [UILabel] = [], altValues: [String] = [], altSelected: String?

    let alternates: [String: [String]] = [
        "q": ["1"], "w": ["2"], "e": ["3", "é", "è", "ê", "ë", "ē"], "r": ["4"], "t": ["5"], "y": ["6", "ý", "ÿ"],
        "u": ["7", "ú", "ù", "û", "ü", "ū"], "i": ["8", "í", "ì", "î", "ï", "ī"], "o": ["9", "ó", "ò", "ô", "ö", "õ", "œ", "ø"],
        "p": ["0"], "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"], "s": ["ß", "ś", "š"], "d": ["ď"], "c": ["ç", "ć", "č"],
        "n": ["ñ", "ń"], "z": ["ž", "ź", "ż"], "l": ["ł"],
        ".": [",", "?", "!", "'", "\"", ":", ";", "-", "…"], ",": ["'", "\"", ";", ":"],
        "-": ["–", "—", "•"], "$": ["€", "£", "¥", "¢"], "0": ["°"], "!": ["¡"], "?": ["¿"]
    ]
    let emojiSets: [(String, [String])] = [
        ("😀", "😀 😃 😄 😁 😆 😅 😂 🤣 🙂 😉 😊 😇 🥰 😍 🤩 😘 😋 😛 😜 🤪 🤔 🤨 😐 😑 🙄 😏 😴 😎 🤓 😭 😢 😡 🥺 😱 🥳 🤯 🥵 🥶 😈".split(separator: " ").map(String.init)),
        ("👍", "👍 👎 👌 ✌️ 🤞 🤟 🤘 👋 🙏 💪 👏 🙌 🤝 👀 🧠 ❤️ 🧡 💛 💚 💙 💜 🖤 💔 🔥 ✨ 💯 🎉 ⭐ ✅ ❌ 💀".split(separator: " ").map(String.init)),
        ("🐶", "🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🐔 🐧 🦉 🐺 🐴 🦄 🐝 🦋 🐢 🐍 🐙 🐬 🐳 🦈 🌸 🌹 🌲".split(separator: " ").map(String.init)),
        ("🍔", "🍎 🍌 🍇 🍓 🍉 🍑 🥑 🍅 🥕 🌽 🍞 🧀 🍔 🍟 🍕 🌭 🌮 🍣 🍜 🍝 🍩 🍪 🎂 🍫 🍿 ☕ 🍵 🍺 🍷 🥤 ⚽ 🏀 🎮 🚗 ✈️ 🏠".split(separator: " ").map(String.init))
    ]

    // MARK: Field awareness
    var kbType: UIKeyboardType { proxy.keyboardType ?? .default }
    var numericField: Bool { [UIKeyboardType.numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad].contains(kbType) }
    /// Autocorrect / suggestions / double-space-period only where they make sense.
    var smart: Bool {
        if proxy.isSecureTextEntry == true { return false }
        if proxy.autocorrectionType == UITextAutocorrectionType.no { return false }
        if numericField { return false }
        return ![UIKeyboardType.emailAddress, .URL, .namePhonePad].contains(kbType)
    }
    func signature() -> String {
        "\(kbType.rawValue)|\((proxy.returnKeyType ?? .default).rawValue)|\((proxy.autocapitalizationType ?? .sentences).rawValue)|\(proxy.isSecureTextEntry == true)"
    }
    func syncField() {
        guard ready else { return }
        let sig = signature()
        guard sig != fieldSignature else { return }
        fieldSignature = sig
        mode = numericField ? .numbers : .letters
        undo = nil
        rebuild(); refreshTopBar()
    }

    // MARK: Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        inputView?.allowsSelfSizing = true
        view.backgroundColor = Theme.bg
        container.translatesAutoresizingMaskIntoConstraints = false
        topBar.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(container); container.addSubview(topBar); container.addSubview(body)

        cLead = container.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        cTrail = container.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        cWidth = container.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.82)
        heightC = view.heightAnchor.constraint(equalToConstant: 300)
        heightC.priority = UILayoutPriority(999)
        topHC = topBar.heightAnchor.constraint(equalToConstant: 44)
        NSLayoutConstraint.activate([
            heightC, topHC,
            container.topAnchor.constraint(equalTo: view.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            topBar.topAnchor.constraint(equalTo: container.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            body.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        exitOneHand.setImage(sym("arrow.up.left.and.arrow.down.right"), for: .normal)
        exitOneHand.tintColor = Theme.text
        exitOneHand.addAction(UIAction { [weak self] _ in self?.oneHand = 0; self?.applyOneHand() }, for: .touchUpInside)
        view.addSubview(exitOneHand)

        applyOneHand()
        ready = true
        fieldSignature = ""
        syncField()
        if suggestionButtons.isEmpty && topBar.subviews.isEmpty { rebuild(); refreshTopBar() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        impact.prepare()
        captureClipboard(); pruneClips()
        fieldSignature = ""; syncField()
        updateAutoShift(); updateLetterCase(); updateSuggestions()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Removes iOS's slight delay on keys near the screen edges (q, p, a, l, delete...).
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false; $0.delaysTouchesEnded = false }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let free = view.bounds.width * 0.18
        exitOneHand.isHidden = oneHand == 0
        exitOneHand.frame = CGRect(x: oneHand == 1 ? view.bounds.width - free : 0, y: view.bounds.midY - 20, width: free, height: 40)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if ready, previous?.verticalSizeClass != traitCollection.verticalSizeClass { rebuild(); refreshTopBar() }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        syncField()
        if Date().timeIntervalSince(lastShiftTap) > 3 { updateAutoShift(); updateLetterCase() }
        updateSuggestions()
    }

    func applyOneHand() {
        [cLead, cTrail, cWidth].forEach { $0?.isActive = false }
        switch oneHand {
        case 1: cLead.isActive = true; cWidth.isActive = true
        case 2: cTrail.isActive = true; cWidth.isActive = true
        default: cLead.isActive = true; cTrail.isActive = true
        }
        view.setNeedsLayout()
    }

    func updateHeight() {
        topHC.constant = topH
        heightC.constant = topH + CGFloat(numberRow ? 5 : 4) * (rowH + 8) + 8
    }

    // MARK: Build keyboard
    func spacer() -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }

    func makeKey(_ kind: KeyKind, _ value: String = "", title: String? = nil, icon: String? = nil, fn: Bool = false) -> KeyButton {
        let b = KeyButton(kind: kind, value: value, isFn: fn)
        if let icon { b.setImage(sym(icon), for: .normal) } else { b.setTitle(title ?? value, for: .normal) }
        b.accessibilityTraits = .keyboardKey
        switch kind {
        case .delete:
            b.accessibilityLabel = "Delete"
            b.addTarget(self, action: #selector(deleteDown), for: .touchDown)
            b.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        case .globe:
            b.accessibilityLabel = "Next keyboard"
            b.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        default:
            b.addTarget(self, action: #selector(keyDown(_:)), for: .touchDown)
            b.addTarget(self, action: #selector(keyUp(_:)), for: .touchUpInside)
            b.addTarget(self, action: #selector(keyCancel(_:)), for: [.touchUpOutside, .touchCancel])
        }
        if case .char = kind, alternates[value.lowercased()] != nil {
            b.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:))))
        }
        if case .space = kind {
            b.accessibilityLabel = "Space"
            b.titleLabel?.font = .systemFont(ofSize: 14)
            b.setTitle("English", for: .normal)
            b.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(spacePan(_:))))
        }
        if case .shift = kind { b.accessibilityLabel = "Shift" }
        if case .emoji = kind { b.accessibilityLabel = "Emoji" }
        if case .ret = kind { b.accessibilityLabel = "Return"; b.fill = Theme.accent; b.refreshBackground() }
        return b
    }

    func makeRow(lead: [(UIView, CGFloat)] = [], chars: String, trail: [(UIView, CGFloat)] = [], pad: CGFloat = 0, letters: Bool = true) -> RowView {
        let r = RowView()
        if pad > 0 { r.add(spacer(), pad) }
        lead.forEach { r.add($0.0, $0.1) }
        for c in chars {
            let k = makeKey(.char, String(c))
            if letters { letterButtons.append(k) }
            r.add(k, 1)
        }
        trail.forEach { r.add($0.0, $0.1) }
        if pad > 0 { r.add(spacer(), pad) }
        return r
    }

    func returnIcon() -> String {
        switch proxy.returnKeyType ?? .default {
        case .search: return "magnifyingglass"
        case .send: return "paperplane.fill"
        case .go, .next, .continue: return "arrow.right"
        default: return "return"
        }
    }

    func bottomRow(first: KeyButton) -> RowView {
        let r = RowView()
        r.add(first, 1.5)
        if needsInputModeSwitchKey { r.add(makeKey(.globe, icon: "globe", fn: true), 1) }
        let punct = kbType == .emailAddress ? "@" : (kbType == .URL ? "/" : ",")
        r.add(makeKey(.char, punct), 1)
        r.add(makeKey(.emoji, icon: "face.smiling", fn: true), 1)
        r.add(makeKey(.space), needsInputModeSwitchKey ? 3 : 4)
        r.add(makeKey(.char, "."), 1)
        r.add(makeKey(.ret, icon: returnIcon(), fn: true), 1.5)
        return r
    }

    func rebuild() {
        body.subviews.forEach { $0.removeFromSuperview() }
        letterButtons = []; shiftButton = nil; renderedShift = nil
        updateHeight()
        if mode == .emoji || mode == .clipboard { buildPanel(); return }

        let stack = UIStackView()
        stack.axis = .vertical; stack.spacing = 8; stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: body.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -3)
        ])
        let del = makeKey(.delete, icon: "delete.left", fn: true)

        switch mode {
        case .letters:
            if numberRow { stack.addArrangedSubview(makeRow(chars: "1234567890", letters: false)) }
            stack.addArrangedSubview(makeRow(chars: "qwertyuiop"))
            stack.addArrangedSubview(makeRow(chars: "asdfghjkl", pad: 0.5))
            let sh = makeKey(.shift, icon: "shift", fn: true); shiftButton = sh
            stack.addArrangedSubview(makeRow(lead: [(sh, 1.5)], chars: "zxcvbnm", trail: [(del, 1.5)]))
            stack.addArrangedSubview(bottomRow(first: makeKey(.mode(.numbers), title: "?123", fn: true)))
        case .numbers:
            stack.addArrangedSubview(makeRow(chars: "1234567890", letters: false))
            stack.addArrangedSubview(makeRow(chars: "-/:;()$&@\"", letters: false))
            stack.addArrangedSubview(makeRow(lead: [(makeKey(.mode(.symbols), title: "=\\<", fn: true), 1.5)], chars: ".,?!'", trail: [(del, 1.5)], pad: 0.5, letters: false))
            stack.addArrangedSubview(bottomRow(first: makeKey(.mode(.letters), title: "ABC", fn: true)))
        case .symbols:
            stack.addArrangedSubview(makeRow(chars: "[]{}#%^*+=", letters: false))
            stack.addArrangedSubview(makeRow(chars: "_\\|~<>€£¥•", letters: false))
            stack.addArrangedSubview(makeRow(lead: [(makeKey(.mode(.numbers), title: "?123", fn: true), 1.5)], chars: ".,?!'", trail: [(del, 1.5)], pad: 0.5, letters: false))
            stack.addArrangedSubview(bottomRow(first: makeKey(.mode(.letters), title: "ABC", fn: true)))
        default: break
        }
        if mode == .letters { updateAutoShift() }
        updateLetterCase()
    }

    func openPanel(_ m: Mode) {
        mode = m
        if m == .emoji { emojiTab = recents.isEmpty ? 1 : 0 }
        if m == .clipboard { captureClipboard(); pruneClips() }
        rebuild(); refreshTopBar()
    }

    func buildPanel() {
        let panel = GridPanel(frame: .zero)
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.cellH = compact ? 38 : 44
        let bottom = RowView()
        bottom.translatesAutoresizingMaskIntoConstraints = false
        bottom.add(makeKey(.mode(.letters), title: "ABC", fn: true), 1.5)

        func message(_ s: String) -> UILabel {
            let l = UILabel()
            l.text = s; l.textAlignment = .center; l.numberOfLines = 2
            l.textColor = Theme.text.withAlphaComponent(0.6); l.font = .systemFont(ofSize: 15)
            return l
        }

        if mode == .emoji {
            let sets: [(String, [String])] = [("🕒", recents)] + emojiSets
            emojiTab = min(emojiTab, sets.count - 1)
            panel.cols = 8
            let items = sets[emojiTab].1
            if items.isEmpty { panel.cols = 1; panel.setCells([message("Emoji you use will show up here")]) }
            else {
                panel.setCells(items.map { e -> UIView in
                    let b = UIButton(type: .system)
                    b.setTitle(e, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 28)
                    b.addAction(UIAction { [weak self] _ in
                        self?.feedback(); self?.commit(e)
                        self?.recents = [e] + (self?.recents ?? []).filter { $0 != e }
                    }, for: .touchUpInside)
                    return b
                })
            }
            for (i, set) in sets.enumerated() {
                let t = UIButton(type: .system)
                t.setTitle(set.0, for: .normal); t.titleLabel?.font = .systemFont(ofSize: 22)
                t.alpha = i == emojiTab ? 1 : 0.45
                t.addAction(UIAction { [weak self] _ in self?.emojiTab = i; self?.rebuild() }, for: .touchUpInside)
                bottom.add(t, 1)
            }
            bottom.add(makeKey(.delete, icon: "delete.left", fn: true), 1.5)
        } else {
            panel.cols = 1
            let recentTexts = clips.map { $0.text }.filter { !pinned.contains($0) }
            let all = pinned + recentTexts
            if !hasFullAccess {
                panel.setCells([message("Turn on “Allow Full Access” in Settings to use the clipboard")])
            } else if all.isEmpty {
                panel.setCells([message("Copy something and it shows up here. Pin it to keep it.")])
            } else {
                panel.setCells(all.map { s -> UIView in
                    let isPinned = pinned.contains(s)
                    let row = RowView(); row.gap = 0
                    let b = UIButton(type: .system)
                    b.setTitle(s.replacingOccurrences(of: "\n", with: " "), for: .normal)
                    b.contentHorizontalAlignment = .leading
                    b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 8)
                    b.setTitleColor(Theme.text, for: .normal)
                    b.titleLabel?.lineBreakMode = .byTruncatingTail
                    b.addAction(UIAction { [weak self] _ in self?.commit(s) }, for: .touchUpInside)
                    let pin = iconButton(isPinned ? "pin.fill" : "pin", dim: !isPinned) { [weak self] in
                        guard let self else { return }
                        if isPinned { self.pinned.removeAll { $0 == s } } else { self.pinned.insert(s, at: 0) }
                        self.rebuild()
                    }
                    row.add(b, 8); row.add(pin, 1)
                    return row
                })
            }
            let clear = UIButton(type: .system)
            clear.setTitle("Clear unpinned", for: .normal); clear.setTitleColor(Theme.text, for: .normal)
            clear.addAction(UIAction { [weak self] _ in self?.clips = []; self?.rebuild() }, for: .touchUpInside)
            bottom.add(clear, 2.5)
            bottom.add(spacer(), 3)
            bottom.add(makeKey(.delete, icon: "delete.left", fn: true), 1.5)
        }
        body.addSubview(panel); body.addSubview(bottom)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: body.topAnchor, constant: 4),
            panel.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 3),
            panel.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -3),
            panel.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -4),
            bottom.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 3),
            bottom.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -3),
            bottom.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -4),
            bottom.heightAnchor.constraint(equalToConstant: rowH)
        ])
    }

    // MARK: Top bar (suggestions / toolbar). Built once per mode; suggestion titles are updated in place.
    func iconButton(_ name: String, dim: Bool = false, _ action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(sym(name), for: .normal)
        b.tintColor = Theme.text; b.alpha = dim ? 0.4 : 1
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    func refreshTopBar() {
        topBar.subviews.forEach { $0.removeFromSuperview() }
        suggestionButtons = []
        let chev = iconButton(toolbarOpen ? "xmark" : "chevron.right") { [weak self] in
            guard let self else { return }
            self.toolbarOpen.toggle(); self.refreshTopBar()
        }
        chev.translatesAutoresizingMaskIntoConstraints = false
        let content = UIStackView(); content.distribution = .fillEqually
        content.translatesAutoresizingMaskIntoConstraints = false

        if mode == .emoji || mode == .clipboard {
            let l = UILabel(); l.text = mode == .emoji ? "Emoji" : "Clipboard"
            l.textAlignment = .center; l.textColor = Theme.text; l.font = .systemFont(ofSize: 16, weight: .medium)
            content.addArrangedSubview(l)
        } else if toolbarOpen {
            content.addArrangedSubview(iconButton("face.smiling") { [weak self] in self?.openPanel(.emoji) })
            content.addArrangedSubview(iconButton("doc.on.clipboard") { [weak self] in self?.openPanel(.clipboard) })
            content.addArrangedSubview(iconButton("number", dim: !numberRow) { [weak self] in
                guard let self else { return }
                self.numberRow.toggle(); self.rebuild(); self.refreshTopBar()
            })
            content.addArrangedSubview(iconButton("arrow.left.to.line") { [weak self] in
                self?.oneHand = 1; self?.toolbarOpen = false; self?.applyOneHand(); self?.refreshTopBar()
            })
            content.addArrangedSubview(iconButton("arrow.right.to.line") { [weak self] in
                self?.oneHand = 2; self?.toolbarOpen = false; self?.applyOneHand(); self?.refreshTopBar()
            })
            content.addArrangedSubview(iconButton("hand.tap", dim: !haptics) { [weak self] in
                guard let self else { return }
                self.haptics.toggle(); self.refreshTopBar()
            })
        } else {
            for i in 0..<3 {
                let b = UIButton(type: .system)
                b.setTitleColor(Theme.text, for: .normal)
                b.titleLabel?.font = .systemFont(ofSize: 17, weight: i == 1 ? .semibold : .regular)
                b.titleLabel?.lineBreakMode = .byTruncatingTail
                b.addAction(UIAction { [weak self, weak b] _ in
                    if let t = b?.currentTitle, !t.isEmpty { self?.applySuggestion(t) }
                }, for: .touchUpInside)
                suggestionButtons.append(b)
                content.addArrangedSubview(b)
            }
        }
        topBar.addSubview(chev); topBar.addSubview(content)
        NSLayoutConstraint.activate([
            chev.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            chev.widthAnchor.constraint(equalToConstant: 44),
            chev.topAnchor.constraint(equalTo: topBar.topAnchor),
            chev.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: chev.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -8),
            content.topAnchor.constraint(equalTo: topBar.topAnchor),
            content.bottomAnchor.constraint(equalTo: topBar.bottomAnchor)
        ])
        updateSuggestions()
    }

    /// Debounced so fast typing never waits on the spell checker.
    func updateSuggestions() {
        guard !suggestionButtons.isEmpty else { return }
        suggestWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let s = self.smart ? self.suggestions() : ["", "", ""]
            UIView.performWithoutAnimation {
                for (b, t) in zip(self.suggestionButtons, s) { b.setTitle(t, for: .normal); b.layoutIfNeeded() }
            }
        }
        suggestWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: work)
    }

    // MARK: Text logic
    func currentWord() -> String {
        let ctx = proxy.documentContextBeforeInput ?? ""
        return String(ctx.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
    }
    func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    func suggestions() -> [String] {
        let w = currentWord()
        if w.isEmpty {
            let ctx = proxy.documentContextBeforeInput ?? ""
            return ctx.isEmpty || ctx.hasSuffix(". ") ? ["I", "The", "I'm"] : ["", "", ""]
        }
        let r = NSRange(location: 0, length: (w as NSString).length)
        let wrong = checker.rangeOfMisspelledWord(in: w, range: r, startingAt: 0, wrap: false, language: lang).location != NSNotFound
        let guesses = wrong ? (checker.guesses(forWordRange: r, in: w, language: lang) ?? []) : []
        let comps = checker.completions(forPartialWordRange: r, in: w, language: lang) ?? []
        var list: [String] = []
        for s in guesses + comps where !list.contains(s) && s != w { list.append(s) }
        let upper = w.first?.isUppercase == true
        func fix(_ s: String) -> String { upper && !s.isEmpty ? cap(s) : s }
        let left = wrong ? "“\(w)”" : fix(list.count > 2 ? list[2] : "")
        return [left, fix(list.first ?? w), fix(list.count > 1 ? list[1] : "")]
    }

    func applySuggestion(_ raw: String) {
        let quoted = raw.hasPrefix("“")
        let w = currentWord()
        var text = raw.trimmingCharacters(in: CharacterSet(charactersIn: "“”"))
        if quoted { UITextChecker.learnWord(w); text = w }      // tapping your own word teaches it
        undo = nil
        for _ in w { proxy.deleteBackward() }
        proxy.insertText(text + " ")
        afterEdit()
    }

    /// Conservative: only fixes clear typos (close spelling, same first letter), never in
    /// email/URL/number/secure fields, never after digits or @ # / .
    func autocorrect(trailer: String) {
        undo = nil
        guard smart else { return }
        let ctx = proxy.documentContextBeforeInput ?? ""
        let w = currentWord()
        guard !w.isEmpty else { return }
        if let before = ctx.dropLast(w.count).last, before.isNumber || "@#/.".contains(before) { return }
        if w == "i" || w.hasPrefix("i'") { replace(w, with: "I" + w.dropFirst()); return }
        guard w.count >= 3, w != w.uppercased() else { return }
        let r = NSRange(location: 0, length: (w as NSString).length)
        guard checker.rangeOfMisspelledWord(in: w, range: r, startingAt: 0, wrap: false, language: lang).location != NSNotFound,
              let guess = checker.guesses(forWordRange: r, in: w, language: lang)?.first else { return }
        let lw = w.lowercased(), lg = guess.lowercased()
        guard lg != lw, lg.first == lw.first, editDistance(lw, lg) <= (w.count <= 4 ? 1 : 2) else { return }
        let fixed = w.first?.isUppercase == true ? cap(guess) : guess
        replace(w, with: fixed)
        undo = Undo(original: w, corrected: fixed, trailer: trailer)
    }

    func replace(_ w: String, with s: String) {
        for _ in w { proxy.deleteBackward() }
        proxy.insertText(s)
    }

    /// Optimal-string-alignment distance (a swapped pair like teh→the counts as 1).
    func editDistance(_ s: String, _ t: String) -> Int {
        let a = Array(s), b = Array(t)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }

    func commit(_ s: String) { undo = nil; proxy.insertText(s); afterEdit() }

    func typeText(_ t: String) {
        undo = nil
        if t.count == 1, let c = t.first, ".,!?;:".contains(c) { autocorrect(trailer: t) }
        proxy.insertText(t)
        if shift == .on { shift = .off }
        afterEdit()
    }

    func spaceTapped() {
        undo = nil
        let ctx = proxy.documentContextBeforeInput ?? ""
        if smart, ctx.hasSuffix(" "), !ctx.hasSuffix("  "), let c = ctx.dropLast().last, c.isLetter || c.isNumber {
            proxy.deleteBackward(); proxy.insertText(". ")          // double-space → ". "
        } else {
            autocorrect(trailer: " "); proxy.insertText(" ")
        }
        afterEdit()
    }

    func returnTapped() { autocorrect(trailer: "\n"); proxy.insertText("\n"); afterEdit() }

    func afterEdit() { updateAutoShift(); updateLetterCase(); updateSuggestions() }

    func updateAutoShift() {
        guard mode == .letters, shift != .locked else { return }
        let ctx = proxy.documentContextBeforeInput ?? ""
        var cap = false
        switch proxy.autocapitalizationType ?? .sentences {
        case .allCharacters: cap = true
        case .words: cap = ctx.isEmpty || ctx.hasSuffix(" ") || ctx.hasSuffix("\n")
        case .sentences: cap = ctx.isEmpty || [". ", "? ", "! ", "\n"].contains { ctx.hasSuffix($0) }
        default: cap = false
        }
        shift = cap ? .on : .off
    }

    func updateLetterCase() {
        guard renderedShift != shift else { return }
        renderedShift = shift
        for b in letterButtons { b.setTitle(shift == .off ? b.value.lowercased() : b.value.uppercased(), for: .normal) }
        let icon = shift == .locked ? "capslock.fill" : (shift == .on ? "shift.fill" : "shift")
        shiftButton?.setImage(sym(icon), for: .normal)
    }

    // MARK: Clipboard (needs Full Access). Unpinned clips expire after 1 hour.
    func captureClipboard() {
        guard hasFullAccess else { return }
        let pb = UIPasteboard.general
        guard pb.changeCount != ud.integer(forKey: "pbCount") else { return }
        ud.set(pb.changeCount, forKey: "pbCount")
        guard pb.hasStrings, let s = pb.string, !s.isEmpty, s.count <= 5000 else { return }
        clips = [Clip(text: s, date: Date())] + clips.filter { $0.text != s }
    }
    func pruneClips() {
        let keep = pinned
        clips = clips.filter { keep.contains($0.text) || -$0.date.timeIntervalSinceNow < 3600 }
    }

    // MARK: Key events
    func feedback() {
        if haptics && hasFullAccess { impact.impactOccurred(); impact.prepare() }
        UIDevice.current.playInputClick()
    }

    @objc func keyDown(_ b: KeyButton) { feedback(); showPreview(b) }
    @objc func keyCancel(_ b: KeyButton) { hidePreview() }
    @objc func keyUp(_ b: KeyButton) {
        hidePreview()
        switch b.kind {
        case .char:
            let isLetter = letterButtons.contains(b)
            typeText(isLetter && shift != .off ? b.value.uppercased() : b.value)
        case .space: spaceTapped()
        case .ret: returnTapped()
        case .shift:
            let now = Date()
            if now.timeIntervalSince(lastShiftTap) < 0.35 { shift = .locked } else { shift = shift == .off ? .on : .off }
            lastShiftTap = now; updateLetterCase()
        case .mode(let m): mode = m; rebuild(); refreshTopBar()
        case .emoji: openPanel(.emoji)
        default: break
        }
    }

    // Backspace: first tap can undo an autocorrect; holding repeats, then deletes whole words.
    func deleteOnce() {
        if let u = undo, (proxy.documentContextBeforeInput ?? "").hasSuffix(u.corrected + u.trailer) {
            for _ in (u.corrected + u.trailer) { proxy.deleteBackward() }
            proxy.insertText(u.original)
            UITextChecker.learnWord(u.original)
            undo = nil
            return
        }
        undo = nil
        proxy.deleteBackward()
    }

    func deleteWord() {
        var chars = Array(proxy.documentContextBeforeInput ?? "")
        var n = 0
        while let c = chars.last, c == " " { chars.removeLast(); n += 1 }
        while let c = chars.last, c != " ", c != "\n" { chars.removeLast(); n += 1 }
        for _ in 0..<max(n, 1) { proxy.deleteBackward() }
    }

    @objc func deleteDown() {
        feedback(); deleteOnce(); afterEdit()
        var ticks = 0
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            ticks += 1
            if ticks <= 8 { return }
            if ticks > 36 { if ticks % 6 == 0 { self.deleteWord() } } else { self.proxy.deleteBackward() }
            if ticks % 4 == 0 { self.afterEdit() }
        }
    }
    @objc func deleteUp() { deleteTimer?.invalidate(); deleteTimer = nil; afterEdit() }

    // Swipe on space bar → move cursor
    @objc func spacePan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began: panCarry = 0; undo = nil
        case .changed:
            panCarry += g.translation(in: view).x; g.setTranslation(.zero, in: view)
            while abs(panCarry) > 10 {
                proxy.adjustTextPosition(byCharacterOffset: panCarry > 0 ? 1 : -1)
                panCarry += panCarry > 0 ? -10 : 10
            }
        default: afterEdit()
        }
    }

    // MARK: Key preview & long-press alternates
    func showPreview(_ b: KeyButton) {
        guard case .char = b.kind else { return }
        hidePreview()
        let f = b.convert(b.bounds, to: view)
        let l = UILabel(frame: CGRect(x: 0, y: 0, width: f.width + 22, height: f.height + 14))
        l.text = b.currentTitle; l.font = .systemFont(ofSize: 32); l.textAlignment = .center
        l.textColor = Theme.text; l.backgroundColor = Theme.key
        l.layer.cornerRadius = 10; l.layer.masksToBounds = true
        l.center = CGPoint(x: min(max(f.midX, l.bounds.width / 2), view.bounds.width - l.bounds.width / 2),
                           y: max(f.minY - l.bounds.height / 2 - 2, l.bounds.height / 2))
        view.addSubview(l); preview = l
    }
    func hidePreview() { preview?.removeFromSuperview(); preview = nil }

    @objc func longPress(_ g: UILongPressGestureRecognizer) {
        guard let b = g.view as? KeyButton, var alts = alternates[b.value.lowercased()] else { return }
        switch g.state {
        case .began:
            hidePreview(); feedback()
            if numberRow { alts = alts.filter { !($0.first?.isNumber ?? false) } }
            let upper = shift != .off && letterButtons.contains(b)
            altValues = alts.map { upper ? $0.uppercased() : $0 }
            guard !altValues.isEmpty else { return }
            let f = b.convert(b.bounds, to: view)
            let w: CGFloat = 36, h: CGFloat = 48
            let strip = UIView(frame: CGRect(x: 0, y: 0, width: w * CGFloat(altValues.count), height: h))
            strip.backgroundColor = Theme.key; strip.layer.cornerRadius = 10
            strip.layer.shadowOpacity = 0.25; strip.layer.shadowRadius = 4; strip.layer.shadowOffset = .zero
            altLabels = altValues.enumerated().map { (i, s) -> UILabel in
                let l = UILabel(frame: CGRect(x: w * CGFloat(i), y: 0, width: w, height: h))
                l.text = s; l.textAlignment = .center; l.font = .systemFont(ofSize: 24); l.textColor = Theme.text
                l.layer.cornerRadius = 8; l.layer.masksToBounds = true
                strip.addSubview(l)
                return l
            }
            strip.frame.origin = CGPoint(x: min(max(f.minX, 2), view.bounds.width - strip.bounds.width - 2), y: max(f.minY - h - 4, 0))
            view.addSubview(strip); altStrip = strip
            altSelected = altValues[0]; highlightAlt(0)
        case .changed:
            guard let strip = altStrip, !altValues.isEmpty else { return }
            let x = g.location(in: view).x - strip.frame.minX
            let i = min(max(Int(x / 36), 0), altValues.count - 1)
            altSelected = altValues[i]; highlightAlt(i)
        case .ended:
            let t = altSelected
            altStrip?.removeFromSuperview(); altStrip = nil; altSelected = nil
            if let t { typeText(t) }
        default:
            altStrip?.removeFromSuperview(); altStrip = nil; altSelected = nil
        }
    }
    func highlightAlt(_ idx: Int) {
        for (i, l) in altLabels.enumerated() { l.backgroundColor = i == idx ? Theme.accent : .clear }
    }
}
