///|
test "stack operations preserve the root and return to existing pages without duplicates" {
  let pages = [1UL, 2UL, 3UL]
  assert_eq(@widgets.nav_push([], 1UL), [1UL])
  assert_eq(@widgets.nav_push(pages, 2UL), [1UL, 2UL])
  assert_eq(@widgets.nav_push(pages, 4UL), [1UL, 2UL, 3UL, 4UL])
  assert_eq(@widgets.nav_pop([]), [])
  assert_eq(@widgets.nav_pop([1UL]), [1UL])
  assert_eq(@widgets.nav_pop(pages), [1UL, 2UL])
  assert_eq(@widgets.nav_replace([], 4UL), [4UL])
  assert_eq(@widgets.nav_replace(pages, 4UL), [1UL, 2UL, 4UL])
  assert_eq(@widgets.nav_replace(pages, 1UL), [1UL])
  assert_eq(pages, [1UL, 2UL, 3UL])
}

///|
test "Alt Left restores the opener and its local state and disposes only the popped page" {
  let f = layered_fx()
  let pages = f.scope.signal([1UL])
  let disposed : Array[UInt64] = []
  let _ = f.ui.nav_stack(
    f.scope,
    f.root,
    80UL,
    () => pages.get(),
    p => pages.set(p),
    id => "Page \{id}",
    (s, body, id) => {
      s.on_cleanup(() => disposed.push(id))
      let visits = s.signal(0)
      let _ = f.ui.button(s, body, id * 100UL, () => "Other", () => ())
      let _ = f.ui.button(
        s,
        body,
        id * 100UL + 1UL,
        () => "Visits \{visits.get()}",
        () => {
          visits.update(n => n + 1)
          pages.set(@widgets.nav_push(pages.peek(), id + 1UL))
        },
      )
    },
  )
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(101UL)))
  f.frame()
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(pages.peek(), [1UL, 2UL])
  assert_true(f.on(200UL))
  assert_true(disposed.is_empty())
  assert_false(f.ax().iter().any(r => r.label == "Visits 1"))
  assert_eq(f.ax().filter(r => r.role == 34U).map(r => r.row_index), [1])
  f.press(@engine.vk_left, mods=@engine.mod_alt) |> ignore
  f.settle_layout()
  assert_eq(pages.peek(), [1UL])
  assert_eq(disposed, [2UL])
  assert_true(f.on(101UL))
  assert_eq(f.ax_by_key(101UL).label, "Visits 1")
}

///|
test "master and detail keep local edits across the split threshold" {
  let f = layered_fx(w=900.0)
  let width = f.scope.signal((600.0 : Float))
  let host = f.ui.surface(f.scope, f.root)
  host.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())).with_h(Pt(300.0)),
    direction: Column,
  })
  let pane = (s : @signal.Scope, body : @signal.NodeHandle, key : UInt64) => {
    let count = s.signal(0)
    let _ = f.ui.button(s, body, key, () => "Count \{count.get()}", () => {
      count.update(n => n + 1)
    })
  }
  let _ = f.ui.master_detail(
    f.scope,
    host,
    80UL,
    () => 1UL,
    () => (),
    _ => "Mail",
    (s, body) => pane(s, body, 101UL),
    (s, body, _) => pane(s, body, 201UL),
    split_at=600.0,
  )
  f.settle_layout()
  f.click_key(101UL)
  f.frame()
  f.click_key(201UL)
  f.frame()
  width.set(599.0)
  f.settle_layout()
  assert_eq(f.ax().filter(r => r.label == "Count 1").length(), 1)
  assert_eq(f.ax_by_key(201UL).label, "Count 1")
  f.click_key(201UL)
  f.frame()
  width.set(600.0)
  f.settle_layout()
  assert_eq(f.ax_by_key(101UL).label, "Count 1")
  assert_eq(f.ax_by_key(201UL).label, "Count 2")
}
