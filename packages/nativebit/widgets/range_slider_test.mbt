///|
let range_low : UInt64 = part_key_of(20UL, 0x4C4F5720UL)

///|
let range_high : UInt64 = part_key_of(20UL, 0x48494748UL)

///|
priv struct RangeFixture {
  f : Fx
  value : @signal.Signal[(Double, Double)]
  enabled : @signal.Signal[Bool]
  changes : Array[(Double, Double)]
  commits : Array[(Double, Double)]
}

///|
fn range_fixture(
  step~ : Double = 1.0,
  distance~ : Double = 0.0,
) -> RangeFixture raise {
  let f = fx()
  let value = f.scope.signal((20.0, 80.0))
  let enabled = f.scope.signal(true)
  let changes = []
  let commits = []
  f.ui.range_slider(
    f.scope,
    f.root,
    20UL,
    "Price",
    () => value.get(),
    pair => {
      changes.push(pair)
      value.set(pair)
    },
    on_commit=pair => commits.push(pair),
    enabled=() => enabled.get(),
    max=100.0,
    step~,
    min_distance=distance,
  )
  |> ignore
  f.frame()
  { f, value, enabled, changes, commits, }
}

///|
test "range slider tabs between thumbs, pages and stops on the nearest legal grid points" {
  for (step, unit, gap) in [(0.0, 1.0, 13.0), (2.5, 2.5, 15.0)] {
    let t = range_fixture(step~, distance=13.0)
    let f = t.f
    f.step_key(@engine.vk_tab)
    assert_true(f.on(range_low))
    f.step_key(@engine.vk_right)
    f.step_key(@engine.vk_page_up)
    f.step_key(@engine.vk_end)
    f.step_key(@engine.vk_home)
    assert_eq(t.commits, [
      (20.0 + unit, 80.0),
      (20.0 + 11.0 * unit, 80.0),
      (80.0 - gap, 80.0),
      (0.0, 80.0),
    ])
    f.step_key(@engine.vk_tab)
    assert_true(f.on(range_high))
    f.step_key(@engine.vk_home)
    assert_eq(t.value.get(), (0.0, gap))
    f.step_key(@engine.vk_page_up)
    f.step_key(@engine.vk_down)
    assert_eq(t.value.get(), (0.0, gap + 9.0 * unit))
    f.step_key(@engine.vk_end)
    assert_eq(t.value.get(), (0.0, 100.0))
    assert_eq(t.changes, t.commits)
  }
}

///|
test "range slider equal values leave both thumbs reachable even at the ends" {
  let t = range_fixture(step=0.0)
  let f = t.f
  for v in [0.0, 43.25, 100.0] {
    t.value.set((v, v))
    f.frame()
    for
      (key, edge) in [
        (range_low, @engine.vk_end),
        (range_high, @engine.vk_home),
      ] {
      f.click_key(key)
      f.frame()
      assert_true(f.on(key))
      f.step_key(edge)
      assert_eq(t.value.get(), (v, v))
    }
  }
  assert_true(t.changes.is_empty())
}

///|
test "range slider track presses move and focus the nearer thumb, keys wait until release" {
  let t = range_fixture()
  let f = t.f
  let r = f.key_rect(20UL)
  let y = r.y + r.h / 2.0
  for (key, fraction) in [(range_low, 0.4F), (range_high, 0.6F)] {
    let x = r.x + r.w * fraction
    let before = t.value.get()
    f.driver.push_pointer(x, y, Down)
    f.frame()
    let after = t.value.get()
    assert_true(f.on(key))
    if key == range_low {
      assert_true(after.0 > before.0 && after.1 == before.1)
    } else {
      assert_true(after.0 == before.0 && after.1 < before.1)
    }
    f.step_key(@engine.vk_home)
    assert_eq(t.value.get(), after)
    assert_eq(t.changes.length(), t.commits.length() + 1)
    f.driver.push_pointer(x, y, Up)
    f.frame()
    assert_eq(t.commits, t.changes)
  }
}

///|
test "range slider stops at the other thumb and restores the pair on Escape, Cancel or disable" {
  for action in ["Escape", "Cancel", "Disable", "Release"] {
    let t = range_fixture()
    let f = t.f
    let low = f.key_rect(range_low)
    let high = f.key_rect(range_high)
    let y = low.y + low.h / 2.0
    let x = high.x + high.w
    f.driver.push_pointer(low.x + 3.0, y, Down)
    assert_true(t.changes.is_empty())
    f.driver.push_pointer(x, y, Move)
    f.frame()
    assert_eq(t.value.get(), (80.0, 80.0))
    match action {
      "Escape" => assert_eq(f.press(@engine.vk_escape), L1)
      "Cancel" => f.driver.push_pointer(x, y, Cancel)
      "Disable" => {
        t.enabled.set(false)
        f.frame()
        f.driver.push_pointer(x, y, Move)
        assert_false(has(f.ax_by_key(range_low).flags, ax_enabled))
      }
      _ => ()
    }
    f.driver.push_pointer(x, y, Up)
    f.frame()
    assert_false(f.driver.dragging())
    if action == "Release" {
      assert_eq(t.commits, [(80.0, 80.0)])
    } else {
      assert_eq(t.value.get(), (20.0, 80.0))
      assert_true(t.commits.is_empty())
    }
  }
}

