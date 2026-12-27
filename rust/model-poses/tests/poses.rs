use loom_model_payload::{Error, Limits, decode};
use loom_model_poses::{Layer, Model, Player, Scratch, Span};

const STILL: [f32; 4] = [0.0, 0.0, 0.0, 1.0];
const TURNED: [f32; 4] = [0.0, 0.6, 0.0, 0.8];

#[derive(Default)]
struct Payload(Vec<u8>);

impl Payload {
    fn new(meshes: u32, joints: u32, clips: u32) -> Self {
        Self::default().words(&[0x334d_4754, 3, 0, 0, meshes, joints, clips, 0])
    }

    fn words(mut self, words: &[u32]) -> Self {
        self.0.extend(words.iter().flat_map(|w| w.to_le_bytes()));
        self
    }

    fn floats(self, floats: &[f32]) -> Self {
        self.words(&floats.iter().map(|v| v.to_bits()).collect::<Vec<_>>())
    }

    fn name(mut self, name: &str) -> Self {
        self = self.words(&[name.len() as u32]);
        self.0.extend(name.bytes());
        self
    }

    fn triangle(self, size: f32) -> Self {
        self.words(&[3, 1, 0, u32::MAX])
            .floats(&[0.0, 0.0, 0.0, size, 0.0, 0.0, 0.0, size, 0.0])
            .words(&[0, 1, 2])
    }

    fn joint(self, name: &str, parent: u32) -> Self {
        let matrix: Vec<f32> = (0..16).map(|i| f32::from(i % 5 == 0)).collect();
        self.name(name)
            .words(&[parent])
            .floats(&[1.0, 0.0, 0.0])
            .floats(&STILL)
            .floats(&[1.0; 3])
            .floats(&matrix)
    }

    fn clip(mut self, name: &str, joints: u32, rotations: [[f32; 4]; 2]) -> Self {
        self = self.name(name).floats(&[1.0]).words(&[joints, 0]);
        for joint in 0..joints {
            self = self
                .words(&[joint, 2, 2])
                .floats(&[0.0, 1.0])
                .floats(rotations.as_flattened());
        }
        self
    }

    fn model(&self) -> Result<Model<'_>, Error> {
        Model::new(
            &decode(&self.0, Limits::STANDARD)?,
            loom_scene_3d::Trust::App,
        )
    }
}

fn chain() -> Payload {
    Payload::new(1, 3, 2)
        .triangle(1.0)
        .joint("hip", u32::MAX)
        .joint("knee", 0)
        .joint("foot", 1)
        .clip("still", 3, [STILL; 2])
        .clip("turn", 3, [STILL, TURNED])
}

fn rotations(player: &mut Player, model: &Model) -> Vec<[f32; 4]> {
    player
        .pose(model, &mut Scratch::default())
        .iter()
        .map(|pose| pose.rotation)
        .collect()
}

fn layer(model: &Model, joint: Option<usize>, additive: bool) -> Layer {
    Layer {
        clip: model.clip("turn").unwrap(),
        weight: 1.0,
        joint,
        sync: false,
        looped: false,
        additive,
    }
}

#[test]
fn an_interrupted_crossfade_goes_on_from_the_pose_it_had() {
    let bytes = chain();
    let model = bytes.model().unwrap();
    let [still, turn] = ["still", "turn"].map(|name| model.clip(name).unwrap());
    let mut player = Player::new(&model);
    player.play(&model, turn, false, 0.0, None, Some(1.0));
    assert_eq!(rotations(&mut player, &model), [TURNED; 3]);
    player.play(&model, still, true, 1.0, None, None);
    assert_eq!(rotations(&mut player, &model), [TURNED; 3]);
    player.advance(&model, 0.5);
    let half = rotations(&mut player, &model);
    assert!(half[0][1] > 0.3 && half[0][1] < 0.33);
    player.play(&model, turn, false, 1.0, None, None);
    assert_eq!(rotations(&mut player, &model), half);
    player.advance(&model, 1.0);
    assert!(!player.is_blending());
    assert_eq!(rotations(&mut player, &model), [TURNED; 3]);
}

#[test]
fn a_layer_moves_its_joint_and_all_below_it() {
    let bytes = chain();
    let model = bytes.model().unwrap();
    let mut player = Player::new(&model);
    player.play(&model, model.clip("still").unwrap(), true, 0.0, None, None);
    player.set_layers(&model, &[layer(&model, model.joint("a/knee"), false)]);
    player.advance(&model, 2.0);
    assert_eq!(rotations(&mut player, &model), [STILL, TURNED, TURNED]);
    player.set_layers(&model, &[layer(&model, Some(usize::MAX), false)]);
    assert_eq!(rotations(&mut player, &model), [STILL; 3]);
    player.set_layers(&model, &[layer(&model, model.joint("foot"), true)]);
    assert_eq!(
        rotations(&mut player, &model),
        [STILL, STILL, TURNED],
        "a layer with the same clip keeps its time"
    );
}

