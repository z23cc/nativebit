///|
/// Each box subscribes only after the preceding box has moved. All 160
/// boxes were born together, even when their first reader comes much later.
fn check_late_layout_readers(
  during_layout~ : Bool,
  retire_prefix~ : Bool = false,
) -> Unit raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let faults = driver.record_faults()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=canvas_box(300.0, 300.0)).unwrap()
  let scope = root.scope()
  let prefix = scope.child()
  let zero = canvas_box(0.0, 1.0)
  let boxes : Array[@signal.NodeHandle] = []
  let mut seen = 0
  fn follow(i : Int32) -> Unit {
    let width = if during_layout {
      let rect = driver.watch_window_rect(boxes[i])
      () => rect().w
    } else {
      let rect = driver.watch_layout(boxes[i])
      () => rect().w
    }
    scope.effect(() => {
      let w = width()
      guard w > 0 && seen == i else { return }
      seen += 1
      if retire_prefix && seen == 100 {
        prefix.dispose()
      }
      if seen < boxes.length() {
        scene.set_layout(boxes[seen].id(), zero.with_w(Pt(w))) |> ignore
        follow(seen)
      }
    })
  }
  fn build() -> Unit {
    for i in 0..<160 {
      let box = @signal.NodeHandle::box(
        if i < 100 {
          prefix
        } else {
          scope
        },
        scene,
        (i + 2).to_uint64(),
        layout=zero,
      )
      root.append(box) |> ignore
      boxes.push(box)
    }
    follow(0)
    scene.set_layout(boxes[0].id(), zero.with_w(Pt(50))) |> ignore
  }
  if during_layout {
    let size = driver.watch_layout(root)
    scope.effect(() => if size().w > 0 && boxes.is_empty() { build() })
  } else {
    build()
  }
  assert_true(
    driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=300,
      viewport_h=300,
    )
    is Staged(Accepted),
  )
  assert_eq(boxes.length(), 160)
  assert_eq((seen, scene.layout_rect(boxes[159].id()).unwrap().w), (160, 50.0F))
  assert_eq(
    scene.children_ids(root.id()).length(),
    if retire_prefix {
      60
    } else {
      160
    },
  )
  assert_eq(heard(faults), [])
}

///|
test "late layout readers follow a whole line of existing boxes in one frame" {
  check_late_layout_readers(during_layout=false)
}

///|
test "late window rect readers follow a single batch born during layout" {
  check_late_layout_readers(during_layout=true)
}

///|
test "disposing boxes that already moved leaves time for the rest of the line" {
  check_late_layout_readers(during_layout=false, retire_prefix=true)
}

///|
test "a finite series of replacements settles in the frame that started it" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let sc = root.scope()
  let keys = sc.signal([1UL])
  let list = @signal.NodeHandle::box(sc, driver.scene(), 9UL)
  assert_true(root.append(list))
  let mut last = 0UL
  @signal.for_each_in(sc, list, () => keys.get(), (s, k) => {
    let row = @signal.NodeHandle::box(
      s,
      driver.scene(),
      k,
      layout=canvas_box(20.0, 4.0),
    )
    let place = driver.watch_layout(row)
    s.effect(() => {
      if place().w > 0.0 {
        last = k
        if k < 48UL {
          keys.set([k + 1])
        }
      }
    })
    row
  })
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(last, 48UL)
  assert_eq(heard(faults), [])
  assert_false(driver.needs_frame())
}

///|
test "new readers of one moving box earn no extra layout passes" {
  check_layout_given_up(12, (driver, root, pass) => {
    let box = lbtn(driver, root.scope(), root, 9UL, 1)
    let mut runs = 0
    box.bind_layout(() => {
      pass()
      runs += 1
      let w = driver.watch_layout(box)().w
      driver.watch_window_rect(box) |> ignore
      driver.watch_focus(box) |> ignore
      canvas_box(if runs < 256 && w < 60.0 { 80.0 } else { 40.0 }, 20.0)
    })
  })
}
