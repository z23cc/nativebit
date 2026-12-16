///|
/// Phase 1 revision regression for `element::Runtime` (P1-2).
///
/// A change inside a Relayout Boundary deliberately leaves `dirty_layout` clear and is owed an
/// in-place re-placement instead. A runtime that gates layout on `dirty_layout` alone never
/// runs it, so the queue stays outstanding and the frame ends with stale geometry.

///|
priv struct P1RevModel {
  label : String
}

///|
priv enum P1RevMsg {
  SetLabel(String)
}

///|
test "P1 Runtime settles a Relayout Boundary change it was never told about" {
  let app : @element.App[P1RevModel, P1RevMsg] = {
    update: fn(_m, msg) {
      match msg {
        SetLabel(next) => { label: next, }
      }
    },
    view: fn(m) {
      @element.div()
      .key(9000UL)
      .w_pt(320.0)
      .h_pt(200.0)
      .col()
      .child(
        // `Pt x Pt` text leaf: a strict Relayout Boundary.
        @element.text(m.label).key(9001UL).w_pt(240.0).h_pt(28.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, { label: "short", }, 320.0, 200.0, 1.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  assert_false(rt.scene().needs_layout())
  // Exercise the normal Elm path too, so the view-driven route stays covered.
  rt.dispatch_msg(SetLabel("short label"))
  let _ = rt.frame_with_host([], 1500UL, shaper, host, clip, fn(_) { Accepted })
  assert_false(rt.scene().needs_layout())

  // Drive the retained scene directly, exactly as an incremental frontend does. This is the
  // one case where `dirty_layout` stays clear on purpose.
  let leaf = rt.scene().find_unique_by_key(9001UL)
  assert_true(leaf.is_present())
  assert_true(
    rt.scene().set_text(leaf, "a considerably longer label than before"),
  )
  assert_true(rt.scene().needs_layout())
  assert_true(rt.needs_tick())

  // One frame must settle it. Before the fix the runtime checked `dirty_layout` only, so the
  // boundary stayed queued and `needs_tick()` never went quiet.
  let _ = rt.frame_with_host([], 2000UL, shaper, host, clip, fn(_) { Accepted })
  assert_false(rt.scene().needs_layout())
}