#[test]
fn a_step_tells_which_time_it_passed() {
    let bytes = chain();
    let model = bytes.model().unwrap();
    let clip = model.clip("turn").unwrap();
    let mut player = Player::new(&model);
    player.play(&model, clip, true, 0.0, None, Some(0.75));
    let span = Span {
        clip,
        from: 0.75,
        to: 1.25,
        looped: true,
    };
    assert_eq!(player.advance(&model, 0.5), Some(span));
    assert_eq!(player.time(), 0.25);
    player.play(&model, clip, false, 0.0, Some(-1.0), Some(0.25));
    assert_eq!(player.advance(&model, 0.5).map(|span| span.to), Some(0.0));
    assert!(!player.is_playing());
    assert_eq!(player.advance(&model, 0.5), None);
}

#[test]
fn a_zero_turned_to_the_shorter_way_stays_positive() {
    let bytes = Payload::new(1, 1, 1)
        .triangle(1.0)
        .joint("hip", u32::MAX)
        .clip("flip", 1, [[-0.0, 0.0, 0.0, 1.0], [0.0, 0.6, 0.0, -0.8]]);
    let model = bytes.model().unwrap();
    let mut player = Player::new(&model);
    player.play(&model, 0, false, 0.0, None, Some(0.5));
    assert_eq!(rotations(&mut player, &model)[0][0].to_bits(), 0);
}

#[test]
fn a_tiny_triangle_gets_a_normal_and_a_far_one_is_refused() {
    let normal = |size| {
        let bytes = Payload::new(1, 0, 0).triangle(size);
        let model = bytes.model()?;
        Ok(model.asset().meshes[0].normals[2])
    };
    assert_eq!(normal(1e-30), Ok([0.0, 0.0, 1.0]));
    assert_eq!(normal(0.0), Ok([0.0, 1.0, 0.0]));
    assert_eq!(normal(2e9), Err(Error::LimitExceeded));
}

#[test]
fn a_morph_starts_from_the_base_each_time() {
    let bytes = Payload::new(1, 0, 0)
        .words(&[3, 1, 65, u32::MAX])
        .floats(&[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0])
        .floats(&[0.0, 0.0, 1.0].repeat(3))
        .words(&[1])
        .floats(&[0.0])
        .words(&[3])
        .floats(&[0.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0])
        .floats(&[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0])
        .words(&[0, 1, 2])
        .words(&[0]);
    let model = bytes.model().unwrap();
    let submesh = &model.asset().meshes[0];
    let morph = model.morph(0).unwrap();
    let mut out = Vec::new();
    assert!(!morph.apply(&[0.0], submesh, &mut out));
    for weight in [1.0, 0.5, 0.5] {
        assert!(morph.apply(&[weight], submesh, &mut out));
        assert_eq!(out[0].position, submesh.positions[0]);
        assert_eq!(out[1].position, [1.0, 0.0, 2.0 * weight]);
        assert!((out[1].normal[0] / out[1].normal[2] - weight).abs() < 1e-6);
    }
}

#[test]
fn the_scene_only_updates_the_bound_instance_and_reports_changed_bounds() {
    use loom_model_poses::Poses;
    use loom_scene_3d::{Bounds, Id, ModelPoses};

    let bytes = Payload::new(1, 1, 1)
        .words(&[3, 1, 4, u32::MAX])
        .floats(&[0., 0., 0., 1., 0., 0., 0., 1., 0.])
        .words(&[0; 6])
        .floats(&[1., 0., 0., 0.].repeat(3))
        .words(&[0, 1, 2])
        .joint("hip", u32::MAX)
        .clip("turn", 1, [STILL, [0., 0., 1., 0.]]);
    let model = bytes.model().unwrap();
    let mut poses = Poses::default();
    let id = Id {
        index: 4,
        generation: 1,
    };
    let other = Id {
        generation: 2,
        ..id
    };
    poses
        .bind(id, 3, &model)
        .play(&model, 0, false, 0., None, None);
    let mut changes = vec![];
    poses.evaluate(0.5, &[(other, 3), (id, 4)], &mut changes);
    assert!(changes.is_empty());
    assert_eq!(poses.player(id).unwrap().time(), 0.);
    poses.evaluate(0., &[(id, 3)], &mut changes);
    assert_eq!(
        changes,
        [(
            id,
            Bounds {
                lo: [1., 0., 0.],
                hi: [2., 1., 0.]
            }
        )]
    );
    changes.clear();
    poses.evaluate(1., &[(id, 3)], &mut changes);
    assert_eq!(
        changes,
        [(
            id,
            Bounds {
                lo: [0., -1., 0.],
                hi: [1., 0., 0.]
            }
        )]
    );
    assert_eq!(poses.skin(id).unwrap()[0][0][0], -1.);
    changes.clear();
    poses.evaluate(1., &[(id, 3)], &mut changes);
    assert!(changes.is_empty());
    poses.remove(id);
    assert!(poses.skin(id).is_none());
}
