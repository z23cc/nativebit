///|
/// Regressions for the D4a-2 review findings.

///|
/// A 100pt button with a 24pt rounded clip around a child, every node
/// keyless (the scene holds no cold state until the extension needs it).
fn review_rounded_fixture(
  layered : Bool,
) -> (@signal.SceneDriver, @signal.NodeHandle, @signal.NodeHandle) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=200.0,
  )
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(200.0))
    .with_h(Pt(200.0))
  let root = if layered {
    driver.mount_layered_root(0UL, layout~).unwrap()
  } else {
    driver.mount_root(0UL, layout~).unwrap()
  }
  let btn = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0UL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 41, 59),
      radius: @nb.Corners::all(24.0),
    },
  )
  let inner = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(200, 0, 0), },
  )
  ignore(btn.append(inner))
  ignore(driver.scene().set_control_flags(btn.id(), @engine.ctrl_clip_rounded))
  ignore(root.append(btn))
  (driver, root, btn)
}

///|
/// A card drawn 120pt right of its layout, with a hover colour; the pointer
/// rests on what is shown. `(hovered at first, frames staged of six, still
/// owed)`.
fn review_rest_hover(layered : Bool) -> (Bool, Int32, Bool, Bool) {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(300.0))
    .with_h(Pt(200.0))
  let root = if layered {
    d.mount_layered_root(1UL, layout~).unwrap()
  } else {
    d.mount_root(1UL, layout~).unwrap()
  }
  let ext = @signal.WorkbenchExt::new(d)
  let card = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    10UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(40.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(50, 80, 120), },
  )
  card.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::hover(),
        patch: @engine.PaintPatch::new().bg(@nb.Color::rgb(90, 130, 180)),
      },
    ]
  })
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: 120.0,
  })
  ignore(root.append(card))
  assert_true(ext.install()) catch {
    _ => panic()
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  ignore(d.frame_ext(shaper))
  d.push_pointer(135.0, 15.0, Move, now_ns=1_000UL)
  let h0 = d.scene().hovered_id() == card.id()
  let mut staged = 0
  for i in 0..<6 {
    d.set_frame_time_ns((i + 2).to_uint64() * 16_000_000UL)
    if d.frame_ext(shaper) is Staged(_) {
      staged = staged + 1
    }
  }
  (h0, staged, d.needs_frame(), d.scene().hovered_id() == card.id())
}

///|
test "review P1-1/P1-5: a presented hover at rest repaints once and stays" {
  for layered in [true, false] {
    let (h0, staged, owed, h1) = review_rest_hover(layered)
    assert_true(h0)
    assert_eq(staged, 1)
    assert_false(owed)
    assert_true(h1)
  }
}

///|
test "review P1-6: a rounded clip alone gets its sidecar on the first frame" {
  let (driver, _root, _btn) = review_rounded_fixture(false)
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  assert_true(ext.install())
  assert_true(ext_frame(driver, 1_000_000UL, Accepted) is Staged(_))
  assert_true(ext.last_accepted() is Some((_, Some(_), _)))
}

///|
test "review P1-5: outside presses and hover use the presented rounded clip without layers" {
  let (driver, _root, btn) = review_rounded_fixture(false)
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  ignore(driver.register_action(btn, 1))
  let outside = Ref(0)
  assert_true(
    driver.on_press_outside(btn, () => {
      outside.val += 1
      false
    }),
  )
  assert_true(ext.install())
  ignore(ext_frame(driver, 1_000_000UL, Accepted))
  driver.push_pointer(2.0, 2.0, Move, now_ns=2_000_000UL)
  assert_true(driver.scene().hovered_id() != btn.id())
  driver.push_pointer(50.0, 50.0, Move, now_ns=2_100_000UL)
  assert_true(driver.scene().hovered_id().is_present())
  // The corner lies outside the shown button.
  driver.push_pointer(2.0, 2.0, Down, now_ns=2_200_000UL)
  driver.push_pointer(2.0, 2.0, Up, now_ns=2_300_000UL)
  assert_eq(outside.val, 1)
  driver.push_pointer(50.0, 50.0, Down, now_ns=2_400_000UL)
  driver.push_pointer(50.0, 50.0, Up, now_ns=2_500_000UL)
  assert_eq(outside.val, 1)
}

