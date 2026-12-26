import Foundation

package struct ModalMotion {
    package static let sampleRate: Double = 120
    package static let maximumDuration: Double = 1.5
    package static let geometryTolerance: CGFloat = 0.2

    package struct Spring {
        package let omega: Double
        package let damping: Double

        package init(omega: Double, damping: Double) {
            self.omega = omega
            self.damping = damping
        }

        package func remaining(at time: Double) -> CGFloat {
            CGFloat(LoomResidualCurve.remaining(omega: omega, damping: damping, at: time))
        }

        package func remainingVelocity(at time: Double) -> CGFloat {
            if self.damping < 1 {
                let dampedOmega = self.omega * sqrt(1 - self.damping * self.damping)
                return CGFloat(-exp(-self.damping * self.omega * time) * self.omega * self.omega / dampedOmega * sin(dampedOmega * time))
            }
            return CGFloat(-self.omega * self.omega * time * exp(-self.omega * time))
        }

        package func impulse(at time: Double) -> CGFloat {
            if self.damping < 1 {
                let dampedOmega = self.omega * sqrt(1 - self.damping * self.damping)
                return CGFloat(exp(-self.damping * self.omega * time) * sin(dampedOmega * time) / dampedOmega)
            }
            return CGFloat(time * exp(-self.omega * time))
        }

        package func impulseVelocity(at time: Double) -> CGFloat {
            if self.damping < 1 {
                let dampedOmega = self.omega * sqrt(1 - self.damping * self.damping)
                return CGFloat(exp(-self.damping * self.omega * time) * (cos(dampedOmega * time) - self.damping * self.omega / dampedOmega * sin(dampedOmega * time)))
            }
            return CGFloat((1 - self.omega * time) * exp(-self.omega * time))
        }
    }

    package struct Channel {
        package let from: CGFloat
        package let to: CGFloat
        package let spring: Spring
        package let tolerance: CGFloat
        package let initialVelocity: CGFloat

        package init(from: CGFloat, to: CGFloat, spring: Spring, tolerance: CGFloat, initialVelocity: CGFloat = 0) {
            self.from = from
            self.to = to
            self.spring = spring
            self.tolerance = tolerance
            self.initialVelocity = initialVelocity
        }

        package func value(at time: Double) -> CGFloat {
            return self.to + (self.from - self.to) * self.spring.remaining(at: time) + self.initialVelocity * self.spring.impulse(at: time)
        }

        package func velocity(at time: Double) -> CGFloat {
            return (self.from - self.to) * self.spring.remainingVelocity(at: time) + self.initialVelocity * self.spring.impulseVelocity(at: time)
        }

        package var settlingTime: Double {
            let step = 1 / ModalMotion.sampleRate
            var time = ModalMotion.maximumDuration
            while time > 0, abs(self.value(at: time) - self.to) <= self.tolerance {
                time -= step
            }
            return min(ModalMotion.maximumDuration, max(0, time + step))
        }
    }

    package typealias Springs = (position: Spring, width: Spring, height: Spring)

    package let channels: [Channel]
    package let modal: CGRect
    package let duration: Double
    private let startSize: CGSize
    private let startFraction: CGFloat

    private init(channels: [Channel], modal: CGRect, startSize: CGSize, startFraction: CGFloat) {
        self.channels = channels
        self.modal = modal
        self.startSize = startSize
        self.startFraction = startFraction
        self.duration = channels.map { $0.settlingTime }.max() ?? 0
    }

    package init(control: CGRect, modal: CGRect, opening: Bool, startingFrame: CGRect? = nil, springs: Springs) {
        let start = opening ? control : (startingFrame ?? modal)
        let end = opening ? modal : control
        let channels = [
            Channel(from: start.midX, to: end.midX, spring: springs.position, tolerance: Self.geometryTolerance),
            Channel(from: start.midY, to: end.midY, spring: springs.position, tolerance: Self.geometryTolerance),
            Channel(from: start.width, to: end.width, spring: springs.width, tolerance: Self.geometryTolerance),
            Channel(from: start.height, to: end.height, spring: springs.height, tolerance: Self.geometryTolerance)
        ]
        self.init(channels: channels, modal: modal, startSize: control.size, startFraction: 0)
    }

    package func canRetarget(to modal: CGRect) -> Bool {
        modal != self.modal && modal.width >= 1 && modal.height >= 1
    }

    package func retargeted(to modal: CGRect, at elapsed: Double, springs: Springs) -> ModalMotion {
        let settled = elapsed >= duration
        let values = channels.map { settled ? $0.to : $0.value(at: elapsed) }
        let velocities = channels.map { settled ? 0 : $0.velocity(at: elapsed) }
        let width = max(1, values[2])
        let height = max(1, values[3])
        let targets = [modal.midX, modal.midY, modal.width, modal.height]
        let nextSprings = [springs.position, springs.position, springs.width, springs.height]
        let next = targets.indices.map {
            Channel(from: values[$0], to: targets[$0], spring: nextSprings[$0], tolerance: Self.geometryTolerance, initialVelocity: velocities[$0])
        }
        return ModalMotion(channels: next, modal: modal, startSize: CGSize(width: width, height: height), startFraction: sizeFraction(width: width, height: height))
    }

    package func playback(durationScale: Double) -> (duration: Double, count: Int) {
        let play = max(0.0001, duration * durationScale)
        return (play, max(2, Int(ceil(play * Self.sampleRate)) + 1))
    }

    package static func elapsed(now: Double, beginTime: Double, durationScale: Double) -> Double {
        max(0, (now - beginTime) / max(0.0001, durationScale))
    }

    package func sample(at fraction: Double) -> (rect: CGRect, sizeFraction: CGFloat) {
        let values = fraction == 1 ? channels.map { $0.to } : channels.map { $0.value(at: fraction * duration) }
        let width = max(1, values[2])
        let height = max(1, values[3])
        let rect = CGRect(x: values[0] - width / 2, y: values[1] - height / 2, width: width, height: height)
        return (rect, sizeFraction(width: width, height: height))
    }

    package func sizeFraction(width: CGFloat, height: CGFloat) -> CGFloat {
        let growth = [(width - self.startSize.width, self.modal.width - self.startSize.width), (height - self.startSize.height, self.modal.height - self.startSize.height)].filter { abs($0.1) >= 1 }
        let progress = growth.isEmpty ? 1 : max(0, min(1, growth.reduce(0) { $0 + $1.0 / $1.1 } / CGFloat(growth.count)))
        return self.startFraction + (1 - self.startFraction) * progress
    }

    package static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        guard edge1 > edge0 else {
            return x < edge0 ? 0 : 1
        }
        let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}
