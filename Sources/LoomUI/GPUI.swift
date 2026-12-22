#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit
import LoomCoreAnimation

final class LoomGPUIOverlay: CALayer {
    static let enabled = ProcessInfo.processInfo.environment["LOOM_BACKEND"] == "gpui"
    private static let worker = DispatchQueue(label: "Loom.GPUI.Metal", qos: .userInteractive)
    private static let renderer: ValueTransformer? = {
        guard let path = ProcessInfo.processInfo.environment["LOOM_GPUI_BUNDLE"], path.hasPrefix("/"),
              let type = Bundle(path: path)?.principalClass as? ValueTransformer.Type else { return nil }
        return type.init()
    }()
    private static let bgraOperation = "ringBGRA"
    private static let supportsBGRA = renderer?.transformedValue([bgraOperation]) as? Bool == true
    private static var lastFrame: ([Double], CGImage)?
    private var cancel: (() -> Void)?
    private weak var clock: LoomFrameClock?
    private var stagedImage: CGImage?
    private var started = 0.0
    private var change: (time: Double, track: LoomScalarTrack)?
    private var model: LoomStrokeLayer?
    private var palette = [Double]()
    private var rotation: LoomScalarTrack?
    private var trim: LoomScalarTrack?
    private var requestedTime = 0.0
    private var failure: String?
    private var pending = false
    private var queued = false
    var rendersInSRGB = false {
        didSet {
            guard oldValue != rendersInSRGB, model != nil else { return }
            stagedImage = nil
            render(at: requestedTime)
        }
    }

    override func action(forKey event: String) -> CAAction? { NSNull() }
    deinit { cancel?() }

    private static func rgba(_ color: CGColor) -> Double? {
        guard let channels = color.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components,
              channels.count == 4, channels.allSatisfy({ $0.isFinite }) else { return nil }
        return channels.reduce(0) { $0 * 256 + Double((max(0, min(1, $1)) * 255).rounded()) }
    }

    private func unsupported(_ reason: String) {
        if failure != reason { NSLog("Loom GPUI unsupported: %@", reason) }
        failure = reason
        stagedImage = nil
        contents = nil
        borderColor = NSColor.magenta.cgColor
        borderWidth = 2
        cancel?()
        cancel = nil
    }

    func apply(_ next: LoomStrokeLayer, paint: LoomLinearGradient<[CGColor]>, scale: CGFloat,
               rotation: LoomScalarTrack, trim: LoomScalarTrack?, animated: Bool, view: LoomView?) {
        present()
        frame = next.bounds.cgRect
        contentsScale = scale
        let side = (bounds.width * scale).rounded()
        guard (1...1024).contains(side), bounds.width == bounds.height, next.stroke.rect.size.width > 0,
              next.stroke.rect.width == next.stroke.rect.height, next.stroke.rect.midX == bounds.midX, next.stroke.rect.midY == bounds.midY,
              next.stroke.width >= 0, next.stroke.width <= bounds.width else {
            unsupported("circular stroke outside 1...1024 pixels")
            return
        }
        let colors = paint.colors.compactMap(Self.rgba)
        guard paint.start == .zero, paint.end == .init(x: 0, y: 1), paint.colors.count == 2, colors.count == 2 else {
            unsupported("expected a vertical two-stop gradient, got \(paint.colors.count) stops")
            return
        }
        let now = LoomFrameCommit.transaction.targetTime ?? (view?.frameClock?.manual == true ? view?.frameClock?.frameTarget : nil) ?? CACurrentMediaTime()
        if model == nil || next.replicas != model?.replicas || failure != nil {
            started = now
            change = nil
        } else if let old = model, next.end != old.end {
            let from = end(at: now, default: old.end)
            change = animated ? (now, LoomScalarTrack(.strokeEnd, .tween(from, next.end), duration: 0.3, curve: .easeInOut)) : nil
        }
        failure = nil
        borderWidth = 0
        model = next
        palette = colors
        self.rotation = rotation
        self.trim = trim
        if cancel == nil {
            cancel = view?.loomFrames(maxFps: 0) { [weak self] _ in
                guard let self else { return }
                self.present()
                self.render(at: LoomFrameCommit.transaction.targetTime ?? CACurrentMediaTime())
            }
            clock = view?.frameClock
        }
        render(at: now)
    }

    private func end(at time: Double, default value: Double) -> Double {
        guard let change else { return value }
        return change.track.sample(elapsed: time - change.time) ?? value
    }

    private func present() {
        guard let stagedImage else { return }
        self.stagedImage = nil
        contents = stagedImage
    }

    private func render(at time: Double) {
        requestedTime = time
        if pending {
            queued = true
            return
        }
        guard failure == nil, let model, let angle = rotation?.sample(elapsed: time - started) else { return }
        let side = Int((bounds.width * contentsScale).rounded())
        let scale = Double(side) / bounds.width
        var request = [Double(side), model.stroke.rect.width * scale / 2, model.stroke.width * scale] + palette
        let copies = model.replicas
        let end = end(at: time, default: model.end)
        let frame = LoomAnimationTransaction(targetTime: time)
        for i in 0..<(copies?.count ?? 1) {
            let elapsed = frame.elapsed(since: started, replica: i, delay: copies?.delay ?? 0) ?? 0
            let start = trim?.sample(elapsed: elapsed) ?? 0
            request.append(angle + Double(i) * (copies?.step ?? 0) + start * 2 * .pi)
            request.append(max(0, end - start) * 2 * .pi)
        }
        pending = true
        Self.worker.async { [weak self, request, rendersInSRGB] in
            let image = Self.image(request, side: side, sRGB: rendersInSRGB)
            DispatchQueue.main.async {
                guard let self else { return }
                defer {
                    self.pending = false
                    if self.queued {
                        self.queued = false
                        self.render(at: self.requestedTime)
                    }
                }
                guard self.failure == nil, self.rendersInSRGB == rendersInSRGB,
                      self.model?.stroke == model.stroke, self.model?.replicas == model.replicas,
                      self.palette.elementsEqual(request[3...4]), (self.bounds.width * self.contentsScale).rounded() == request[0] else { return }
                guard let image else { return self.unsupported("Metal render failed, check LOOM_GPUI_BUNDLE") }
                self.stagedImage = image
                let needsFirstImage = self.contents == nil && self.animation(forKey: StoryRingLayer.fadeKey) == nil
                if needsFirstImage || self.clock?.isRunning != true { self.present() }
            }
        }
    }

    private static func image(_ request: [Double], side: Int, sRGB: Bool) -> CGImage? {
        let bgra = sRGB && supportsBGRA
        let format = bgra ? LoomBitmap.bgra : CGImageAlphaInfo.last.rawValue
        if let lastFrame, lastFrame.1.bitmapInfo.rawValue == format, lastFrame.0 == request { return lastFrame.1 }
        let input: Any = bgra ? [bgraOperation, request] : request
        guard let data = renderer?.transformedValue(input) as? Data, data.count == side * side * 4,
              let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                  space: LoomRasterSpace.sRGB, bitmapInfo: CGBitmapInfo(rawValue: format),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        lastFrame = (request, image)
        return image
    }
}
#endif
