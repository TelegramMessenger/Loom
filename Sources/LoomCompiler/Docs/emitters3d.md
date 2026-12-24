# Glossy objects, particles and sprites in 3D

`Scene3D(linear: true)` with `.material(.gloss(…))` draws product-like objects (emblems, coins, badges) in linear light, `Emitter3D` throws picture particles in any scene, and `Sprites3D` draws shader sprites in the scene's own pass. Read [scene3d](scene3d.md) first.

### Linear light and glossy surfaces

- `Scene3D(linear: true)` lights and blends the scene in linear light, into an sRGB target with 4× antialiasing, for product-like objects: emblems, coins, badges. Colours are sRGB in the document and decoded before lighting. A linear scene draws meshes, voxels, models in their bind pose and emitters; it has no shadows, fog, panels, terrain, glyphs or ASCII.
  Its `Light(.directional)` and `Light(.point)` use a physically based model with no hidden fill: a point light gives `intensity / d²` and fades out at `range`. `intensity` goes up to 10 000.
- `Scene3D(ticks: busy)` runs `on tick` only while `busy` is true, so a scene whose motion is all in emitters and slides costs no script. The first tick afterwards counts from the moment it was turned on.
  `tickFps: busy ? 0 : 10` runs `on tick` at most 10 times a second while the scene keeps drawing its tweens and shaders at its own rate.
- `.material(.gloss(color, texture:, emissive:, emission: 1, metalness: 0, roughness: 0.5, clearcoat: 0, coatRoughness: 0, fill: 0))` is a glossy surface with an optional clear coat, in linear scenes. `fill` adds that share of the surface's own colour from every side, so an object keeps its colour away from the lights.
  `texture:` colours the surface and `emissive:` glows over it, times `emission`. Each is a picture name, or `["asset": name, "wrap": "clamp" | "repeat" | "mirror", "filter": "linear" | "trilinear", "offset": [u, v], "scale": 1]`. The model's UVs are multiplied by `scale`, then moved by `offset`, so changing `offset` slides a shine or a gradient over the object.
  `"slide": ["by": [u, v], "wait": 0, "span": 1, "every": 0, "power": 1, "back": false, "from": 0]` does it without a script: after `wait` seconds the picture moves by `by` in `span` seconds, and starts again after `every` seconds. `power` above 1 slows the end, `back: true` returns the same way, `from` starts that many seconds into the cycle.
  Pictures come from the theme, in app documents only.

```loom
Scene3D(camera: .perspective(fov: 40, position: [0, 0, 6]), linear: true) {
    Light(.ambient, intensity: 0.5)
    Light(.directional, intensity: 0.8, direction: [0.5, -0.6, -1])
    Mesh(.sphere).size(2).material(.gloss("#8a6cff", emissive: ["asset": "shine.png", "offset": [1, 0], "slide": ["by": [-2, 0], "wait": 1, "every": 3, "power": 1.7]], emission: 0.2, roughness: 0.3, clearcoat: 0.7, fill: 0.5))
}.frame(width: 200, height: 200)
```

### Sprites3D

- `Sprites3D("spark", args…, instances: 64, place: "sparkPlace", depth: .back)` draws the [placed instances](shaders.md#placed-instances) of a `LOOM_INSTANCE` shader in the scene's own pass and drawable: `.back` before the meshes, which cover it, and `.front` (the default) over everything. An object with 2D stars, glints or a halo around it costs one drawable instead of a layer per effect.
- `u.size` is the scene's size in points, `u.time` the scene clock and `u.args` the arguments, with the limits of `MetalView` (8 arguments, 512 instances below app trust). `.animation` tweens the arguments like a node's transform.
- The CPU renderers draw it too. Sprites take no depth, light, fog or shadows. Colour names don't resolve in the arguments, so pass numbers, e.g. from `theme.components(...)`.

### Emitter3D

- `Emitter3D(image: "spark.png", rate: 10, life: 1, velocity: 1, direction: [0, 1, 0], spread: 0, area: [0, 0, 0], size: 0.1)` throws picture particles from its position: sparkles, confetti, streaks. It works in every scene that isn't ASCII, is depth-tested against the objects before it and casts no shadow.
  For glyph weather use `Particles3D`.   Pictures come from the theme, in app documents only. `life`, `velocity`, `size`, `intensity` and `angle` (degrees) take a number or `[min, max]`, picked for each particle.
  - Birth: `rate` a second, inside the box `area` (`from: "surface"` or `"volume"`), along `direction` with a cone of `spread` degrees. The length of `direction` multiplies `velocity`; `"random"` throws every way, and `across: [a, b]` replaces the two side vectors of the cone to skew it.
  - Motion: `gravity: [x, y, z]` and up to 4 `fields`: `["kind": "vortex", "strength": s, "axis": [x, y, z], "at": [x, y, z]]` turns particles around an axis, stronger further out, and `"radial"` pushes them away from `at`. `"size": [w, h, d]` limits a field to a box. A particle lives in the scene once born: moving the emitter doesn't move it.
  - Look: `color`, `variation: [hue, saturation, brightness, opacity]` (the full width of a random change), and curves over the particle's life as `[[time 0…1, value], …]`, at most 16 keys: `colorCurve`, `opacityCurve`, `sizeCurve`. `blend: "alpha"` or `"additive"`; `intensity` brightens the colour. `size` is half of the picture's side.
  - `frames: [columns, rows]` with `fps:` plays a picture sheet, blending one cell into the next. `stretch:` pulls the picture along its motion by that many seconds. `facing: [x, y, z]` fixes the way the pictures face in the scene; without it they face the camera.
  - Time: `speed:` scales the emitter's clock, `warmUp:` runs that many seconds (at most 30) before the first frame, so a paused scene shows a full cloud. `seed:` picks the random sequence, and a new one restarts the emitter.
  - Limits: 16 emitters a scene and 1000, 4000 or 8000 particles together (untrusted, user, app).

```loom
Scene3D(camera: .perspective(fov: 45, position: [0, 0, 8])) {
    Emitter3D(image: "spark.png", rate: 40, life: [2, 3], velocity: [0.5, 1], direction: "random", size: [0.05, 0.12], blend: "additive",
        color: "#ffd257", opacityCurve: [[0, 0], [0.2, 1], [1, 0]], warmUp: 3)
}.frame(width: 300, height: 200)
```