///|
test "review P1-10: a refused base packet halts at once and aborts the render" {
  let (driver, _root, _card) = ext_fixture()
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  assert_true(ext.install())
  assert_false(ext.render_aborted())
  assert_true(ext_frame(driver, 1_000_000UL, UnsupportedFeature) is Staged(_))
  assert_true(ext.render_aborted())
  assert_eq(ext.effective_caps(), @engine.host_cap_all)
  assert_false(driver.needs_frame())
  assert_false(driver.ext_needs_frame())
  // A sidecar refusal that can drop its capability is no abort.
  let (d2, _r2, _b2) = review_rounded_fixture(false)
  let ext2 = @signal.WorkbenchExt::new(d2, host_caps=@engine.host_cap_all)
  assert_true(ext2.install())
  assert_true(ext_frame(d2, 1_000_000UL, UnsupportedFeature) is Staged(_))
  assert_false(ext2.render_aborted())
  assert_true(d2.needs_frame())
  assert_true(ext_frame(d2, 2_000_000UL, Accepted) is Staged(_))
  assert_true(ext2.last_accepted() is Some((_, None, 0U)))
}

///|
test "review P1-4: icon ids are dropped with their port and their source" {
  let (driver, _root, card) = ext_fixture()
  let port = @engine.DeterministicIconPort::new()
  let ext = @signal.WorkbenchExt::new(
    driver,
    host_caps=@engine.host_cap_all,
    icon_port=port,
  )
  ext.bind_icon(card, () => {
    Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(255, 255, 255)))
  })
  assert_true(ext.install())
  ignore(ext_frame(driver, 1_000_000UL, Accepted))
  assert_true(driver.scene().resolved_icon_id(card.id()) is Some(_))
  // Another source: the id resolved for the old one is not drawn.
  assert_true(
    driver
    .scene()
    .set_node_icon(
      card.id(),
      Some((SfSymbol("heart", 16.0, 1), @nb.Color::rgb(255, 255, 255))),
    ),
  )
  assert_true(driver.scene().resolved_icon_id(card.id()) is None)
  ignore(ext_frame(driver, 2_000_000UL, Accepted))
  assert_true(driver.scene().resolved_icon_id(card.id()) is Some(_))
  // No port: released handles are never drawn.
  ext.set_icon_port(None)
  assert_eq(ext.held_icons(), 0)
  assert_true(driver.scene().resolved_icon_id(card.id()) is None)
  ignore(ext_frame(driver, 3_000_000UL, Accepted))
  assert_true(driver.scene().resolved_icon_id(card.id()) is None)
}

///|
test "review P1-11: a part attached with an owner leaves when the owner goes" {
  let (driver, root, _card) = ext_fixture()
  let ext = @signal.WorkbenchExt::new(driver)
  assert_true(ext.install())
  let page = root.scope().child()
  let list = @signal.mount_var_list(
    ext,
    page,
    root,
    0x51UL,
    viewport_h=100.0,
    () => 100,
    (sc, row, _) => {
      let cell = @signal.NodeHandle::box(
        sc,
        driver.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
      )
      ignore(row.append(cell))
    },
  )
  ignore(ext_frame(driver, 1_000_000UL, Accepted))
  assert_true(list.mounted_rows() > 0)
  assert_eq(ext.part_count(), 1)
  page.dispose()
  assert_eq(ext.part_count(), 0)
  driver.scene().mark_dirty(@engine.dirty_paint)
  ignore(ext_frame(driver, 2_000_000UL, Accepted))
  assert_eq(ext.part_count(), 0)
}

