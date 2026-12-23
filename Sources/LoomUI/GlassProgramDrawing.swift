import LoomGeometry
import LoomCore
import Metal

extension GlassProgramOutline {
    init?(_ path: CGPath, rect: CGRect, scale: Double) {
        guard #available(macOS 10.14, *) else { return nil }
        var steps: [MetalGlassPathSDF.Step] = []
        path.applyWithBlock { element in
            let e = element.pointee
            func p(_ i: Int) -> [Double] { [Double(e.points[i].x), Double(e.points[i].y)] }
            switch e.type {
            case .moveToPoint: steps.append(.move(p(0)))
            case .addLineToPoint: steps.append(.line(p(0)))
            case .addQuadCurveToPoint: steps.append(.quad(p(0), p(1)))
            case .addCurveToPoint: steps.append(.cubic(p(0), p(1), p(2)))
            case .closeSubpath: steps.append(.close)
            @unknown default: break
            }
        }
        let box = path.boundingBoxOfPath
        self.init(steps: steps, box: Self.list(box), rect: Self.list(rect)) { width, height in
            Self.coverage(path, rect: rect, scale: scale, width: width, height: height)
        }
    }

    static func list(_ r: CGRect) -> [Double] { [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)] }

    private static func coverage(_ path: CGPath, rect: CGRect, scale: Double, width: Int, height: Int) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        context.setShouldAntialias(true)
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.translateBy(x: -rect.minX, y: -rect.minY)
        context.addPath(path)
        context.setFillColor(gray: 1, alpha: 1)
        context.fillPath()
        return context.loomCoverage
    }
}

extension CGContext {
    var loomCoverage: [UInt8]? {
        guard bytesPerRow == width, let data = makeImage()?.dataProvider?.data as Data?, data.count >= width * height else { return nil }
        return Array(data.prefix(width * height))
    }
}

@available(macOS 10.14, *)
extension LoomMetalGlassPipelines {
    func drawsGPUI(_ plan: LoomMetalGlassGroup.Plan, over out: MTLTexture, commandBuffer: MTLCommandBuffer, build: (GlassProgramBuilder) -> Bool) -> Bool {
        guard let gpui = LoomGlassBackends.shared.gpui else { return false }
        let builder = GlassProgramBuilder(frame: GlassProgramFrame(originPixels: plan.originPixels, size: [out.width, out.height]))
        guard build(builder) else { return gpui.missed("the glass has no program") }
        if builder.steps.isEmpty { return true }
        guard let bytes = builder.finish()?.encoded() else { return gpui.missed("the program is not valid") }
        return gpui.encode(Data(bytes), over: out, commandBuffer: commandBuffer) || gpui.missed("the renderer refused the program")
    }

    func program(_ builder: GlassProgramBuilder, plan: LoomMetalGlassGroup.Plan, press: [GlassProgramPress], lensed: (MTLTexture, CGRect)?) -> Bool {
        let scale = plan.scene.scale
        var shape = GlassProgramShape.analytic
        if let path = plan.sdfPath {
            guard let outline = GlassProgramOutline(path, rect: plan.sdfRect, scale: scale) else { return false }
            shape = .path(outline, dark: plan.sdfDark)
        } else if !plan.sdfGroup.isEmpty {
            var members: [GlassProgramMember] = []
            for member in plan.sdfGroup {
                if let element = member.rounded {
                    members.append(.rounded(element, rect: GlassProgramOutline.list(member.rect)))
                } else if let outline = GlassProgramOutline(member.path, rect: member.rect, scale: scale) {
                    members.append(.path(outline))
                }
            }
            guard members.count == plan.sdfGroup.count else { return false }
            shape = .group(members, rect: GlassProgramOutline.list(plan.sdfRect), smoothness: plan.sdfSmoothness, clamp: plan.sdfClamp)
        }
        var content: GlassProgramContent?
        if let (texture, rect) = lensed {
            guard let pixels = pixels(texture) else { return false }
            content = GlassProgramContent(rgba: pixels, width: texture.width, height: texture.height, rect: GlassProgramOutline.list(rect))
        }
        return builder.glass(GlassProgramGlass(plan: plan.core, shape: shape, content: content, press: press))
    }

    private func pixels(_ texture: MTLTexture) -> [UInt8]? {
        guard let copy = device.makeTexture(descriptor: Self.surfaceDescriptor(texture.width, texture.height)), let cb = queue.makeCommandBuffer(),
              self.copy(cb, from: texture, to: copy) else { return nil }
        finish(cb)
        guard cb.error == nil, let data = LoomShaders.readBack(copy)?.dataProvider?.data as Data?, data.count >= texture.width * texture.height * 4 else { return nil }
        var bytes = Array(data.prefix(texture.width * texture.height * 4))
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        return bytes
    }
}
