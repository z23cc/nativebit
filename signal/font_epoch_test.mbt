///|
priv struct EpochAuditShaper {
  inner : @engine.DeterministicMetricsShaper
  shape_epochs : Map[UInt32, UInt32]
  release_counts : Map[UInt32, Int32]
  stale_releases : Array[UInt32]
  double_releases : Array[UInt32]
  mut shape_calls : Int32
  mut bump_every_shape : Bool
  mut bump_on_call : Int32
}

///|
fn EpochAuditShaper::new() -> EpochAuditShaper {
  {
    inner: @engine.DeterministicMetricsShaper::new(),
    shape_epochs: Map([]),
    release_counts: Map([]),
    stale_releases: [],
    double_releases: [],
    shape_calls: 0,
    bump_every_shape: false,
    bump_on_call: 0,
  }
}

///|
fn EpochAuditShaper::live_current_epoch_shapes(
  self : EpochAuditShaper,
) -> Array[UInt32] {
  let cur = self.inner.current_font_epoch()
  let live : Array[UInt32] = []
  for id, ep in self.shape_epochs {
    if ep == cur && self.release_counts.get(id).unwrap_or(0) == 0 {
      live.push(id)
    }
  }
  live.sort()
  live
}

///|
impl @engine.TextLayoutPort for EpochAuditShaper with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for EpochAuditShaper with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  self.shape_calls += 1
  if self.bump_every_shape || self.shape_calls == self.bump_on_call {
    self.inner.bump_font_epoch() |> ignore
  }
  let sp = self.inner.shape_paragraph(text, size, width)
  self.shape_epochs[sp.shape_id] = sp.font_epoch
  sp
}

///|
impl @engine.TextLayoutPort for EpochAuditShaper with fn shape_code(
  self,
  text,
  size,
  width,
  spans,
) {
  self.shape_calls += 1
  if self.bump_every_shape || self.shape_calls == self.bump_on_call {
    self.inner.bump_font_epoch() |> ignore
  }
  let sp = @engine.TextLayoutPort::shape_code(
    self.inner,
    text,
    size,
    width,
    spans,
  )
  self.shape_epochs[sp.shape_id] = sp.font_epoch
  sp
}

///|
impl @engine.TextLayoutPort for EpochAuditShaper with fn release_shape(self, id) {
  let cur = self.inner.current_font_epoch()
  match self.shape_epochs.get(id) {
    Some(ep) if ep == cur => ()
    _ => self.stale_releases.push(id)
  }
  let next = self.release_counts.get(id).unwrap_or(0) + 1
  self.release_counts[id] = next
  if next > 1 {
    self.double_releases.push(id)
  }
  self.inner.release_shape(id)
}

///|
impl @engine.TextLayoutPort for EpochAuditShaper with fn caret_x_for_utf16(
  self,
  id,
  line,
  index,
) {
  self.inner.caret_x_for_utf16(id, line, index)
}

///|
impl @engine.TextLayoutPort for EpochAuditShaper with fn utf16_for_x(
  self,
  id,
  line,
  x,
) {
  self.inner.utf16_for_x(id, line, x)
}

///|
fn make_text_window(
  key : UInt64,
  initial : String,
) -> (@signal.SceneDriver, @signal.NodeHandle, @signal.Signal[String]) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=80.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let text = root.scope().signal(initial)
  let node = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    key,
    initial,
  )
  node.bind_text(() => text.get())
  ignore(root.append(node))
  (driver, node, text)
}

