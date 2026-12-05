import Foundation
#if canImport(Darwin)
import Darwin
#endif

package enum LoomAllocatorRelief {
    private static var generation = 0

    package static func soon(after delay: Double = 2) {
        generation += 1
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard current == generation else { return }
            DispatchQueue.global(qos: .utility).async {
                #if canImport(Darwin)
                _ = malloc_zone_pressure_relief(nil, 0)
                #endif
            }
        }
    }
}
