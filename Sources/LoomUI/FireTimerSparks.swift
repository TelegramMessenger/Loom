import Foundation
import LoomCoreAnimation
import LoomGeometry
import LoomCore

final class FireTimerSparks {
    private var simulation = LoomFireTimerSparksSimulation()
    private var atStartupClamp = false

    func draw(time: CFTimeInterval, head: CGPoint, angle: CGFloat, lineWidth: CGFloat, color: CGColor, size: CGSize, scale: CGFloat, space: CGColorSpace, atStartupClamp: Bool, isBlank: Bool) -> CGContext? {
        guard LoomFireTimerSparksPlan.shouldDraw(atStartupClamp: atStartupClamp, wasAtStartupClamp: self.atStartupClamp, isBlank: isBlank) else { return nil }
        self.atStartupClamp = atStartupClamp
        simulation.advance(time: time, head: LoomPoint(x: head.x, y: head.y), angle: angle, random: arc4random_uniform, speedRandom: arc4random)
        guard let (width, height) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale),
              let context = LoomRasterSpace.context(width: width, height: height, space: space) else { return nil }

        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: 0, y: -size.height)
        context.setFillColor(color)
        let diameter = FireTimerEmitter.diameter(lineWidth: lineWidth)
        let radius = diameter / 2
        for spark in simulation.particles {
            context.setAlpha(spark.opacity(at: time))
            context.fillEllipse(in: CGRect(x: spark.position.x - radius, y: spark.position.y - radius, width: diameter, height: diameter))
        }
        return context
    }
}
