use super::super::continuous::*;

fn heights(values: &[f64]) -> Vec<Option<f64>> {
    values.iter().map(|value| Some(*value)).collect()
}

fn pos(chapter: usize, offset: f64) -> ScrollPosition {
    ScrollPosition { chapter, offset }
}

#[test]
fn empty_book_has_no_window_and_one_chapter_book_has_one() {
    assert_eq!(plan_window(0, pos(0, 0.0), &[], 100.0, 800.0, None), None);
    let window = plan_window(1, pos(0, 0.0), &heights(&[5000.0]), 100.0, 800.0, None).unwrap();
    assert_eq!(window, ScrollWindow { first: 0, last: 0 });
}

#[test]
fn window_surrounds_the_viewport_and_clamps_at_both_ends() {
    let measured = heights(&[2000.0; 10]);
    let middle = plan_window(10, pos(5, 100.0), &measured, 100.0, 800.0, None).unwrap();
    assert_eq!(middle, ScrollWindow { first: 4, last: 6 });
    let start = plan_window(10, pos(0, 0.0), &measured, 100.0, 800.0, None).unwrap();
    assert_eq!(start, ScrollWindow { first: 0, last: 1 });
    let end = plan_window(10, pos(9, 1900.0), &measured, 100.0, 800.0, None).unwrap();
    assert_eq!(end, ScrollWindow { first: 8, last: 9 });
    let beyond = plan_window(10, pos(40, 0.0), &measured, 100.0, 800.0, None).unwrap();
    assert_eq!(beyond.last, 9);
}

#[test]
fn short_neighbours_extend_the_window_but_never_past_the_cap() {
    let measured = heights(&[50.0; 40]);
    let window = plan_window(40, pos(20, 0.0), &measured, 50.0, 800.0, None).unwrap();
    assert!(window.contains(20));
    assert_eq!(window.last - window.first + 1, MAX_WINDOW_CHAPTERS);
    let unmeasured = plan_window(40, pos(20, 0.0), &[], 10.0, 800.0, Some(9)).unwrap();
    assert!(unmeasured.last - unmeasured.first < MAX_WINDOW_CHAPTERS);
    assert!(unmeasured.contains(20));
}

#[test]
fn resolve_crosses_chapter_boundaries_and_clamps() {
    let window = ScrollWindow { first: 3, last: 5 };
    let measured = heights(&[0.0, 0.0, 0.0, 1000.0, 500.0, 700.0]);
    assert_eq!(resolve(window, &measured, 0.0, 250.0), pos(3, 250.0));
    assert_eq!(
        resolve(window, &measured, 0.0, 1000.0),
        pos(4, 0.0),
        "boundary belongs to the next chapter"
    );
    assert_eq!(resolve(window, &measured, 0.0, 1499.0), pos(4, 499.0));
    assert_eq!(resolve(window, &measured, 0.0, 99_999.0), pos(5, 700.0));
    assert_eq!(resolve(window, &measured, 0.0, -40.0), pos(3, 0.0));
    assert_eq!(resolve(window, &measured, 0.0, f64::NAN), pos(3, 0.0));
}

#[test]
fn window_offset_inverts_resolve_and_rejects_unmounted_chapters() {
    let window = ScrollWindow { first: 3, last: 5 };
    let measured = heights(&[0.0, 0.0, 0.0, 1000.0, 500.0, 700.0]);
    assert_eq!(
        window_offset(window, &measured, 0.0, pos(4, 120.0)),
        Some(1120.0)
    );
    assert_eq!(window_offset(window, &measured, 0.0, pos(2, 0.0)), None);
    let there = resolve(window, &measured, 0.0, 1620.0);
    assert_eq!(window_offset(window, &measured, 0.0, there), Some(1620.0));
}

#[test]
fn unmeasured_chapters_use_the_estimate_and_bad_heights_count_as_zero() {
    let mut measured = vec![Some(1000.0), None, Some(f64::NAN), Some(-5.0)];
    measured.push(Some(100.0));
    let window = ScrollWindow { first: 0, last: 4 };
    assert_eq!(
        window_offset(window, &measured, 300.0, pos(2, 10.0)),
        Some(1300.0)
    );
    assert_eq!(
        window_offset(window, &measured, 300.0, pos(4, 0.0)),
        Some(1300.0)
    );
}