///|
test "shared shaper epoch bump reshapes a clean second window without leaks or double releases" {
  let shaper = EpochAuditShaper::new()
  let (driver_a, node_a, _) = make_text_window(10UL, "Window A")
  let (driver_b, node_b, _) = make_text_window(20UL, "Window B")

  assert_true(driver_a.frame(shaper) is Staged(1))
  assert_true(driver_b.frame(shaper) is Staged(1))
  let a1 = driver_a.scene().shaped_of(node_a.id()).unwrap()
  let b1 = driver_b.scene().shaped_of(node_b.id()).unwrap()
  assert_eq((a1.font_epoch, b1.font_epoch), (1U, 1U))
  assert_eq(shaper.live_current_epoch_shapes(), [a1.shape_id, b1.shape_id])

  // Window A bumps the shared font table (as on NeedReshape) and redraws.
  assert_eq(shaper.inner.bump_font_epoch(), 2U)
  assert_true(driver_a.frame(shaper) is Staged(2))
  let a2 = driver_a.scene().shaped_of(node_a.id()).unwrap()
  assert_eq(a2.font_epoch, 2U)
  assert_true(a2.shape_id != a1.shape_id)

  // Window B has no local mutations or dirty flags, yet reshapes against epoch 2.
  assert_eq(driver_b.scene().dirty_flags(), 0U)
  assert_true(driver_b.frame(shaper) is Staged(2))
  let b2 = driver_b.scene().shaped_of(node_b.id()).unwrap()
  assert_eq(b2.font_epoch, 2U)
  assert_true(b2.shape_id != b1.shape_id)
  assert_eq(driver_b.scene().font_epoch(), 2U)
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])
  assert_eq(shaper.live_current_epoch_shapes(), [a2.shape_id, b2.shape_id])

  driver_a.scene().release_all_shapes(shaper)
  driver_b.scene().release_all_shapes(shaper)
  assert_eq(shaper.live_current_epoch_shapes(), [])
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])
  assert_eq(shaper.release_counts.get(a1.shape_id), None)
  assert_eq(shaper.release_counts.get(b1.shape_id), None)
  assert_eq(shaper.release_counts.get(a2.shape_id), Some(1))
  assert_eq(shaper.release_counts.get(b2.shape_id), Some(1))
}

///|
test "three consecutive font epoch drifts exit Unchanged, keep dirty_layout and leak nothing" {
  let shaper = EpochAuditShaper::new()
  let (driver, node, _) = make_text_window(10UL, "drifting")
  let passes = Ref(0)
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(after_layout=_ => {
          passes.val += 1
          false
        }),
      ),
    ),
  )
  shaper.bump_every_shape = true

  let outcome = driver.begin_frame_ext(
    200.0,
    80.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    shaper,
  )
  assert_eq(outcome, Unchanged)
  assert_eq(passes.val, 3)
  assert_true(shaper.shape_calls > 0)
  assert_eq(driver.staged_frames(), 0)
  assert_true(driver.staged_packet() is None)
  assert_true(driver.phase() is Idle)
  assert_false(driver.graph().is_write_gate_closed())
  assert_true((driver.scene().dirty_flags() & @engine.dirty_layout) != 0U)
  assert_true(driver.needs_frame())
  assert_eq(shaper.live_current_epoch_shapes(), [])
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])

  // Once the epoch settles, the next frame stages cleanly against the latest epoch.
  shaper.bump_every_shape = false
  passes.val = 0
  assert_true(driver.frame_ext(shaper) is Staged(1))
  assert_eq(passes.val, 1)
  let sp = driver.scene().shaped_of(node.id()).unwrap()
  assert_eq(sp.font_epoch, shaper.inner.current_font_epoch())
  assert_eq(shaper.live_current_epoch_shapes(), [sp.shape_id])

  driver.scene().release_all_shapes(shaper)
  assert_eq(shaper.live_current_epoch_shapes(), [])
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])
}

///|
test "mid-pass font epoch bump never releases an earlier-epoch shape on a sibling node" {
  let shaper = EpochAuditShaper::new()
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=120.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let t1 = root.scope().signal("first-1")
  let t2 = root.scope().signal("second-1")
  let n1 = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    11UL,
    "first-1",
  )
  let n2 = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    12UL,
    "second-1",
  )
  n1.bind_text(() => t1.get())
  n2.bind_text(() => t2.get())
  ignore(root.append(n1))
  ignore(root.append(n2))

  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(shaper.shape_calls, 2)

  // Both text nodes reshape on frame 2; the first shape call bumps the epoch mid-pass.
  t1.set("first-2")
  t2.set("second-2")
  shaper.bump_on_call = 3
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])
  let s1 = driver.scene().shaped_of(n1.id()).unwrap()
  let s2 = driver.scene().shaped_of(n2.id()).unwrap()
  assert_eq((s1.font_epoch, s2.font_epoch), (2U, 2U))
  assert_eq(shaper.live_current_epoch_shapes(), [s1.shape_id, s2.shape_id])

  driver.scene().release_all_shapes(shaper)
  assert_eq(shaper.live_current_epoch_shapes(), [])
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])
}

