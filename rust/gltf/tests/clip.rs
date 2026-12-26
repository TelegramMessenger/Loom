#![forbid(unsafe_code)]
use loom_gltf::encoded_payload;
use loom_model_payload::{Limits, decode};

const CLIP_UNDER_ROTATED_ROOT: &[u8] = br#"{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"children":[1],"rotation":[0,0.7071,0,0.7071]},{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"buffers":[{"byteLength":68,"uri":"data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAAAAAAAAAAAAgD8AAAAAAAAAAAAAAAAAAAAAAACAPwAAAAA="}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":8},{"buffer":0,"byteOffset":44,"byteLength":24}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]},{"bufferView":1,"componentType":5126,"count":2,"type":"SCALAR","min":[0],"max":[1]},{"bufferView":2,"componentType":5126,"count":2,"type":"VEC3"}],"animations":[{"samplers":[{"input":1,"output":2}],"channels":[{"sampler":0,"target":{"node":1,"path":"translation"}}]}]}"#;

#[test]
fn a_clip_under_a_rotated_root_keeps_the_negative_zero_of_the_inverse() {
    let payload = encoded_payload(CLIP_UNDER_ROTATED_ROOT, Limits::STANDARD.into(), None).unwrap();
    let model = decode(&payload, Limits::STANDARD).unwrap();
    let joint: Vec<u32> = model.joints()[0]
        .transform
        .floats()
        .map(f32::to_bits)
        .collect();
    assert_eq!(joint[joint.len() - 4..], [0, 0x8000_0000, 0, 0x3f80_0000]);
}