#[test]
fn rebase_keeps_the_same_text_on_screen_after_prepending() {
    let measured = heights(&[900.0, 1000.0, 800.0, 600.0, 700.0]);
    let old = ScrollWindow { first: 1, last: 3 };
    let new = ScrollWindow { first: 0, last: 3 };
    // viewport top 250pt into chapter 2 (offset 1000 + 250 from window top)
    assert_eq!(
        rebase(old, new, &measured, 0.0, 1250.0),
        900.0 + 1000.0 + 250.0
    );
    let dropped = ScrollWindow { first: 2, last: 4 };
    assert_eq!(rebase(old, dropped, &measured, 0.0, 1250.0), 250.0);
    // The viewport top's chapter was dropped on the near side: land on the new window's start.
    assert_eq!(rebase(old, dropped, &measured, 0.0, 300.0), 0.0);
}

#[test]
fn follow_holds_while_the_user_is_scrolling_or_the_line_is_visible() {
    let measured = heights(&[1000.0; 6]);
    let window = ScrollWindow { first: 1, last: 3 };
    let playing = pos(2, 100.0);
    assert_eq!(
        follow_target(6, window, &measured, 0.0, 800.0, 1000.0, playing, true),
        FollowAction::Hold
    );
    assert_eq!(
        follow_target(6, window, &measured, 0.0, 800.0, 1000.0, playing, false),
        FollowAction::Hold,
        "line at 1100 is inside 1000..1720"
    );
}

#[test]
fn follow_scrolls_across_a_chapter_boundary_and_mounts_a_missing_chapter() {
    let measured = heights(&[1000.0; 8]);
    let window = ScrollWindow { first: 1, last: 3 };
    let crossing = follow_target(8, window, &measured, 0.0, 800.0, 0.0, pos(3, 200.0), false);
    assert_eq!(
        crossing,
        FollowAction::ScrollTo {
            window,
            window_offset: 2200.0 - 800.0 / 3.0,
            position: pos(3, 200.0)
        }
    );
    let FollowAction::ScrollTo {
        window: mounted,
        window_offset: target,
        position,
    } = follow_target(8, window, &measured, 0.0, 800.0, 0.0, pos(6, 50.0), false)
    else {
        panic!("a playing chapter outside the window must scroll");
    };
    assert!(mounted.contains(6) && !(mounted.first == window.first && mounted.last == window.last));
    assert_eq!(position, pos(6, 50.0));
    assert_eq!(
        resolve(mounted, &measured, 0.0, target + 800.0 / 3.0),
        pos(6, 50.0)
    );
}

#[test]
fn json_entry_point_round_trips_every_operation() {
    let plan = scroll_plan_json(
        r#"{"op":"plan_window","chapterCount":10,"position":{"chapter":5,"offset":100},
            "heights":[2000,2000,2000,2000,2000,2000,2000,2000,2000,2000],"estimate":100,"viewport":800}"#,
    )
    .unwrap();
    assert_eq!(plan, r#"{"window":{"first":4,"last":6}}"#);
    let resolved = scroll_plan_json(
        r#"{"op":"resolve","window":{"first":4,"last":6},"heights":[0,0,0,0,2000,2000,2000],"windowOffset":2500}"#,
    )
    .unwrap();
    assert_eq!(resolved, r#"{"position":{"chapter":5,"offset":500.0}}"#);
    let layout = scroll_plan_json(r#"{"op":"layout","layout":"chapterScrolling"}"#).unwrap();
    assert_eq!(
        layout,
        r#"{"layout":"chapter_scrolling","scrollsAcrossChapters":false}"#
    );
    let follow = scroll_plan_json(
        r#"{"op":"follow","chapterCount":6,"window":{"first":1,"last":3},"heights":[1000,1000,1000,1000,1000,1000],
            "viewport":800,"windowOffset":0,"playing":{"chapter":2,"offset":10},"userScrolledRecently":true}"#,
    )
    .unwrap();
    assert_eq!(follow, r#"{"action":"hold"}"#);
    assert!(scroll_plan_json(r#"{"op":"nope"}"#).is_err());
    assert!(scroll_plan_json("not json").is_err());
}

#[test]
fn layout_names_parse_in_both_spellings() {
    assert_eq!(
        ReaderLayout::parse("chapter_scrolling"),
        Some(ReaderLayout::ChapterScrolling)
    );
    assert_eq!(
        ReaderLayout::parse("chapterScrolling"),
        Some(ReaderLayout::ChapterScrolling)
    );
    assert!(ReaderLayout::parse("scrolling")
        .unwrap()
        .scrolls_across_chapters());
    assert!(!ReaderLayout::Paginated.scrolls_across_chapters());
    assert_eq!(ReaderLayout::parse("other"), None);
}