///|
test "double mid-pass epoch jump with reverse-order node retirement releases only latest epoch once" {
  let shaper = EpochAuditShaper::new()
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=120.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let child1 = root.scope().child()
  let child2 = root.scope().child()
  let n1 = @signal.NodeHandle::text(child1, driver.scene(), 11UL, "a")
  let n2 = @signal.NodeHandle::text(child2, driver.scene(), 12UL, "b")
  ignore(root.append(n1))
  ignore(root.append(n2))

  // Frame 1 at epoch 1: both nodes shaped (calls 1 & 2).
  assert_true(driver.frame_ext(shaper) is Staged(1))
  assert_eq(shaper.shape_calls, 2)

  // Frame 2 first pass bumps on every shape call:
  // n1 shapes in epoch 2, n2 shapes in epoch 3.
  // after_layout retires n2 (epoch 3) FIRST, then n1 (epoch 2) SECOND.
  let retired = Ref(false)
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(after_layout=_ => {
          if !retired.val {
            retired.val = true
            shaper.bump_every_shape = false
            child2.dispose()
            child1.dispose()
          }
          false
        }),
      ),
    ),
  )

  driver.scene().mark_dirty(@engine.dirty_layout)
  driver.scene().set_text(n1.id(), "a2") |> ignore
  driver.scene().set_text(n2.id(), "b2") |> ignore
  shaper.bump_every_shape = true
  assert_true(driver.frame_ext(shaper) is Staged(2))

  let latest = shaper.inner.current_font_epoch()
  assert_true(latest >= 3U)
  let mut latest_count = 0
  let mut older_count = 0
  for id, ep in shaper.shape_epochs {
    if ep == latest {
      // Latest-epoch shapes were released exactly once when the pass was discarded.
      assert_eq(shaper.release_counts.get(id), Some(1))
      latest_count += 1
    } else if ep > 1U {
      // Older mid-pass epoch shapes were never released (table already gone).
      assert_eq(shaper.release_counts.get(id), None)
      older_count += 1
    }
  }
  assert_true(latest_count >= 1)
  assert_true(older_count >= 1)
  assert_eq(shaper.stale_releases, [])
  assert_eq(shaper.double_releases, [])
  driver.scene().release_all_shapes(shaper)
  assert_eq(shaper.live_current_epoch_shapes(), [])
}

///|
fn make_narrow_plain_field() -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  EpochAuditShaper,
) raise {
  let nowrap : @engine.TextStyle = {
    ..@engine.TextStyle::default(),
    wrap: false,
  }
  let shaper = EpochAuditShaper::new()
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=80.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let buf = @signal.TextBuffer::new(root.scope(), initial="")
  let field = driver
    .mount_text_field(
      root.scope(),
      root,
      10UL,
      buf,
      style=nowrap,
      layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(28.0)),
    )
    .unwrap()
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(driver.scene().scroll_offset(field.id()), Some((0.0, 0.0)))
  (driver, field, shaper)
}

///|
test "plain TextField preserves caret auto-reveal across single and three-drift font epoch bumps" {
  let typed_long = "01234567890123456789"
  // Control run without drift.
  let (driver_ok, field_ok, shaper_ok) = make_narrow_plain_field()
  driver_ok.push_host_key(
    Window,
    0U,
    0U,
    session=driver_ok.ime_session(),
    seq=1UL,
    chars=typed_long,
    interps=[InsertText(-1, 0, typed_long)],
  )
  assert_true(driver_ok.frame(shaper_ok) is Staged(3))
  let (sx_ok, _) = driver_ok.scene().scroll_offset(field_ok.id()).unwrap()
  assert_true(sx_ok > 0.0)

  // Single mid-pass drift (retries and stages in the same frame).
  let (driver1, field1, shaper1) = make_narrow_plain_field()
  driver1.push_host_key(
    Window,
    0U,
    0U,
    session=driver1.ime_session(),
    seq=1UL,
    chars=typed_long,
    interps=[InsertText(-1, 0, typed_long)],
  )
  shaper1.bump_on_call = shaper1.shape_calls + 1
  assert_true(driver1.frame(shaper1) is Staged(3))
  let (sx1, _) = driver1.scene().scroll_offset(field1.id()).unwrap()
  assert_eq(sx1, sx_ok)
  assert_eq(shaper1.stale_releases, [])
  assert_eq(shaper1.double_releases, [])

  // Three consecutive drifts (nobreak -> Unchanged); next stable frame still reveals.
  let (driver3, field3, shaper3) = make_narrow_plain_field()
  driver3.push_host_key(
    Window,
    0U,
    0U,
    session=driver3.ime_session(),
    seq=1UL,
    chars=typed_long,
    interps=[InsertText(-1, 0, typed_long)],
  )
  shaper3.bump_every_shape = true
  assert_eq(
    driver3.begin_frame(200.0, 80.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper3),
    Unchanged,
  )
  shaper3.bump_every_shape = false
  // Reset scroll offset back to 0 to prove the next frame actually runs auto-reveal.
  driver3.scene().set_scroll_offset(field3.id(), 0.0, 0.0)
  assert_true(driver3.frame(shaper3) is Staged(3))
  let (sx3, _) = driver3.scene().scroll_offset(field3.id()).unwrap()
  assert_eq(sx3, sx_ok)
  assert_eq(shaper3.stale_releases, [])
  assert_eq(shaper3.double_releases, [])
}

