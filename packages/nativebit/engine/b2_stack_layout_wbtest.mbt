///|
/// A layer stack built the way an incremental frontend builds one: a private root, `main` first,
/// then one root per overlay.
priv struct StackFixture {
  scene : Scene
  shaper : DeterministicMetricsShaper
  root : StableId
  main : StableId
  label : StableId
  layers : Array[(StableId, LayerDecl)]
}

///|
fn stack_box(w : Dim, h : Dim) -> LayoutStyle {
  {
    ..LayoutStyle::default().with_w(w).with_h(h),
    direction: Column,
    flex_shrink: 0.0,
  }
}

///|
/// `main` holds a fixed-size label, whose text is a local change, and an auto-size one below it.
fn stack_fixture(
  main_style~ : LayoutStyle = {
    ..stack_box(Pct(100.0), Pct(100.0)),
    overflow: Clip,
  },
) -> StackFixture raise {
  let scene = Scene::new()
  let root = scene.create_box(1UL, { ..LayoutStyle::default(), overflow: Clip, })
  let main = scene.create_box(2UL, main_style)
  let label = scene.create_text(
    3UL,
    stack_box(Pt(80.0), Pt(18.0)),
    "one",
    TextStyle::default(),
  )
  let rest = scene.create_text(
    4UL,
    stack_box(Auto, Auto),
    "rest",
    TextStyle::default(),
  )
  assert_true(scene.append_child(root, main))
  assert_true(scene.append_child(main, label))
  assert_true(scene.append_child(main, rest))
  assert_true(scene.set_root_node(root))
  let f = {
    scene,
    shaper: DeterministicMetricsShaper::new(),
    root,
    main,
    label,
    layers: [],
  }
  f.sync()
  f
}

///|
fn StackFixture::sync(self : StackFixture) -> Unit raise {
  let decls = [
    LayerDecl::{
      flags: 0U,
      logical_parent_key: 0UL,
      anchor: AnchorSpec::centered(),
    },
  ]
  for l in self.layers {
    decls.push(l.1)
  }
  assert_true(self.scene.sync_layer_stack(self.root, decls, decls.map(_ => 0U)))
}

///|
fn StackFixture::open(
  self : StackFixture,
  key : UInt64,
  style : LayoutStyle,
  flags~ : UInt32 = 0U,
  anchor~ : AnchorSpec = AnchorSpec::centered(),
) -> StableId raise {
  let id = self.scene.create_box(key, style)
  assert_true(self.scene.set_action(id, 0, key.to_int()))
  assert_true(self.scene.append_child(self.root, id))
  self.layers.push((id, { flags, logical_parent_key: 0UL, anchor, }))
  self.sync()
  id
}

///|
fn StackFixture::close(self : StackFixture) -> Unit raise {
  let (id, _) = self.layers.pop().unwrap()
  assert_true(self.scene.remove_subtree(id))
  self.sync()
}

///|
fn StackFixture::settle(self : StackFixture, w : Float, h : Float) -> Unit {
  if self.scene.needs_layout() {
    self.scene.layout(w, h, self.shaper)
    self.scene.clear_dirty(dirty_layout)
  }
  self.scene.place_overlay_layers(w, h, self.shaper) |> ignore
}

///|
fn StackFixture::rect(self : StackFixture, id : StableId) -> LayoutRect {
  self.scene.layout_rect(id).unwrap()
}

///|
test "layout keeps main's own size and stretches the stack root to the viewport" {
  for
    item in [
      (stack_box(Auto, Auto), 0.0F, 0.0F),
      (stack_box(Pt(120.0), Pt(60.0)), 120.0F, 60.0F),
      (stack_box(Pct(50.0), Pct(25.0)), 100.0F, 25.0F),
    ] {
    let (style, w, h) = item
    let f = stack_fixture(main_style=style)
    f.settle(200.0, 100.0)
    let plain = Scene::new()
    let alone = plain.create_box(2UL, style)
    let label = plain.create_text(
      3UL,
      stack_box(Pt(80.0), Pt(18.0)),
      "one",
      TextStyle::default(),
    )
    let rest = plain.create_text(
      4UL,
      stack_box(Auto, Auto),
      "rest",
      TextStyle::default(),
    )
    assert_true(plain.append_child(alone, label))
    assert_true(plain.append_child(alone, rest))
    assert_true(plain.set_root_node(alone))
    plain.layout(200.0, 100.0, DeterministicMetricsShaper::new())
    // The stack places `main` exactly as a plain root is placed.
    assert_eq(Some(f.rect(f.main)), plain.layout_rect(alone))
    let r = f.rect(f.main)
    if w > 0.0 {
      assert_eq((r.w, r.h), (w, h))
    }
    let root = f.rect(f.root)
    assert_eq((root.x, root.y, root.w, root.h), (0.0, 0.0, 200.0, 100.0))
  }
}

