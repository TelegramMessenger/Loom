#![forbid(unsafe_code)]
#![allow(non_snake_case)]
use loom_motion::{Curve, Point, Preset, Rect, Timing, element_transition::*, exit_order::*};
use std::sync::Arc;

#[test]
fn testThePrefixStopsBeforeTheLastSeparator() {
    for (id, prefix) in [
        ("tooltip_3", "tooltip"),
        ("row-2_7", "row-2"),
        ("row_2-7", "row_2"),
        ("tooltip", "tooltip"),
        ("_3", ""),
        ("", ""),
    ] {
        assert_eq!(sink_prefix(id), prefix);
    }
}
#[test]
fn testARetiringLayerSinksBelowTheLowestLiveSibling() {
    let owners = [Some("title"), Some("tooltip_1"), Some("tooltip_2"), None];
    assert_eq!(sink_target(3, "tooltip", owners), Some(1));
    assert_eq!(sink_target(3, "", owners), Some(0));
}
#[test]
fn testLayersWithoutAnOwnerDoNotCount() {
    assert_eq!(sink_target(2, "", [None, Some("title"), None]), Some(1));
    assert_eq!(sink_target(2, "tooltip", [None; 3]), None);
}
#[test]
fn testALayerAlreadyBelowItsSiblingsStays() {
    assert_eq!(sink_target(0, "tooltip", [None, Some("tooltip_1")]), None);
    assert_eq!(sink_target(1, "tooltip", [Some("title"), None, Some("tooltip_1")]), None);
    assert_eq!(sink_target(1, "tooltip", [Some("title"), Some("tooltip_1")]), None);
}
#[test]
fn testARemovedViewPlaysTheNearestExitUpToItsRoot() {
    let own = Curve::named("easeIn", 0.7, 0.1);
    let path = |(root, parent, child), top: usize| [(2, child), (1, parent), (0, root)].into_iter().take(3 - top);
    assert_eq!(exit(path(("fade|shrink", "", ""), 0), Some(own), 1.), Some(Exit::Side(0, "shrink")));
    assert_eq!(exit(path(("fade|shrink", "|fade", "pop"), 0), None, 0.), Some(Exit::Side(1, "fade")));
    assert_eq!(exit(path(("fade|shrink", "|fade", "pop|slideLeft"), 0), None, 0.), Some(Exit::Side(2, "slideLeft")));
    assert_eq!(exit(path(("fade|shrink", "none", ""), 0), None, 1.), Some(Exit::Side(1, "none")));
    assert_eq!(exit(path(("fade|shrink", "", ""), 1), Some(own), 1.), Some(Exit::Fade(own)));
    assert_eq!(
        exit(path(("fade|shrink", "fade|", "|"), 1), None, 1.),
        Some(Exit::Fade(Curve::named("linear", 1., 0.)))
    );
    assert_eq!(exit(path(("fade|shrink", "pop", "fade"), 1), None, 0.), None);
}
#[test]
fn testATransitionIsReadByItsSigns() {
    for text in ["fädé|shrink", "🙂|shrink@0.5/0.2/easeIn+blur4/0.3+below+x3", "|shrink|grow"] {
        assert!(sides(text).1.is_some());
    }
    let s = Side::read(sides("🙂é/0.4|né🙂@0.5/0.2/easeIn+blur4/0.3+below+x3").1.unwrap(), |v| v.parse().ok());
    assert_eq!(s.name, "né🙂");
    assert_eq!((s.scale, s.duration, s.blur, s.blur_duration), (Some(0.5), Some(0.2), Some(4.), Some(0.3)));
    assert_eq!(s.timing, Some(Timing::Preset(Preset::EaseIn)));
    assert!(s.sinks);
    assert_eq!(s.offset, Some(Point { x: 3., y: 0. }));
}
#[test]
fn interruption_preserves_the_shown_pose_and_active_deadline() {
    let c = Context {
        frame: Rect::new(0., 0., 40., 30.),
        container_width: None,
        mirrored: false,
        own: None,
        animation: 0.2,
        update_duration: 0.,
        blur_limit: 16.,
    };
    let read = |v| Side::read(v, |v| v.parse().ok());
    let mut m = Moving::entering(read("grow@0.5/1/linear+blur8+x4"), c, 0.);
    let p = m.pose(0.5);
    assert_eq!((p.opacity, p.scale, p.offset.x, p.blur(4., 16.)), (0.5, 0.75, 2., 6.));
    assert!(m.leaving(read("softShrink@0.25/1+blur8"), c, 0.5));
    assert_eq!(m.pose(0.5), p);
    assert!(m.moves(0.69));
    assert!(!m.moves(0.71));
}
#[test]
fn retiring_siblings_chain_and_lifted_views_follow_depth() {
    let order: Arc<[u64]> = Arc::from([10, 20, 30, 40]);
    let ghost =
        |id, at, moved| Leaving { element: id, followers: Followers::from(order.clone(), at), moved, lifted: vec![] };
    let mut leaving = vec![ghost(20, 2, false), ghost(30, 3, false), ghost(5, 1, true), ghost(90, 4, true)];
    leaving[0].lifted.push(5);
    let out = ExitOrder::arrange(&[10, 40], &leaving, |id| id as f64);
    assert_eq!(out.before[&40], [5, 20, 30]);
    assert_eq!(out.last, [90]);
    assert!(out.lifted.contains(&5));
    let stage = Restack { drawn: Arc::from([10, 40]), surviving: &[10, 40], former: &[10, 20, 30, 40] };
    stage.apply([(&mut leaving[0], Some("row"))], |id| (id == 10).then_some("row-10"), |_| 0.);
    let out = ExitOrder::arrange(&[10, 40], &leaving, |_| 0.);
    assert_eq!(out.before[&10], [20]);
}

#[test]
fn retired_content_keeps_its_original_resource_and_scroll_position_until_exit() {
    use loom_motion::retiring::{Draw, Retired, Retiring};
    let mut host = Retiring::default();
    let c = Context {
        frame: Rect::new(4., 6., 12., 15.),
        container_width: Some(40.),
        mirrored: false,
        own: None,
        animation: 0.4,
        update_duration: 0.,
        blur_limit: 16.,
    };
    let side = |s| Side::read(s, |v| v.parse().ok());
    let entered = Moving::entering(side("grow@0.5/1/linear"), c, 0.);
    let resource = Arc::new(String::from("old picture"));
    let weak = Arc::downgrade(&resource);
    let retained = Retired::departing(resource, entered, side("fade/1/linear"), c, 0.5).unwrap().in_scroll(
        11,
        Point { x: 0., y: 2. },
        Point { x: 0., y: 7. },
    );
    let ghost = Leaving { element: 1, followers: Followers::from(Arc::from([1, 2]), 1), moved: false, lifted: vec![3] };
    host.keep(ghost, retained);
    assert!(host.begin(0.5, &[2], true, |_| 0.5, |_| (Point { x: 0., y: 5. }, Point { x: 0., y: 8. })));
    let mut order = vec![];
    host.draw(0.5, &[2], |draw| match draw {
        Draw::Live(id) => order.push(id),
        Draw::Retired { element, visual, pose } => {
            assert_eq!(visual.as_str(), "old picture");
            assert_eq!((pose.opacity, pose.scale, pose.offset.y), (0.5, 0.75, 2.));
            order.push(element);
        }
    });
    assert_eq!(order, [1, 2]);
    assert!(host.lifts(3));
    assert!(!host.begin(1.5, &[2], false, |_| 0.5, |_| panic!()));
    assert!(weak.upgrade().is_none());
    assert!(!host.lifts(3));
}