///|
fn make_short_code_field() -> (
  @signal.SceneDriver,
  @signal.TextBuffer,
  @engine.StableId,
  EpochAuditShaper,
) raise {
  let shaper = EpochAuditShaper::new()
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=160.0,
    viewport_h=60.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let buf = @signal.TextBuffer::new(root.scope(), initial="", multiline=true)
  ignore(
    driver
    .mount_code_field(
      root.scope(),
      root,
      73UL,
      buf,
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(60.0)),
      code=() => [],
    )
    .unwrap(),
  )
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(2))
  let box_id = driver.scene().find_by_key(73UL)
  assert_eq(driver.scene().scroll_offset(box_id), Some((0.0, 0.0)))
  (driver, buf, box_id, shaper)
}

///|
test "CodeField preserves caret auto-reveal and reveal_selection across single and three-drift bumps" {
  let lines = "1\n2\n3\n4\n5\n6\n7\n8\n9\n10"

  // Control run without drift.
  let (driver_ok, buf_ok, box_ok, shaper_ok) = make_short_code_field()
  driver_ok.push_host_key(
    Window,
    0U,
    0U,
    session=driver_ok.ime_session(),
    seq=1UL,
    chars=lines,
    interps=[InsertText(-1, 0, lines)],
  )
  assert_true(driver_ok.reveal_selection(buf_ok))
  assert_true(driver_ok.frame(shaper_ok) is Staged(3))
  let (_, sy_ok) = driver_ok.scene().scroll_offset(box_ok).unwrap()
  assert_true(sy_ok > 0.0)

  // Single mid-pass drift on CodeField (both edit auto-reveal and explicit reveal_selection).
  for explicit_reveal in [false, true] {
    let (driver1, buf1, box1, shaper1) = make_short_code_field()
    driver1.push_host_key(
      Window,
      0U,
      0U,
      session=driver1.ime_session(),
      seq=1UL,
      chars=lines,
      interps=[InsertText(-1, 0, lines)],
    )
    if explicit_reveal {
      assert_true(driver1.reveal_selection(buf1))
    }
    shaper1.bump_on_call = shaper1.shape_calls + 1
    assert_true(driver1.frame(shaper1) is Staged(3))
    let (_, sy1) = driver1.scene().scroll_offset(box1).unwrap()
    assert_eq(sy1, sy_ok)
    assert_eq(shaper1.stale_releases, [])
    assert_eq(shaper1.double_releases, [])
  }

  // Three consecutive drifts (nobreak -> Unchanged) on CodeField; next stable frame still reveals.
  for explicit_reveal in [false, true] {
    let (driver3, buf3, box3, shaper3) = make_short_code_field()
    driver3.push_host_key(
      Window,
      0U,
      0U,
      session=driver3.ime_session(),
      seq=1UL,
      chars=lines,
      interps=[InsertText(-1, 0, lines)],
    )
    if explicit_reveal {
      assert_true(driver3.reveal_selection(buf3))
    }
    shaper3.bump_every_shape = true
    assert_eq(
      driver3.begin_frame(160.0, 60.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper3),
      Unchanged,
    )
    shaper3.bump_every_shape = false
    driver3.scene().set_scroll_offset(box3, 0.0, 0.0)
    assert_true(driver3.frame(shaper3) is Staged(3))
    let (_, sy3) = driver3.scene().scroll_offset(box3).unwrap()
    assert_eq(sy3, sy_ok)
    assert_eq(shaper3.stale_releases, [])
    assert_eq(shaper3.double_releases, [])
  }
}