///|
test "release preserves an outside change to the other thumb, cancellation restores only the dragged thumb" {
  for end in ["release", "cancel", "window"] {
    let t = range_fixture()
    let f = t.f
    let r = f.key_rect(range_low)
    let x = r.x + r.w / 2.0
    let y = r.y + r.h / 2.0
    f.driver.push_pointer(x, y, Down)
    f.frame()
    if end != "release" {
      f.driver.push_pointer(x + 30.0, y, Move)
      f.frame()
      assert_true(t.value.get().0 > 20.0)
    }
    t.value.set((t.value.get().0, 95.0))
    f.frame()
    match end {
      "cancel" => f.driver.push_pointer(x + 30.0, y, Cancel)
      "window" => f.driver.push_window_focus(false)
      _ => f.driver.push_pointer(x, y, Up)
    }
    assert_false(f.driver.dragging())
    f.frame()
    assert_eq(t.value.get(), (20.0, 95.0))
    if end == "release" {
      assert_true(t.changes.is_empty())
      assert_eq(t.commits, [(20.0, 95.0)])
    } else {
      assert_true(t.commits.is_empty())
    }
  }
}

///|
test "a slider whose caller declines changes commits the actual pair on key and release" {
  let f = fx()
  let changes = []
  let commits = []
  f.ui.range_slider(
    f.scope,
    f.root,
    20UL,
    "Price",
    () => (20.0, 80.0),
    pair => changes.push(pair),
    on_commit=pair => commits.push(pair),
    step=1.0,
    max=100.0,
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_right)
  assert_eq(changes, [(21.0, 80.0)])
  let low = f.key_rect(range_low)
  f.driver.push_pointer(low.x + 4.0, low.y + 4.0, Down)
  f.driver.push_pointer(low.x + 30.0, low.y + 4.0, Move)
  f.driver.push_pointer(low.x + 30.0, low.y + 4.0, Up)
  f.frame()
  assert_true(changes.length() > 1)
  assert_eq(commits, [(20.0, 80.0), (20.0, 80.0)])
}

///|
test "AX range thumbs respect the minimum gap and commit each accepted move" {
  let t = range_fixture(distance=10.0)
  let f = t.f
  let lo = f.ax_by_key(range_low)
  let hi = f.ax_by_key(range_high)
  assert_eq((lo.role, lo.label, lo.value), (28U, "Price minimum", "20"))
  assert_eq((hi.role, hi.label, hi.value), (28U, "Price maximum", "80"))
  assert_true(f.driver.push_ax_action_packed(6, hi.packed))
  f.frame()
  assert_true(f.driver.push_ax_action_packed(8, lo.packed, position=1.0))
  assert_eq(f.ax_by_key(range_low).row_index, 7100)
  assert_eq(t.changes, [(20.0, 81.0), (71.0, 81.0)])
  assert_eq(t.commits, t.changes)
  t.enabled.set(false)
  f.frame()
  assert_false(f.driver.push_ax_action_packed(6, hi.packed))
  assert_false(f.driver.push_ax_action_packed(8, lo.packed, position=0.0))
}

///|
test "vertical range slider steps and drags in log space" {
  let f = fx()
  let v = f.scope.signal((1.0, 100.0))
  let node = f.ui.range_slider(
    f.scope,
    f.root,
    20UL,
    "Band",
    () => v.get(),
    x => v.set(x),
    min=1,
    max=100,
    step=0.5,
    vertical=true,
    logarithmic=true,
    min_distance=1,
  )
  f.frame()
  assert_true(f.key_rect(range_high).y < f.key_rect(range_low).y)
  let r = f.scene().abs_rect(node.id()).unwrap()
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h * 0.6, Down)
  f.driver.push_pointer(r.x + r.w / 2, r.y + r.h * 0.6, Up)
  f.frame()
  assert_eq(f.ax_by_key(range_low).value, "10")
  f.step_key(@engine.vk_up)
  assert_eq(f.ax_by_key(range_low).value, "10")
  f.step_key(@engine.vk_down)
  assert_eq(v.get().0, 1.0)
}

///|
test "log range keeps the untouched end bit exact over 1000 changes" {
  let f = fx()
  let original = 123.456789012345
  let v = f.scope.signal((1.0, original))
  let commits = Ref([])
  f.ui.range_slider(
    f.scope,
    f.root,
    20UL,
    "Band",
    () => v.get(),
    x => v.set(x),
    min=1,
    max=1000,
    step=1.0 / 3.0,
    logarithmic=true,
    on_commit=p => commits.val.push(p),
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  for i in 0..<1000 {
    f.press(if i % 2 == 0 { @engine.vk_up } else { @engine.vk_down }) |> ignore
    assert_eq(v.get(), (if i % 2 == 0 { 10.0 } else { 1.0 }, original))
  }
  assert_eq(commits.val.length(), 1000)
  assert_true(commits.val.all(p => p.1 == original))
  v.set((1.0, 80.0))
  f.step_key(@engine.vk_end)
  assert_eq(v.get(), (10.0, 80.0))
}

///|
test "range slider thumb builder receives thumb index 0 and 1 and moves with each thumb" {
  let f = fx()
  let v = f.scope.signal((0.2, 0.8))
  let indices = []
  f.ui.range_slider(
    f.scope,
    f.root,
    25UL,
    "Price",
    () => v.get(),
    x => v.set(x),
    thumb=(s, parent, idx) => {
      indices.push(idx)
      let dot = f.ui.row(s, parent, key=250UL + idx.to_uint64())
      dot.bind_layout(() => {
        @engine.LayoutStyle::default().with_w(Pt(8.0)).with_h(Pt(8.0))
      })
    },
  )
  |> ignore
  f.frame()
  assert_eq(indices, [0, 1])
  let lo1 = f.key_rect(250UL).x
  let hi1 = f.key_rect(251UL).x
  assert_true(hi1 > lo1 + 50.0)
  v.set((0.4, 0.6))
  f.frame()
  assert_true(f.key_rect(250UL).x > lo1 + 20.0)
  assert_true(f.key_rect(251UL).x < hi1 - 20.0)
}
