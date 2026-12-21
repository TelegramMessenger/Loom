# Layer animation timeline

`LoomAnimationTimeline` lives in [LoomCoreAnimation](core-animation.md). A host owns
its layer tree, creates a handle for each layer and applies a batch of changes whenever
the timeline emits a frame. The timeline owns interpolation for position X,
position Y and opacity. Coordinates use the host's units and anchor point.
All timestamps are seconds on one nonnegative monotonic clock.

```swift
import LoomCoreAnimation

let timeline = LoomAnimationTimeline { updates in
    for update in updates {
        print(ObjectIdentifier(update.layer), update.property, update.value)
    }
}
let page = timeline.makeLayer(.init(opacity: 0.25))
let slide = LoomAnimationTiming(kind: .timing("linear"), duration: 0.3, delay: 0)
timeline.commit(at: 0) {
    $0.set(page, .positionX, to: 120, timing: slide)
    $0.set(page, .opacity, to: 1, timing: slide)
}
timeline.advance(to: 0.15)
let settle = LoomAnimationTiming(kind: .timing("easeOut"), duration: 0.2, delay: 0)
timeline.commit(at: 0.15) {
    $0.set(page, .positionX, to: 20, timing: settle)
}
timeline.advance(to: 0.35)
```

At the second commit, the model position becomes 20 while the presentation
starts from 60. The original fade continues. Each host supplies the initial
state to its renderer. Frame batches contain only changed presentation values.

## Host contract

- Serialize all calls on the render loop. Apply a batch synchronously without
  starting additional animations on the same properties. Call `advance(to:)`
  while `hasAnimations` is true. Earlier timestamps clamp to the last time.
- A handle's identity is its generation. Keep it while the layer is mounted,
  call `remove` when retiring it and create another handle on reuse. Removal
  cancels active tracks. A retired handle cannot write to its replacement.
- The last write to a property wins within a transaction. An interruption
  samples the previous track at commit time, even after skipped frames.
  Omit timing for an immediate update, including reduced motion.
- Completion receives `true` on success and `false` on cancellation, invalid
  input or supersession. Callbacks run after presentation updates and can
  commit another transaction. Commits made by a synchronous layer observer
  during rendering run after the current batch returns. Release captures that would keep an active
  timeline alive indefinitely.
- Use named timing, cubic Bézier or the same spring curves available through
  `LoomCore.LoomCurve`. Optional keyframes give intermediate scalar values at
  strictly increasing fractions between zero and one. The timing function
  maps elapsed time before segment interpolation. Opacity stays in 0...1.
  A spring may overshoot a position. Native spring settling time can differ.
- On macOS, `LoomUI.LoomLayerAnimator` binds dedicated `CALayer` instances to
  the shared screen frame source. Keep the animator and its handles alive.
  For a custom clock, use `LoomCoreAnimationCA.LoomQuartzRenderer` with
  `LoomAnimationTimeline(render: renderer.render)`. The adapter disables implicit
  actions. Existing navigation uses the shared basic transition plan and
  submits native animations once. Avoid mixing the two paths on one property.

## Reproduce the offscreen comparison

Use a Mac with Metal and macOS 10.15 or later, Swift 5.9 or later and Python 3.
Run from the repository root, without concurrent builds.

```sh
swift build --build-system native -c release --product loombench
bin="$(swift build --build-system native -c release --show-bin-path)/loombench"
python3 scripts/animation-bench.py "$bin" --pairs 20 > animation-results.json
```

Each 512 × 512 sRGB scene has 1 or 64 squares, each 12 × 12 pixels.
Over one second each moves 120 pixels horizontally and fades from 0.25 to 1.
Native `CABasicAnimation` uses a linear cubic with evenly spaced control
points. The portable timeline samples linear progress at the same times.
Both paths drive a paused layer tree through `CARenderer` on the same Metal
device. The runner checks the GPU identifier across all processes and omits it
from the saved report. The verification run reads every BGRA pixel including both endpoints
at 60 and 120 samples per second. It checks visible area, horizontal extent
and opacity, and fails above a one-level channel difference. The JSON records
the actual maximum and differing pixel count.

Each timed process warms up for a full cycle. Setup, the first completed
frame and frames 1 through the final sample are separate measurements.
Per-frame wall time includes updating the tree, clearing the texture, flushing
transactions, rendering and waiting for a barrier on the renderer's Metal
queue. Readback stays outside the timed runs. Samples are unpaced. This
measures serialized offscreen cost, with no display refresh or dropped-frame
measurement. CPU covers user and system time in the benchmark process.
Peak RSS spans the process lifetime including warmup.

The runner alternates Apple-first and Loom-first order in fresh processes.
It reports per-mode medians across trials and the median of each pair's
percentage change, computed as `100 * (loom / apple - 1)`. Positive changes
mean higher cost. The raw trials include the frame median, nearest-rank p95,
mean wall time, CPU per frame, peak RSS, setup and first-frame times.