///|
test "a local change under a layer stack re-places one node" {
  let f = stack_fixture()
  let pop = f.open(9UL, stack_box(Pt(60.0), Pt(40.0)))
  f.settle(200.0, 100.0)
  let passes = f.scene.layout_passes
  let shown = f.rect(pop)
  assert_eq((shown.x, shown.y), (70.0, 30.0))
  let (computed, reused) = f.scene.layout_work()
  assert_true(f.scene.set_text(f.label, "two"))
  f.settle(200.0, 100.0)
  assert_eq(f.scene.layout_passes, passes)
  let (after, kept) = f.scene.layout_work()
  assert_eq((after - computed, kept - reused), (1UL, 0UL))
  assert_eq(f.rect(pop), shown)
}

///|
test "an overlay limited by the viewport grows back with the room, on local frames too" {
  let f = stack_fixture()
  let pop = f.open(9UL, { ..stack_box(Pt(60.0), Pt(300.0)), overflow: Clip, })
  f.settle(200.0, 100.0)
  assert_eq(f.rect(pop).h, 84.0)
  // Only the label changed: the limited size stays and is not taken for the natural one.
  assert_true(f.scene.set_text(f.label, "two"))
  f.settle(200.0, 100.0)
  assert_eq(f.rect(pop).h, 84.0)
  f.scene.mark_dirty(dirty_layout)
  f.settle(200.0, 200.0)
  assert_eq(f.rect(pop).h, 184.0)
  f.scene.mark_dirty(dirty_layout)
  f.settle(200.0, 400.0)
  assert_eq(f.rect(pop).h, 300.0)
}

///|
test "a new viewport, structure or font epoch each brings back a full pass" {
  let f = stack_fixture()
  f.settle(200.0, 100.0)
  let passes = f.scene.layout_passes
  // The same viewport and nothing pending: nothing to place.
  f.scene.layout(200.0, 100.0, f.shaper)
  assert_eq(f.scene.layout_passes, passes)
  f.scene.layout(180.0, 100.0, f.shaper)
  assert_eq(f.scene.layout_passes, passes + 1)
  assert_eq(f.rect(f.main).w, 180.0)
  let added = f.scene.create_box(8UL, stack_box(Pt(10.0), Pt(10.0)))
  assert_true(f.scene.append_child(f.main, added))
  f.settle(180.0, 100.0)
  assert_eq(f.scene.layout_passes, passes + 2)
  assert_true(f.rect(added).y > 18.0)
  // A new font epoch empties every measurement without raising `dirty_layout`.
  let epoch = f.shaper.bump_font_epoch()
  assert_eq(f.scene.dirty_flags() & dirty_layout, 0U)
  f.scene.layout(180.0, 100.0, f.shaper)
  assert_eq(f.scene.layout_passes, passes + 3)
  assert_eq(f.scene.shaped_paragraph(f.label).unwrap().font_epoch, epoch)
}

///|
test "the content cap measures main and no overlay" {
  let f = stack_fixture(main_style=stack_box(Auto, Auto))
  f.scene.set_content_cap(Some((500.0, 500.0)))
  f.settle(200.0, 100.0)
  let alone = f.scene.content_size()
  assert_true(alone is Some((w, h)) && w >= 80.0 && h > 18.0)
  f.open(9UL, stack_box(Pt(400.0), Pt(300.0))) |> ignore
  f.settle(200.0, 100.0)
  assert_eq(f.scene.content_size(), alone)
}

///|
/// Both ways: a placement recorded for one kind of root says nothing about the other, and both
/// happen at the same viewport.
test "a root that becomes a stack, or stops being one, is placed again" {
  let build = (stack : Bool) => {
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      {
        ..LayoutStyle::default()
        .with_w(Pt(100.0))
        .with_h(Pt(80.0))
        .with_flow(reverse=true),
        direction: Row,
      },
      None,
      -1,
      -1,
    )
    arena.push_box(root, 2UL, stack_box(Pt(30.0), Pt(20.0)), None, -1, -1)
    |> ignore
    let layer = arena.push_box(
      root,
      3UL,
      stack_box(Pt(40.0), Pt(20.0)),
      None,
      -1,
      -1,
    )
    arena.set_root(root)
    if stack {
      arena.set_layer_stack_root(root)
      arena.set_overlay_layer(
        layer,
        layer_flag_layer,
        0UL,
        AnchorSpec::centered(),
      )
    }
    arena
  }
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let show = (stack : Bool) => {
    let arena = build(stack)
    scene.reconcile(arena)
    scene.sync_cold_after_reconcile(arena, StableId::invalid())
    scene.layout(100.0, 80.0, shaper)
    scene.clear_dirty(dirty_layout)
    let ids = scene.children_ids(scene.root_id())
    ids.map(id => scene.layout_rect(id).unwrap().x)
  }
  let row = show(false)
  assert_eq(row, [70.0, 30.0])
  assert_true(scene.measure_cache[scene.root.idx].order is Some(_))
  assert_eq(show(true), [0.0, 0.0])
  // A reversed row paints its children the other way round. A stack never does.
  assert_true(scene.measure_cache[scene.root.idx].order is None)
  assert_eq(show(false), row)
}
