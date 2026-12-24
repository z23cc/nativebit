///|
priv struct ScrollCase {
  d : SceneDriver
  ext : WorkbenchExt
  scroll : Scroll
  header : NodeHandle
  rows : Array[NodeHandle]
}

///|
fn scroll_case(n~ : Int32 = 20, rtl~ : Bool = false) -> ScrollCase {
  let d = SceneDriver::new(Graph::new(), viewport_w=200, viewport_h=200)
  let ext = WorkbenchExt::new(d)
  ext.install() |> ignore
  let root = d.mount_root(1UL).unwrap()
  let sc = root.scope()
  if rtl {
    d.bind_direction(sc, () => Rtl)
  }
  let sized = @engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(200))
  let vp = NodeHandle::box(sc.child(), d.scene, 2UL, layout={
    ..sized,
    overflow: Clip,
    direction: if rtl {
      Row
    } else {
      Column
    },
  })
  root.append(vp) |> ignore
  let scroll = d.watch_scroll(vp)
  let rows = []
  for i in 0..<n {
    let row = NodeHandle::box(
      vp.scope().child(),
      d.scene,
      i.to_uint64() + 10UL,
      layout={ ..sized.with_h(Pt(40)), flex_shrink: 0, },
      paint={
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(125, 15, 20),
      },
    )
    vp.append(row) |> ignore
    rows.push(row)
  }
  let header = NodeHandle::box(
    sc.child(),
    d.scene,
    3UL,
    layout=sized.with_h(Pt(60)).with_absolute(top=Pt(0), left=Pt(0)),
  )
  root.append(header) |> ignore
  d.set_ax_role(header, Some(Button)) |> ignore
  { d, ext, scroll, header, rows, }
}

///|
fn ScrollCase::draw(
  self : ScrollCase,
  scale~ : Float = 1,
  result~ : @engine.SubmitResult = Accepted,
) -> Unit raise {
  let r = self.d.begin_frame_ext(
    200,
    200,
    scale,
    @nb.Color::transparent(),
    @engine.DeterministicMetricsShaper::new(),
  )
  guard r is Staged(_) else { fail("expected staged frame") }
  self.d.on_submit_result_ext(result)
}

///|
test "linked translation and content stay on the same pixel grid at fractional scale" {
  let c = scroll_case()
  let link = c.ext
    .scroll_value(
      c.d.root_scope,
      c.scroll,
      Offset,
      input=(0, 100),
      output=(0, -100),
    )
    .unwrap()
  assert_true(link.bind(c.header, TranslateY))
  c.draw()
  c.ext.set_reduced_motion(true)
  for scale in ([1, 1.25, 2] : Array[Float]) {
    for i in 1..<101 {
      let dy = i.to_double() * 0.353
      c.scroll.set_offset(0, dy)
      c.draw(scale~)
      let a = c.ext.presented_rect(c.header).unwrap()
      let b = c.ext.presented_rect(c.rows[0]).unwrap()
      assert_eq((a.y * scale).round(), (b.y * scale).round())
      assert_true((link.get() + dy).abs() < 0.00001)
      assert_eq(c.d.effect_runs_in_frame(), 0)
    }
  }
  assert_true(
    c.d.scene.hit_test_accepted_ext(10, 10, require_action=false) ==
    c.header.id(),
  )
  assert_false(
    c.d.scene.hit_test_accepted_ext(10, 40, require_action=false) ==
    c.header.id(),
  )
  let records = c.d.ax_records().unwrap().0
  assert_true(
    records.any(r => {
      r.packed_id == engine_pack(c.header.id()) &&
      (r.rect.y + 35.3).abs() < 0.01 &&
      r.rect.h == 60
    }),
  )
}

///|
test "difference integrates accepted jumps, reverses immediately and reports crossings once" {
  let c = scroll_case()
  let v = c.ext
    .scroll_value(
      c.d.root_scope,
      c.scroll,
      Difference,
      input=(0, 60),
      output=(0, 60),
    )
    .unwrap()
  let events = []
  assert_true(v.on_cross(40, b => events.push(b)))
  c.draw()
  c.scroll.set_offset(0, 450)
  c.draw(result=Retry)
  assert_eq(v.get(), 0.0)
  assert_true(events.is_empty())
  c.d.on_submit_result_ext(Accepted)
  assert_eq(v.get(), 60.0)
  c.scroll.set_offset(0, 445)
  c.draw()
  assert_eq(v.get(), 55.0)
  c.scroll.set_offset(0, 400)
  c.draw()
  assert_eq(v.get(), 10.0)
  c.scroll.set_offset(0, 0)
  c.draw()
  assert_eq(v.get(), 0.0)
  assert_eq(events, [true, false])
}