///|
test "review P1-2: a var list passes the extended audit on its first frame and after a jump" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = d
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(400.0)),
    )
    .unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  let vl = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    0x9901UL,
    viewport_h=400.0,
    () => 200,
    (sc, row, i) => {
      let h = Float::from_int(18 + i % 5 * 22)
      ignore(
        row.append(
          @signal.NodeHandle::box(
            sc,
            d.scene(),
            0UL,
            layout=@engine.LayoutStyle::default().with_h(Pt(h)),
          ),
        ),
      )
    },
    initial_est_pt=100.0,
    overscan_pt=0.0,
  )
  assert_true(ext.install())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let audit = () => {
    let (pkt, side, _) = ext.last_accepted().unwrap()
    @engine.audit_scene_ext(
      d.scene(),
      pkt,
      side.unwrap_or(FixedArray::make(0, b'\x00')),
      0U,
    )
  }
  ignore(d.frame_ext(shaper))
  let r1 = audit()
  assert_eq(r1.hard_count(), 0)
  assert_eq(r1.warn_count(), 0)
  let mut guard_frames = 0
  while d.ext_needs_frame() && guard_frames < 10 {
    ignore(d.frame_ext(shaper))
    guard_frames = guard_frames + 1
  }
  vl.scroll_to(4000.0)
  ignore(d.frame_ext(shaper))
  let r2 = audit()
  assert_eq(r2.hard_count(), 0)
  assert_eq(r2.warn_count(), 0)
}

///|
test "review P1-3: structural edits keep mounted rows that survive and clamp the active row" {
  let f = var_parity_fx(make_var_items(0, 20, _ => 50.0))
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  let id0 = f.list.row_id(0).unwrap()
  let id2 = f.list.row_id(2).unwrap()
  // Rows appended at the end leave every mounted row in place.
  var_parity_append(f, make_var_items(100, 5, _ => 50.0))
  ignore(var_parity_frame(f))
  assert_true(f.list.row_id(0) == Some(id0))
  assert_true(f.list.row_id(2) == Some(id2))
  // A keyed row follows its record down a prepend.
  var_parity_prepend(f, make_var_items(200, 1, _ => 50.0))
  ignore(var_parity_frame(f))
  assert_true(f.list.row_id(1) == Some(id0))
  assert_true(f.list.row_id(3) == Some(id2))
  // The active row moves with its record and is dropped with the rows.
  assert_true(f.list.set_active_row(3))
  ignore(var_parity_frame(f))
  var_parity_prepend(f, make_var_items(300, 2, _ => 50.0))
  ignore(var_parity_frame(f))
  assert_eq(f.list.active_row(), 5)
  let n = f.items.peek().length()
  f.items.set([])
  f.log.set(f.log.peek().push(Splice(0, n, 0), max_keep=64))
  ignore(var_parity_frame(f))
  assert_eq(f.list.total_rows(), 0)
  assert_eq(f.list.active_row(), -1)
}

///|
test "integration P1-5: context menu respects presented rounded clip hit testing" {
  let (d, _, card) = review_rounded_fixture(false)
  let opens : Ref[Int32] = Ref(0)
  assert_true(d.on_context_menu(card, (_, _) => opens.val = opens.val + 1))
  let ext = @signal.WorkbenchExt::new(
    d,
    host_caps=@engine.host_cap_rounded_clip,
  )
  assert_true(ext.install())
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame_ext(shaper) is Staged(_))
  // Clipped corner (2, 2) must not open context menu; interior (50, 50) must.
  d.push_pointer(2.0, 2.0, Down, button=Secondary, seq_id=1U)
  d.push_pointer(2.0, 2.0, Up, button=Secondary, seq_id=1U)
  assert_eq(opens.val, 0)
  d.push_pointer(50.0, 50.0, Down, button=Secondary, seq_id=2U)
  d.push_pointer(50.0, 50.0, Up, button=Secondary, seq_id=2U)
  assert_eq(opens.val, 1)
}
