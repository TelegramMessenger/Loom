#if os(iOS)
import LoomPlatform

public final class LoomTimePickerView: UIView {
    var style: Style { didSet { applyStyle() } }
    let names: Names
    var label = "" { didSet { applyLabel() } }
    var onChange: ((LoomTimeValue) -> Void)?
    let datePicker = UIDatePicker()

    var time = LoomTimeValue(hours: 0, minutes: 0) {
        didSet {
            guard time != oldValue else { return }
            showTime()
        }
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar
    }()

    init(style: Style, names: Names) {
        self.style = style
        self.names = names
        super.init(frame: .zero)
        datePicker.datePickerMode = .time
        datePicker.preferredDatePickerStyle = .compact
        datePicker.timeZone = LoomTimePickerView.calendar.timeZone
        datePicker.addTarget(self, action: #selector(dateChanged), for: .valueChanged)
        addSubview(datePicker)
        showTime()
        applyStyle()
        applyLabel()
    }

    required init?(coder: NSCoder) {
        nil
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let size = datePicker.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let width = min(size.width, bounds.width)
        datePicker.frame = CGRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: width, height: size.height)
    }

    private func showTime() {
        let seconds = time.hours * 3600 + time.minutes * 60 + (time.seconds ?? 0)
        datePicker.setDate(Date(timeIntervalSinceReferenceDate: TimeInterval(seconds)), animated: false)
        setNeedsLayout()
    }

    private func applyStyle() {
        tintColor = LoomColor(cgColor: style.accent)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        LoomColor(cgColor: style.text).getRed(&red, green: &green, blue: &blue, alpha: nil)
        overrideUserInterfaceStyle = red * 0.299 + green * 0.587 + blue * 0.114 > 0.5 ? .dark : .light
    }

    private func applyLabel() {
        datePicker.accessibilityLabel = label.isEmpty ? names.time : label
    }

    @objc private func dateChanged() {
        let parts = LoomTimePickerView.calendar.dateComponents([.hour, .minute], from: datePicker.date)
        let value = LoomTimeValue(hours: parts.hour ?? 0, minutes: parts.minute ?? 0, seconds: time.seconds)
        time = value
        onChange?(value)
    }
}

extension LoomTimePickerControl {
    var responder: LoomResponder? { nil }
}
#endif