///|
test "linked sizes reflow only disjoint absolute overlays and reject dependencies in both orders" {
  let c = scroll_case()
  let link = c.ext
    .scroll_value(
      c.d.root_scope,
      c.scroll,
      Offset,
      input=(0, 40),
      output=(60, 20),
    )
    .unwrap()
  assert_true(link.bind_size(c.scroll.node) is Err(LayoutDependency))
  assert_true(link.bind_size(c.rows[0]) is Err(LayoutDependency))
  assert_true(link.bind_size(c.header) is Ok(_))
  assert_true(
    c.ext.scroll_value(c.d.root_scope, c.d.watch_scroll(c.header), Offset)
    is Err(LayoutDependency),
  )
  c.draw()
  c.scroll.set_offset(0, 26)
  c.draw()
  assert_eq(c.ext.presented_rect(c.header).unwrap().h, 34.0)
  assert_eq(c.scroll.viewport().1, 200.0)
  assert_eq(c.scroll.content().1, 800.0)
  c.header.bind_layout(() => @engine.LayoutStyle::default().with_h(Pt(42)))
  c.draw()
  assert_true(link.error() is Some(LayoutDependency))
}

///|
test "progress crosses viewport, holds on unmount and drops stale bindings" {
  let c = scroll_case()
  let row = c.rows[5]
  let v = c.ext
    .scroll_value(c.d.root_scope, c.scroll, Progress(row), ease=In)
    .unwrap()
  assert_true(v.bind(row, Opacity))
  c.draw()
  assert_eq(v.get(), 0.0)
  c.scroll.set_offset(0, 120)
  c.draw()
  assert_eq(v.get(), 0.25)
  c.scroll.set_offset(0, 300)
  c.draw()
  assert_eq(v.get(), 1.0)
  row.scope().dispose()
  c.draw()
  assert_eq(c.ext.motion_book().links.length(), 0)
  let l = c.ext
    .scroll_value(c.d.root_scope, c.scroll, Offset, input=(0, 400))
    .unwrap()
  assert_true(l.bind(c.header, Opacity))
  c.draw()
  let before = l.get()
  c.scroll.node.scope().dispose()
  c.draw()
  assert_eq(l.get(), before)
  assert_true(l.writer is None)
  assert_eq(c.ext.motion_book().values.length(), 0)
}

///|
test "RTL scroll values use the inline start and reject invalid input" {
  let c = scroll_case(rtl=true)
  let sc = c.d.root_scope
  assert_true(
    c.ext.scroll_value(sc, c.scroll, Offset, input=(1, 1)) is Err(InvalidLink),
  )
  assert_true(
    c.ext.scroll_value(sc, c.scroll, Offset, output=(0, 0.0 / 0.0))
    is Err(InvalidLink),
  )
  assert_true(
    c.ext.scroll_value(sc, c.scroll, Offset, ease=Steps(0, JumpEnd))
    is Err(InvalidLink),
  )
  let v = c.ext
    .scroll_value(sc, c.scroll, Offset, vertical=false, input=(0, 100))
    .unwrap()
  c.draw()
  c.scroll.set_offset(35, 0)
  c.draw()
  assert_eq(v.get(), 0.35)
}

///|
test "1000 progress links only write opacity for visible rows" {
  let c = scroll_case(n=1000)
  for row in c.rows {
    c.ext
    .scroll_value(c.d.root_scope, c.scroll, Progress(row))
    .unwrap()
    .bind(row, Opacity)
    |> ignore
  }
  c.draw()
  let m = c.ext.motion_book()
  c.scroll.set_offset(0, 20000)
  c.draw()
  let links = m.links
  assert_eq(links.length(), 1000)
  assert_eq(links[499].get(), 1.0)
  assert_eq(links[502].get(), 0.5)
  assert_eq(links[505].get(), 0.0)
  assert_eq(
    links
    .filter(l => !l.track.clipped(l.writer.unwrap().bindings[0].id))
    .length(),
    5,
  )
  assert_eq(c.d.effect_runs_in_frame(), 0)
}
