#if os(iOS)
import LoomPlatform

extension LoomMultilineField {
    static func lineHeight(_ font: LoomFont) -> CGFloat {
        usedHeight(" ", font: font, width: .greatestFiniteMagnitude)
    }
}

final class LoomMultilineEditor: UITextView {
    var onSubmit: (() -> Void)?
    private let storage: NSTextStorage
    private let placeholderLabel = UILabel()
    private var returnModifiers: LoomInputEvent.ModifierFlags = []

    init() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = LoomMultilineField.textPadding
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        self.storage = storage
        super.init(frame: .zero, textContainer: container)
        textContainerInset = UIEdgeInsets(top: 1, left: 0, bottom: 1, right: 0)
        backgroundColor = .clear
        placeholderLabel.numberOfLines = 1
        addSubview(placeholderLabel)
        NotificationCenter.default.addObserver(self, selector: #selector(textDidChange), name: UITextView.textDidChangeNotification, object: self)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var attributedPlaceholder: NSAttributedString? {
        get { placeholderLabel.attributedText }
        set {
            placeholderLabel.attributedText = newValue
            setNeedsLayout()
        }
    }

    override var text: String! {
        didSet { updatePlaceholder() }
    }

    override var attributedText: NSAttributedString! {
        didSet { updatePlaceholder() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x = textContainerInset.left + textContainer.lineFragmentPadding
        let height = placeholderLabel.intrinsicContentSize.height
        placeholderLabel.frame = CGRect(x: x, y: textContainerInset.top, width: max(0, bounds.width - 2 * x), height: height)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let key = presses.compactMap(\.key).first(where: { $0.keyCode == .keyboardReturnOrEnter }) {
            returnModifiers = LoomInputEvent.ModifierFlags(key.modifierFlags)
        }
        super.pressesBegan(presses, with: event)
    }

    override func insertText(_ text: String) {
        let modifiers = returnModifiers
        returnModifiers = []
        guard text == "\n", !LoomMultilineField.insertsNewline(modifiers: modifiers) else {
            super.insertText(text)
            return
        }
        onSubmit?()
    }

    @objc private func textDidChange() {
        updatePlaceholder()
    }

    private func updatePlaceholder() {
        placeholderLabel.isHidden = !storage.string.isEmpty
    }
}
#endif
