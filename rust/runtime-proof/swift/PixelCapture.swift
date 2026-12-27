#if LOOM_PIXEL_PROOF
import CLoomHost
import Foundation
import ImageIO
import LoomCore
@_spi(PixelProof) import LoomRenderer
import LoomTools
import LoomUI
enum PixelCapture {
    static let surfaces = NSMapTable<LoomRuntime, Screen>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory)
    static weak var painting: Screen?
    static var scale = 0, time = 0.0
    static let whiteHost = ProcessInfo.processInfo.environment["LOOM_PROOF_WHITE_HOST"] != nil
    static var paintedScale: Float?, unbound = [String]()
    static func word(_ value: Int) -> [UInt8] { [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) } }
    static func install(_ value: String?) throws {
        guard let value, let factor = Int(value), [1, 2].contains(factor) else { throw LoomToolError("expected pixel scale 1 or 2") }
        scale = factor
        DesktopStage.install()
        LoomView.makeSurface = { [make = LoomView.makeSurface] request in
            let surface = make?(request)
            if let screen = surface as? Screen {
                screen.clock.useRecordedTime()
                screen.images.proofCatalogDark = screen.painter.palette.isDark
                surfaces.setObject(screen, forKey: screen.runtime)
                if ProcessInfo.processInfo.environment["LOOM_PROOF_SLOT_AUDIT"] == "1" {
                    screen.images.unboundMedia = { if painting != nil { unbound.append($0) } }
                }
                screen.images.supplementalMedia = { name, size in
                    let frame = loom_host_fixture_animation(name, max(size.width, size.height) * Double(factor), PixelCapture.time)
                    return frame.id == 0 ? nil : HostPicture(id: frame.id)
                }
            }
            return surface
        }
    }
    static func write(_ step: Int, runtime: LoomRuntime, size: CGSize, time: Double) throws {
        guard let surface = surfaces.object(forKey: runtime), surface.runtime.root != nil else { throw LoomToolError("missing desktop surface") }
        painting = surface
        defer { painting = nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        (self.time, paintedScale) = (time, nil)
        guard loom_host_capture(file.path, Float(size.width), Float(size.height), Float(scale), { w,h,s,_ in
            guard s == Float(PixelCapture.scale), let screen = PixelCapture.painting else { return }
            if PixelCapture.whiteHost { loom_quad(0, 0, w, h, 0, 0, 0, 0, 0xffffffff, 0, 0) }
            PixelCapture.unbound.removeAll(keepingCapacity: true)
            screen.frame(CGSize(width: Double(w), height: Double(h)), scale: Double(s), time: PixelCapture.time)
            PixelCapture.paintedScale = s
        }, { _,_,_,_,_,_ in }, { _,_,_,_,_ in }, { _,_,_ in }, { _ in false }),
              paintedScale == Float(scale),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.alphaInfo == .last,
              image.bitmapInfo.intersection(.byteOrderMask) != .byteOrder32Little,
              let bytes = image.dataProvider?.data as Data?, bytes.count >= image.height * image.bytesPerRow
        else { throw LoomToolError("missing RGBA8 capture") }
        let (width, height) = (size.width * CGFloat(scale), size.height * CGFloat(scale))
        guard (floor(width)...ceil(width)).contains(CGFloat(image.width)), (floor(height)...ceil(height)).contains(CGFloat(image.height)) else { throw LoomToolError("snapshot dimensions differ from the requested viewport") }
        let output = FileHandle.standardOutput
        for name in unbound { output.write(Data("SLT1".utf8) + Data(word(name.utf8.count)) + Data(name.utf8)) }
        output.write(Data((whiteHost ? "LPXW" : "LPX1").utf8) + Data([step, scale, image.width, image.height].flatMap(word)))
        if image.bytesPerRow == image.width * 4 { return output.write(bytes.prefix(image.height * image.bytesPerRow)) }
        for row in 0..<image.height {
            let start = row * image.bytesPerRow
            output.write(bytes[start..<start + image.width * 4])
        }
    }
}
#endif
