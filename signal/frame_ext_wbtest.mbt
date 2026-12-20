///|
priv struct WbDriftShaper {
  inner : @engine.DeterministicMetricsShaper
  mut bump_every_shape : Bool
}

///|
fn WbDriftShaper::new() -> WbDriftShaper {
  { inner: @engine.DeterministicMetricsShaper::new(), bump_every_shape: false, }
}

///|
impl @engine.TextLayoutPort for WbDriftShaper with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for WbDriftShaper with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  if self.bump_every_shape {
    self.inner.bump_font_epoch() |> ignore
  }
  self.inner.shape_paragraph(text, size, width)
}

///|
impl @engine.TextLayoutPort for WbDriftShaper with fn shape_code(
  self,
  text,
  size,
  width,
  spans,
) {
  if self.bump_every_shape {
    self.inner.bump_font_epoch() |> ignore
  }
  @engine.TextLayoutPort::shape_code(self.inner, text, size, width, spans)
}

///|
impl @engine.TextLayoutPort for WbDriftShaper with fn release_shape(self, id) {
  self.inner.release_shape(id)
}

///|
impl @engine.TextLayoutPort for WbDriftShaper with fn caret_x_for_utf16(
  self,
  id,
  line,
  index,
) {
  self.inner.caret_x_for_utf16(id, line, index)
}

///|
impl @engine.TextLayoutPort for WbDriftShaper with fn utf16_for_x(
  self,
  id,
  line,
  x,
) {
  self.inner.utf16_for_x(id, line, x)
}

///|
test "discarded font epoch passes rewind staged_caret for TextField and CodeField" {
  // Case A: plain TextField focused right before 3-drift nobreak rewinds staged_caret back to None,
  // and after an edit rewinds staged_caret back to the previous frame's caret.
  {
    let shaper = WbDriftShaper::new()
    let driver = SceneDriver::new(
      Graph::new(),
      viewport_w=200.0,
      viewport_h=80.0,
    )
    let root = driver.mount_root(1UL).unwrap()
    let buf = TextBuffer::new(root.scope(), initial="")
    let field = driver
      .mount_text_field(
        root.scope(),
        root,
        10UL,
        buf,
        layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(28.0)),
      )
      .unwrap()
    assert_true(driver.frame(shaper) is Staged(1))
    assert_eq(driver.staged_caret, None)

    // Focus and edit field, then drift 3 times -> nobreak returns Unchanged and rewinds staged_caret to None.
    assert_true(driver.focus_id(field.id()))
    assert_true(buf.insert_text("a"))
    shaper.bump_every_shape = true
    assert_eq(
      driver.begin_frame(200.0, 80.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper),
      Unchanged,
    )
    assert_eq(driver.staged_caret, None)

    // Stabilize: frame 2 stages and sets staged_caret at pos 1.
    shaper.bump_every_shape = false
    assert_true(driver.frame(shaper) is Staged(2))
    let caret_at_1 = driver.staged_caret
    assert_true(caret_at_1 is Some(_))

    // Edit text so caret moves right, then drift 3 times -> staged_caret stays at caret_at_1.
    assert_true(buf.insert_text("hello world"))
    shaper.bump_every_shape = true
    assert_eq(
      driver.begin_frame(200.0, 80.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper),
      Unchanged,
    )
    assert_eq(driver.staged_caret, caret_at_1)

    // Next stable frame updates staged_caret to the new caret position.
    shaper.bump_every_shape = false
    assert_true(driver.frame(shaper) is Staged(3))
    assert_true(driver.staged_caret is Some(_))
    assert_true(driver.staged_caret != caret_at_1)
  }

  // Case B: CodeField focused and edited before 3-drift nobreak rewinds staged_caret too.
  let shaper = WbDriftShaper::new()
  let driver = SceneDriver::new(Graph::new(), viewport_w=160.0, viewport_h=60.0)
  let root = driver.mount_root(1UL).unwrap()
  let buf = TextBuffer::new(root.scope(), initial="", multiline=true)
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
  assert_eq(driver.push_key(KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(2))
  let caret_before = driver.staged_caret
  assert_true(caret_before is Some(_))

  assert_true(buf.insert_text("1\n2\n3\n4\n5"))
  shaper.bump_every_shape = true
  assert_eq(
    driver.begin_frame(160.0, 60.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper),
    Unchanged,
  )
  assert_eq(driver.staged_caret, caret_before)

  shaper.bump_every_shape = false
  assert_true(driver.frame(shaper) is Staged(3))
  assert_true(driver.staged_caret is Some(_))
  assert_true(driver.staged_caret != caret_before)
}

///|
test "set_occluded without layers runs on_submit(NeedFull), deferred cleanup, then input replay in order" {
  let driver = SceneDriver::new(
    Graph::new(),
    viewport_w=200.0,
    viewport_h=100.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let btn = NodeHandle::box(
    root.scope(),
    driver.scene(),
    22UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(30.0)),
  )
  ignore(root.append(btn))
  let events : Array[String] = []
  assert_true(
    driver.set_frame_ext(
      Some(
        FrameExtHook::new(on_submit=res => {
          if res is NeedFull {
            events.push("on_submit:NeedFull")
          }
        }),
      ),
    ),
  )
  assert_true(driver.on_action(btn, () => events.push("input_action")))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame_ext(shaper) is Staged(1))
  let rect = driver.scene().abs_rect(btn.id()).unwrap()

  // Put frame 2 in flight under Retry (no layers).
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    driver.begin_frame_ext(200.0, 100.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(2),
  )
  driver.on_submit_result_ext(Retry)

  // Queue a deferred cleanup behind the closed write gate and a pointer click on btn.
  driver.graph().run_or_defer(() => events.push("deferred_cleanup"))
  driver.push_pointer(rect.x + 5.0, rect.y + 5.0, Down, now_ns=10UL)
  driver.push_pointer(rect.x + 5.0, rect.y + 5.0, Up, now_ns=11UL)
  assert_eq(events, [])

  driver.set_occluded(true)
  assert_eq(events, ["on_submit:NeedFull", "deferred_cleanup", "input_action"])
}
