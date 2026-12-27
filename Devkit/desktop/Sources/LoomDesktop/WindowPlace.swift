import CLoomHost
import Foundation
import LoomCore
import LoomRenderer

struct WindowPlace: Codable, Equatable {
    enum State: String, Codable, CaseIterable { case normal, maximized, fullScreen }

    var frame: CGRect
    var state = State.normal

    init(frame: CGRect, state: State = .normal) { (self.frame, self.state) = (frame, state) }

    init(_ place: LoomWindowPlace) {
        frame = CGRect(x: Double(place.x), y: Double(place.y), width: Double(place.width), height: Double(place.height))
        state = State.allCases.indices.contains(Int(place.state)) ? State.allCases[Int(place.state)] : .normal
    }

    var hosted: LoomWindowPlace {
        LoomWindowPlace(state: UInt32(State.allCases.firstIndex(of: state) ?? 0), x: Float(frame.minX), y: Float(frame.minY),
                  width: Float(frame.width), height: Float(frame.height))
    }

    init?(contentsOf file: URL) {
        guard let data = try? Data(contentsOf: file), let place = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = place
    }

    func write(to file: URL) throws { try JSONEncoder().encode(self).write(to: file, options: .atomic) }
}

extension LoomWindowLimits {
    var hosted: LoomHostLimits {
        LoomHostLimits(least_width: Float(minimum.width), least_height: Float(minimum.height), most_width: Float(maximum.width), most_height: Float(maximum.height),
                       ratio_width: Float(aspectRatio.width), ratio_height: Float(aspectRatio.height))
    }
}

extension HostWindow {
    func start(at place: WindowPlace?, minimumSize: CGSize?) {
        if let place { Desktop.placeWindow(id, place.hosted) }
        guard let minimumSize else { return }
        var limits = presented?.limits ?? LoomWindowLimits()
        limits.minimum = minimumSize
        Desktop.limit(id, limits)
    }

    func coverTitleBar(buttons: CGPoint) {
        loom_host_cover_title_bar(id, Float(buttons.x), Float(buttons.y))
        movesByBackground = true
    }

    func setFullScreen(_ wanted: Bool? = nil) {
        perform {
            guard loom_host_select_window(id) == id else { return Log.warn("window \(id) is not open yet") }
            Desktop.turnFullScreen(wanted)
        }
    }

    func stands(at corner: CGPoint) {
        stage?.window.origin = corner
    }

    func keepPlace(_ write: @escaping (WindowPlace) throws -> Void) -> () -> Void {
        let queue = DispatchQueue(label: "loom.window.place")
        var pending: DispatchWorkItem?
        var warned = false
        func save(_ place: WindowPlace) {
            do { try write(place) } catch {
                guard !warned else { return }
                warned = true
                Log.warn("cannot keep the place of the window: \(error)")
            }
        }

        place = nil
        placeChanged = { place in
            pending?.cancel()
            let work = DispatchWorkItem { save(place) }
            pending = work
            queue.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
        let finish = { [self] in
            guard placeChanged != nil else { return }
            placeChanged = nil
            pending?.cancel()
            if let place { queue.sync { save(place) } }
        }
        let observer = NotificationCenter.default.addObserver(forName: Desktop.willTerminate, object: nil, queue: nil) { _ in finish() }
        return {
            NotificationCenter.default.removeObserver(observer)
            finish()
        }
    }

    func moved(to place: WindowPlace) {
        guard place != self.place else { return }
        let old = self.place ?? place
        self.place = place
        if old.frame.size == place.frame.size { movedBySystem() }
        stage?.moved(fullScreen: place.state == .fullScreen)
        placeChanged?(place)
    }
}

extension Desktop {
    static var turnFullScreen: (Bool?) -> Void = { loom_host_full_screen($0.map { $0 ? 1 : 0 } ?? 2) }
    static var placeWindow: (UInt32, LoomWindowPlace) -> Void = loom_host_place_window
    static var reframeWindow: (UInt32, LoomWindowPlace) -> Void = loom_host_reframe_window

    static func fullScreen(_ args: [Value], from document: Screen) -> Bool {
        guard document.runtime.trust >= .app else { return false }
        guard let wanted = args.first else {
            window.setFullScreen()
            return true
        }
        guard case let .bool(wanted) = wanted else { return false }
        window.setFullScreen(wanted)
        return true
    }
}
