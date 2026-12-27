# Poses, blending and morphs of 3D models

This crate prepares a model that `loom-model-payload` has read, and poses it: tracks of a clip, crossfades, layers, additive layers, joint and skin matrices, morph weights, moved vertices and bounds. It has no outside packages and starts no threads.

The joints are the ones of the character rigs: `LocalPose`, `Skeleton` and the matrix functions come from `loom-terrain-particles`. The result of `Player::pose` can go straight into `Rig::apply`.

Decode with the limits for the scene's trust level. Pass the same trust level to `Model::new`. It keeps one `loom_scene_3d::ModelAsset` with the materials, textures, meshes and skeleton. The asset uses the range of morph weights when it computes mesh and part bounds. For each scene node, call `Poses::bind` with its full ID, asset number and model. The returned player controls playback. Pass `Poses` to the scene as its `ModelPoses`. It advances the matching players, keeps their skin matrices and reports changes to bounds. Rebind when the asset changes and call `remove` when the node goes away.

The cache of loaded models, drawing and the events of a clip stay with the host. `Player::advance` returns the span of time that it passed, so the host can find the events in it. Clips and joints are numbers. `Model::clip` and `Model::joint` find them by name, a path like `a/b/hand` works too.

## Comparing with Swift

`python3 rust/model-poses/compare.py <directory>` compiles the Swift files of the repository with a small program, makes 6,000 random models and compares the bit patterns of the results (all NaNs use one encoding). `--models 200` is a quick run. A difference stops the run and keeps the inputs. Both programs take such a file and the name of a model, and then write all numbers of it.

Apple's `simd` and the portable vectors of Loom round differently. On a Mac with arm64 `simd` uses fused products, another formula for the matrix of a quaternion and an estimate for reciprocals. The functions in `rig_math.rs` follow the one that Swift uses on the same system. Intel Macs are not covered.
