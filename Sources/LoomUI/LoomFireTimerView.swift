import LoomPlatform

public final class LoomFireTimerView: LoomPlatformView {
    public var reachedTimeout: (() -> Void)? {
        didSet { listen() }
    }
    public var reachedHalf: (() -> Void)? {
        didSet { listen() }
    }
    public var updateValue: ((CGFloat) -> Void)? {
        didSet { refreshValues() }
    }
    public var isPaused = false {
        didSet {
            guard isPaused != oldValue, let key = timer.key else { return }
            timer.set(key, paused: isPaused, restart: false)
            refreshValues()
        }
    }

    let timer = FireTimerLayer()
    private var valueTimer: Timer?

    public override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        timer.frame = bounds
        layer?.addSublayer(timer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    #if os(Windows)
    var scale: CGFloat { max(1, window?.backingScaleFactor ?? 1) }

    public override func layout() {
        super.layout()
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        timer.frame = bounds
        LoomCATransaction.commit()
        timer.resize(bounds.size, scale: scale)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer.contentsScale = scale
        timer.resize(bounds.size, scale: scale)
        refreshVisibility()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        timer.contentsScale = scale
        timer.resize(bounds.size, scale: scale)
    }

    public override func viewDidHide() {
        super.viewDidHide()
        refreshVisibility()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshVisibility()
    }
    #endif

    deinit {
        valueTimer?.invalidate()
        timer.reset()
    }

    public func update(color: LoomColor, timeout: Double, deadlineTimestamp: Double?, lineWidth: CGFloat = 2.0) {
        let key = FireTimerLayer.Key(deadline: deadlineTimestamp ?? .infinity, timeout: timeout, colors: [color.cgColor], lineWidth: lineWidth, disc: 0, size: bounds.size, scale: scale)
        timer.set(key, paused: isPaused, restart: true)
        refreshValues()
    }

    public func updateColor(_ color: LoomColor) {
        guard var key = timer.key else { return }
        key.colors = [color.cgColor]
        timer.set(key, paused: isPaused, restart: false)
    }

    public func stop() {
        timer.reset()
        refreshValues()
    }

    var isCounting: Bool { valueTimer != nil }

    func refreshVisibility() {
        timer.visible = window != nil && !isHiddenOrHasHiddenAncestor
        refreshValues()
    }

    private func listen() {
        let listens = reachedTimeout != nil || reachedHalf != nil
        guard listens != (timer.onEvent != nil) else { return }
        timer.onEvent = listens ? { [weak self] event in self?.handle(event) } : nil
        timer.arm()
    }

    private func handle(_ event: FireTimerLayer.Event) {
        switch event {
        case .half:
            reachedHalf?()
        case .timeout:
            refreshValues()
            reachedTimeout?()
        }
    }

    private func refreshValues() {
        valueTimer?.invalidate()
        valueTimer = nil
        guard let updateValue, timer.key != nil, timer.visible else { return }
        updateValue(timer.currentShare)
        guard timer.running else { return }
        let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self, let update = self.updateValue else { return }
            update(self.timer.currentShare)
            if !self.timer.running {
                t.invalidate()
                self.valueTimer = nil
            }
        }
        ticker.tolerance = 0.02
        RunLoop.main.add(ticker, forMode: .common)
        valueTimer = ticker
    }
}
